import AppKit
import AVFoundation
import MotionTrack
import Naming
import Observation
import OSLog
import Recording
import ScreenCaptureKit

@Observable
final class RecordingController {
    static let shared = RecordingController()

    enum State {
        case idle, selecting, setup, countdown, recording, paused, finishing
    }

    private(set) var state: State = .idle {
        didSet {
            let wasCapturing = oldValue == .recording || oldValue == .paused
            if isCapturing != wasCapturing { Hotkeys.setPauseHotkeyActive(isCapturing) }
        }
    }
    private(set) var elapsedSeconds = 0

    /// True from the countdown until the recording is stopped, so the record hotkey toggles.
    var isRecording: Bool { [.countdown, .recording, .paused].contains(state) }
    /// A stream is running and its time counts, paused or not.
    var isCapturing: Bool { state == .recording || state == .paused }

    private struct Job {
        var rect: CGRect
        var gif: Bool
        var deliver: ((Capture) -> Void)?
    }

    @ObservationIgnored private let settings = SettingsStore.shared
    @ObservationIgnored private var session: RecordingSession?
    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var frame: RecordingFrameWindow?
    @ObservationIgnored private var setupPanel: RecordingSetupPanel?
    @ObservationIgnored private var setupContinuation: CheckedContinuation<Bool?, Never>?
    @ObservationIgnored private var controls: RecordingControlsPanel?
    @ObservationIgnored private var clickHighlight: ClickHighlightWindow?
    @ObservationIgnored private var bubble: CameraBubbleWindow?
    /// True while macOS Presenter Overlay is on for this recording.
    @ObservationIgnored private(set) var presenterOverlayOn = false
    @ObservationIgnored private var keystrokeOverlay: KeystrokeOverlayWindow?
    @ObservationIgnored private var keystrokeMonitor: KeystrokeMonitor?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var countdown: CountdownWindow?
    @ObservationIgnored private var countdownWake: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var countdownWait = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var clock = RecordingClock()
    /// Watches the microphone's level for a mic that hears nothing; only fed while one is being recorded.
    @ObservationIgnored private var silence = SilenceDetector()
    @ObservationIgnored private var watchesSilence = false
    /// Set while a restart is resetting the file, so a second press waits its turn.
    @ObservationIgnored private var isBusy = false
    /// Bumped by every start and by cancelling a countdown; work from an older attempt stops at its next await.
    @ObservationIgnored private var attempt = 0

    static var recordingsDirectory: URL {
        OutputService.shared.cacheDirectory.appendingPathComponent("Recordings", isDirectory: true)
    }

    /// What the record hotkey does in each state: start, confirm the setup bar, or stop.
    func toggle(gif: Bool, userInitiated: Bool) {
        switch state {
        case .idle: start(gif: gif, userInitiated: userInitiated)
        case .setup: confirmSetup(gif: setupPanel?.isGIF ?? gif)
        case .countdown, .recording, .paused: stop()
        case .selecting, .finishing: break
        }
    }

    /// Starts with the area picker, or straight at the setup step when `area` was already picked (global points).
    func start(gif: Bool, userInitiated: Bool = false, area: CGRect? = nil) {
        guard state == .idle else { return }
        state = .selecting
        attempt &+= 1
        let id = attempt
        Task {
            let previous = userInitiated ? NSWorkspace.shared.frontmostApplication : nil
            if userInitiated { NSApp.activate() }
            let picked: CGRect
            if let area {
                picked = area
            } else {
                let selection = await AreaSelectionOverlay.select(purpose: .recording, activating: false)
                guard attempt == id else { return restoreFocus(previous) }
                guard let selection else {
                    state = .idle
                    return restoreFocus(previous)
                }
                picked = selection.rect
            }
            let rect = clipped(picked)
            guard let gif = await runSetup(rect: rect, gif: gif, focus: userInitiated), attempt == id else {
                return restoreFocus(previous)
            }
            await record(Job(rect: rect, gif: gif), attempt: id, countdownSeconds: settings.recordingCountdown, focusAfterCountdown: previous)
        }
    }

    func stop() {
        switch state {
        case .setup:
            confirmSetup(gif: nil)
        case .countdown where session != nil:
            discard()
        case .countdown:
            attempt &+= 1
            closeCountdown()
            frame?.orderOut(nil)
            frame = nil
            closeCamera()
            state = .idle
        case .recording, .paused:
            state = .finishing
            Task { await finish() }
        case .idle, .selecting, .finishing:
            break
        }
    }

    func pause() {
        guard state == .recording, !isBusy, let session else { return }
        session.pause()
        clock.pause(at: Date())
        silence.pause()
        state = .paused
        refreshControls()
    }

    func resume() {
        guard state == .paused, !isBusy, let session else { return }
        session.resume()
        clock.run(at: Date())
        silence.start(at: Self.uptime)
        state = .recording
        refreshControls()
    }

    func togglePause() {
        state == .paused ? resume() : pause()
    }

    /// Throws away what's recorded so far and starts again on the same stream, after the countdown.
    func restart() {
        guard isCapturing, !isBusy, let session, let job else { return }
        isBusy = true
        let id = attempt
        Task {
            do {
                try await session.restart()
            } catch {
                isBusy = false
                Logger.pellicle.error("Restart failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't restart recording", symbol: "exclamationmark.triangle")
                return discard()
            }
            isBusy = false
            guard attempt == id, self.session === session else { return }
            clock = RecordingClock()
            elapsedSeconds = 0
            controls?.orderOut(nil)
            state = .countdown
            frame?.apply(.setup)
            let seconds = settings.recordingCountdown
            if seconds > 0 {
                guard await runCountdown(around: job.rect, seconds: seconds, attempt: id) else { return }
            }
            guard attempt == id, state == .countdown, self.session === session else { return }
            session.beginAfterRestart()
            clock.run(at: Date())
            silence.start(at: Self.uptime)
            state = .recording
            frame?.apply(.recording)
            controls?.present()
            refreshControls()
        }
    }

    /// Discard from the controls asks first. The recording pauses while it asks, so the question stays out of the file.
    func confirmDiscard() {
        confirm(.discardRecording, message: "Discard this recording?", detail: "What you’ve recorded so far is deleted.", action: "Discard") { $0.discard() }
    }

    /// Restart from the controls asks first, since it throws away what was recorded.
    func confirmRestart() {
        confirm(.restartRecording, message: "Start the recording again?", detail: "What you’ve recorded so far is deleted and the countdown starts over.", action: "Restart") { $0.restart() }
    }

    private func confirm(_ warning: Warning, message: String, detail: String, action: String, then perform: (RecordingController) -> Void) {
        guard isCapturing, !Warnings.isSuppressed(warning) else { return perform(self) }
        let pausedHere = state == .recording
        if pausedHere { pause() }
        if Warnings.confirm(warning, message: message, detail: detail, action: action) {
            perform(self)
        } else if pausedHere, state == .paused {
            resume()
        }
    }

    /// macOS Presenter Overlay draws the person into the recording, so the bubble hides while it's on.
    func presenterOverlayChanged(_ on: Bool) {
        presenterOverlayOn = on
        bubble?.standAsideForPresenterOverlay(on)
        Logger.pellicle.info("Presenter Overlay \(on ? "on" : "off", privacy: .public)")
    }

    /// Stops and deletes the recording without delivering anything.
    func discard() {
        guard state == .countdown || isCapturing, let session else { return }
        attempt &+= 1
        state = .finishing
        teardown()
        Task {
            await session.discard()
            state = .idle
            HUD.show("Recording discarded", symbol: "trash")
        }
    }

    // MARK: Setup

    private func runSetup(rect: CGRect, gif: Bool, focus: Bool) async -> Bool? {
        state = .setup
        let frame = RecordingFrameWindow(globalRect: rect)
        frame.show()
        self.frame = frame
        syncCamera(area: rect)
        let panel = RecordingSetupPanel(area: rect, gif: gif)
        panel.onRecord = { [weak self] gif in self?.confirmSetup(gif: gif) }
        panel.onCancel = { [weak self] in self?.confirmSetup(gif: nil) }
        panel.onOptionsChange = { [weak self] in self?.syncCamera(area: rect) }
        setupPanel = panel
        panel.present()
        if focus { panel.makeKey() }
        let choice = await withCheckedContinuation { setupContinuation = $0 }
        panel.dismiss()
        setupPanel = nil
        if choice == nil {
            frame.orderOut(nil)
            self.frame = nil
            closeCamera()
            state = .idle
        }
        return choice
    }

    // MARK: Camera

    /// Shows, updates or closes the camera bubble to match the settings.
    private func syncCamera(area: CGRect) {
        #if DEBUG
        let testPattern = debugCameraTestPattern && settings.recordingCamera
        #else
        let testPattern = false
        #endif
        let device = !testPattern && settings.recordingCamera && Cameras.access == .granted ? Cameras.resolve(settings.recordingCameraID) : nil
        guard device != nil || testPattern else { return closeCamera() }
        if let bubble, bubble.deviceID == device?.id {
            bubble.applySettings(animated: true)
            return
        }
        closeCamera()
        let bubble = CameraBubbleWindow(globalArea: area, deviceID: device?.id)
        bubble.onChange = { [weak self] in self?.setupPanel?.refresh() }
        Hotkeys.setCameraHotkeyActive(true)
        bubble.onTurnOff = { [weak self] in
            self?.settings.recordingCamera = false
            self?.closeCamera()
            self?.setupPanel?.refresh()
        }
        bubble.orderFrontRegardless()
        self.bubble = bubble
        Task { await bubble.show() }
    }

    private func closeCamera() {
        bubble?.dismiss()
        bubble = nil
        Hotkeys.setCameraHotkeyActive(false)
    }

    /// Switches the camera between its bubble and filling the whole recorded area, during setup or recording.
    func toggleCameraFullFrame() {
        bubble?.setFullFrame(!(bubble?.isFullFrame ?? true), animated: true)
    }

    /// Ends the setup step: a format starts the recording, nil cancels it.
    private func confirmSetup(gif: Bool?) {
        setupContinuation?.resume(returning: gif)
        setupContinuation = nil
    }

    // MARK: Start

    private func restoreFocus(_ previous: NSRunningApplication?) {
        if let previous, previous != NSRunningApplication.current {
            previous.activate(options: [])
        }
    }

    /// The area clipped to the display that holds most of it, since a recording covers one display.
    private func clipped(_ rect: CGRect) -> CGRect {
        let screen = Displays.screen(mostlyContaining: Displays.appKitRect(fromGlobal: rect))
        guard let screen else { return rect }
        let clipped = rect.intersection(Displays.globalRect(fromAppKit: screen.frame))
        return clipped.isNull ? rect : clipped
    }

    private func record(_ job: Job, attempt id: Int, countdownSeconds: Int, focusAfterCountdown previous: NSRunningApplication? = nil) async {
        state = .countdown
        if frame == nil {
            let frame = RecordingFrameWindow(globalRect: job.rect)
            frame.show()
            self.frame = frame
        }
        if bubble == nil { syncCamera(area: job.rect) }
        if countdownSeconds > 0 {
            guard await runCountdown(around: job.rect, seconds: countdownSeconds, attempt: id) else {
                return restoreFocus(previous)
            }
        }
        restoreFocus(previous)
        do {
            try await begin(job, attempt: id)
        } catch {
            guard attempt == id else { return }
            Logger.pellicle.error("Recording failed to start: \(error.localizedDescription, privacy: .public)")
            #if DEBUG
            debugLastStartError = "\(error)"
            #endif
            HUD.show("Couldn't start recording", symbol: "exclamationmark.triangle")
            teardown()
            state = .idle
        }
    }

    private func runCountdown(around rect: CGRect, seconds: Int, attempt id: Int) async -> Bool {
        let window = CountdownWindow(globalRect: rect)
        var skipped = false
        window.onCancel = { [weak self] in
            guard let self, attempt == id else { return }
            stop()
        }
        window.onSkip = { [weak self] in
            skipped = true
            self?.wakeCountdown()
        }
        countdown = window
        for number in stride(from: seconds, through: 1, by: -1) {
            guard isCurrent(id), !skipped else { break }
            window.show(number, of: seconds)
            await waitOneSecond()
        }
        dismiss(window)
        guard isCurrent(id) else { return false }
        try? await Task.sleep(for: .milliseconds(120))
        return isCurrent(id)
    }

    /// Sleeps a second, or less when the countdown is skipped or closed.
    private func waitOneSecond() async {
        countdownWait &+= 1
        let token = countdownWait
        await withCheckedContinuation { continuation in
            countdownWake = continuation
            Task {
                try? await Task.sleep(for: .seconds(1))
                if self.countdownWait == token { self.wakeCountdown() }
            }
        }
    }

    private func wakeCountdown() {
        countdownWake?.resume()
        countdownWake = nil
    }

    private func isCurrent(_ id: Int) -> Bool {
        attempt == id && state == .countdown
    }

    private func dismiss(_ window: CountdownWindow) {
        window.orderOut(nil)
        if countdown === window { countdown = nil }
    }

    private func closeCountdown() {
        wakeCountdown()
        countdown?.orderOut(nil)
        countdown = nil
    }

    /// Everything this attempt creates stays local until it is still current after the last await, so a
    /// cancelled attempt cleans up only its own windows and files.
    private func begin(_ job: Job, attempt id: Int) async throws {
        var keptWindows: Set<CGWindowID> = []
        var highlight: ClickHighlightWindow?
        if settings.recordingHighlightClicks {
            let window = ClickHighlightWindow(globalRect: job.rect)
            window.start()
            highlight = window
            keptWindows.insert(CGWindowID(window.windowNumber))
        }
        if let bubble, bubble.windowNumber > 0 { keptWindows.insert(CGWindowID(bubble.windowNumber)) }
        var keys: KeystrokeOverlayWindow?
        #if DEBUG
        let keystrokesAllowed = KeystrokeAccess.isGranted || debugKeystrokesWithoutAccess
        #else
        let keystrokesAllowed = KeystrokeAccess.isGranted
        #endif
        if settings.recordingKeystrokes && keystrokesAllowed {
            let window = KeystrokeOverlayWindow(
                globalArea: job.rect, mode: settings.recordingKeystrokeMode, position: settings.recordingKeystrokePosition,
                size: settings.recordingKeystrokeSize, style: settings.recordingKeystrokeStyle
            )
            window.start()
            keys = window
            if window.windowNumber > 0 { keptWindows.insert(CGWindowID(window.windowNumber)) }
        }
        var committed = false
        defer {
            if !committed {
                highlight?.stop()
                keys?.stop()
            }
        }
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var tries = 0
        // A window ordered in a moment ago can take a few frames to reach the shareable content.
        while tries < 10, !keptWindows.isSubset(of: Set(content.windows.map(\.windowID))) {
            tries += 1
            try await Task.sleep(for: .milliseconds(50))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        guard isCurrent(id) else { return }
        let notifications = settings.recordingHideNotifications ? await notificationCenter() : nil
        guard isCurrent(id) else { return }
        let requested = CGRect(x: job.rect.minX.rounded(), y: job.rect.minY.rounded(), width: job.rect.width.rounded(), height: job.rect.height.rounded())
        guard let display = content.displays.max(by: { overlap($0.frame, requested) < overlap($1.frame, requested) }),
              overlap(display.frame, requested) > 0 else { throw RecordingError.noDisplay }
        let area = requested.intersection(display.frame)
        guard area.width >= 8, area.height >= 8 else { throw RecordingError.emptyArea }

        var filter = CaptureService.shared.displayFilter(display, content: content, keeping: keptWindows, hidingNotifications: notifications)
        #if DEBUG
        if debugOnlyKeptWindows {
            let included = content.windows.filter { keptWindows.contains($0.windowID) }
            debugIncludedWindows = ["tries \(tries)"] + included.map { "\($0.windowID) \($0.frame) on screen \($0.isOnScreen)" } + ["kept \(keptWindows.sorted())"]
            filter = SCContentFilter(display: display, including: included)
        }
        #endif
        let scale = CGFloat(filter.pointPixelScale)

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let size = settings.recordingResolution.outputSize(points: area.size, scale: scale)
        configuration.width = size.width
        configuration.height = size.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.recordingFPS))
        configuration.queueDepth = 6
        // The cursor is logged instead and drawn in afterwards, so the editor can smooth, resize or hide it.
        configuration.showsCursor = false
        configuration.capturesAudio = settings.recordingSystemAudio && !job.gif
        configuration.excludesCurrentProcessAudio = true
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.sRGB
        let microphone = job.gif ? nil : await microphone()
        configuration.captureMicrophone = microphone != nil
        configuration.microphoneCaptureDeviceID = microphone?.id
        guard isCurrent(id) else { return }

        let url = try newRecordingURL()
        let options = StreamRecorder.Options(
            width: configuration.width, height: configuration.height, fps: settings.recordingFPS,
            codec: settings.recordingCodec == .hevc ? .hevc : .h264,
            systemAudio: configuration.capturesAudio, microphone: configuration.captureMicrophone,
            mono: settings.recordingMonoAudio, microphoneChannels: microphone.map { Microphones.channelCount(of: $0.id) } ?? 1
        )
        #if DEBUG
        debugLastConfiguration = configuration
        debugLastOptions = options
        #endif
        func makeSession() throws -> RecordingSession {
            let session = try RecordingSession(url: url, options: options, gif: job.gif) { [weak self] level in
                self?.controls?.setLevel(level)
                self?.silence.hear(level, at: Self.uptime)
            }
            session.onUnexpectedStop = { [weak self] in
                guard let self, attempt == id else { return }
                stop()
            }
            session.onPresenterOverlay = { [weak self] on in
                guard let self, attempt == id else { return }
                presenterOverlayChanged(on)
            }
            return session
        }
        var session = try makeSession()
        do {
            try await session.start(filter: filter, configuration: configuration)
        } catch {
            await session.discard()
            // ScreenCaptureKit sometimes refuses a stream that starts right after another one stopped; one retry clears it.
            guard isCurrent(id) else { throw error }
            Logger.pellicle.info("Recording start failed, retrying: \(error.localizedDescription, privacy: .public)")
            try await Task.sleep(for: .milliseconds(400))
            guard isCurrent(id) else { return }
            session = try makeSession()
            do {
                try await session.start(filter: filter, configuration: configuration)
            } catch {
                await session.discard()
                throw error
            }
        }
        guard isCurrent(id) else {
            await session.discard()
            return
        }

        committed = true
        let cursor = CursorRecorder(globalArea: area, fps: settings.recordingFPS)
        #if DEBUG
        if let debugCursorPath {
            let started = Date()
            let screen = Displays.appKitRect(fromGlobal: area)
            cursor.location = {
                let point = debugCursorPath(Date().timeIntervalSince(started))
                return NSPoint(x: screen.minX + point.x * screen.width, y: screen.maxY - point.y * screen.height)
            }
            cursor.currentShape = { nil }
            cursor.debugIgnoresEvents = true
        }
        #endif
        cursor.start()
        session.cursor = cursor
        clickHighlight = highlight
        startKeystrokes(keys)
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Recording the screen")
        self.session = session
        var job = job
        job.rect = area
        self.job = job
        let frame = self.frame ?? RecordingFrameWindow(globalRect: area)
        frame.setArea(area)
        frame.show()
        frame.apply(.recording)
        self.frame = frame
        let controls = RecordingControlsPanel(area: area, microphone: microphone?.name, systemAudio: configuration.capturesAudio)
        controls.onPause = { [weak self] in self?.pause() }
        controls.onResume = { [weak self] in self?.resume() }
        controls.onRestart = { [weak self] in self?.confirmRestart() }
        controls.onDiscard = { [weak self] in self?.confirmDiscard() }
        controls.onStop = { [weak self] in self?.stop() }
        controls.present()
        self.controls = controls
        clock = RecordingClock()
        clock.run(at: Date())
        elapsedSeconds = 0
        watchesSilence = microphone != nil && settings.recordingSilenceWarning
        silence = SilenceDetector()
        silence.start(at: Self.uptime)
        timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        state = .recording
    }

    /// Shows presses on the overlay; without Input Monitoring it says so once and records without it.
    private func startKeystrokes(_ overlay: KeystrokeOverlayWindow?) {
        if settings.recordingKeystrokes && overlay == nil {
            HUD.show("Keystrokes need Input Monitoring", symbol: "keyboard")
        }
        guard let overlay else { return }
        overlay.obstacle = { [weak self] in
            guard let bubble = self?.bubble, !bubble.isFullFrame else { return nil }
            return bubble.frame
        }
        #if DEBUG
        if debugKeystrokesWithoutAccess {
            keystrokeOverlay = overlay
            return
        }
        #endif
        let monitor = KeystrokeMonitor()
        monitor.onKey = { [weak overlay] in overlay?.receive($0, secureInput: $1) }
        if monitor.start() {
            keystrokeOverlay = overlay
            keystrokeMonitor = monitor
        } else {
            overlay.stop()
            HUD.show("Keystrokes need Input Monitoring", symbol: "keyboard")
        }
    }

    /// The process that shows notification banners, so recordings can leave them out.
    private func notificationCenter() async -> SCRunningApplication? {
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        return content?.applications.first { $0.bundleIdentifier == "com.apple.notificationcenterui" }
    }

    private func microphone() async -> Microphones.Device? {
        guard settings.recordingMicrophone else { return nil }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .audio) else { return nil }
        default:
            HUD.show("Microphone access is off for Pellicle", symbol: "mic.slash")
            return nil
        }
        return Microphones.resolve(settings.recordingMicrophoneID)
    }

    private func newRecordingURL() throws -> URL {
        try FileManager.default.createDirectory(at: Self.recordingsDirectory, withIntermediateDirectories: true)
        let name = settings.expandedFilename(date: Date())
        let unique = FilenameTemplate.uniqueFileName(base: name, fileExtension: "mp4") {
            FileManager.default.fileExists(atPath: Self.recordingsDirectory.appendingPathComponent($0).path)
        }
        return Self.recordingsDirectory.appendingPathComponent(unique)
    }

    private func tick() {
        let seconds = Int(clock.elapsed(at: Date()))
        if seconds != elapsedSeconds { elapsedSeconds = seconds }
        refreshControls()
    }

    private func refreshControls() {
        guard isCapturing else { return }
        controls?.update(elapsed: clock.elapsed(at: Date()), paused: state == .paused)
        if watchesSilence { controls?.setMicrophoneSilent(silence.isSilent(at: Self.uptime)) }
        let style: RecordingFrameWindow.Style = state == .paused ? .paused : .recording
        if frame?.style != style { frame?.apply(style) }
    }

    // MARK: Stop

    private func finish() async {
        let job = self.job
        let session = self.session
        teardown()
        defer { state = .idle }
        guard let session, let job else { return }
        guard let url = await session.stop(),
              ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) > 0 else {
            Logger.pellicle.error("Recording failed: nothing was written")
            HUD.show("The recording failed", symbol: "exclamationmark.triangle")
            return
        }
        if let track = session.cursorTrack(cursorShown: settings.recordingShowCursor) {
            await MotionSidecar.attach(
                track, to: url, drawing: settings.recordingShowCursor ? settings.cursorStyle : nil,
                codec: settings.recordingCodec.avCodec, frameRate: Double(settings.recordingFPS)
            )
        }
        let capture = Capture(kind: .video(url, gifURL: nil), sourceRect: job.rect)
        if let deliver = job.deliver {
            deliver(capture)
        } else if job.gif {
            QuickAccessController.shared.deliverRecordedGIF(capture)
        } else {
            await AppCoordinator.shared.deliver(capture)
        }
    }

    private func teardown() {
        presenterOverlayOn = false
        timer?.invalidate()
        timer = nil
        frame?.orderOut(nil)
        frame = nil
        controls?.dismiss()
        controls = nil
        clickHighlight?.stop()
        clickHighlight = nil
        keystrokeMonitor?.stop()
        keystrokeMonitor = nil
        keystrokeOverlay?.stop()
        keystrokeOverlay = nil
        closeCamera()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        closeCountdown()
        session = nil
        job = nil
        clock = RecordingClock()
        elapsedSeconds = 0
        watchesSilence = false
        silence = SilenceDetector()
    }

    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    #if DEBUG
    @ObservationIgnored private(set) var debugLastStartError: String?
    /// Shows a generated picture in the camera bubble, so it can be tested without a camera or camera access.
    @ObservationIgnored var debugCameraTestPattern = false
    /// Shows the keystroke overlay without listening to the keyboard; tests feed it through debugKeystroke.
    @ObservationIgnored var debugKeystrokesWithoutAccess = false
    /// Records only the windows kept in recordings, so other apps' windows covering them can't hide them from a test.
    @ObservationIgnored var debugOnlyKeptWindows = false
    @ObservationIgnored var debugIncludedWindows: [String] = []
    var debugBubble: CameraBubbleWindow? { bubble }
    @ObservationIgnored private(set) var debugLastConfiguration: SCStreamConfiguration?
    @ObservationIgnored private(set) var debugLastOptions: StreamRecorder.Options?
    var debugControls: RecordingControlsPanel? { controls }
    var debugFrame: RecordingFrameWindow? { frame }

    /// Feeds the silence check as if the microphone sent this level `secondsAgo` before now, for tests without a mic.
    func debugWatchSilence(startedSecondsAgo: TimeInterval) {
        watchesSilence = true
        silence = SilenceDetector()
        silence.start(at: Self.uptime - startedSecondsAgo)
        refreshControls()
    }

    func debugHear(_ level: Float) {
        silence.hear(level, at: Self.uptime)
        refreshControls()
    }

    /// Ends the recording the way a crash would: the stream stops and the file is never closed. Returns its folder.
    func debugAbandon() async -> URL? {
        guard isCapturing, let session else { return nil }
        let folder = session.debugWorkFolder
        attempt &+= 1
        state = .finishing
        teardown()
        await session.debugAbandon()
        state = .idle
        return folder
    }
    var debugKeystrokeOverlay: KeystrokeOverlayWindow? { keystrokeOverlay }
    var debugNotificationCenter: SCRunningApplication? {
        get async { await notificationCenter() }
    }

    func debugKeystroke(_ keystroke: Keystroke) {
        keystrokeOverlay?.receive(keystroke)
    }

    /// Puts the menu bar item, and with a rect the frame and controls bar, into a recording state
    /// that has no stream behind it, for screenshots.
    func debugFakeRecording(seconds: Int, rect: CGRect? = nil, paused: Bool = false, armed: String? = nil, microphone: String? = nil, systemAudio: Bool = false) {
        state = paused ? .paused : .recording
        elapsedSeconds = seconds
        clock = RecordingClock()
        clock.run(at: Date().addingTimeInterval(-Double(seconds)))
        if paused { clock.pause(at: Date()) }
        guard let rect else { return }
        let frame = RecordingFrameWindow(globalRect: rect)
        frame.apply(paused ? .paused : .recording, animated: false)
        DebugRecording.keepFullBounds(frame)
        frame.show()
        self.frame = frame
        let controls = RecordingControlsPanel(area: rect, microphone: microphone, systemAudio: systemAudio)
        controls.update(elapsed: clock.elapsed(at: Date()), paused: paused)
        controls.present()
        if let armed { controls.debugArm(armed) }
        self.controls = controls
    }

    /// Records a rect with no overlay or setup bar, for hands-free tests. Stops itself after `seconds`
    /// unless a test drives it; pass a large value and call pause(), resume() and stop() to do that.
    func debugRecord(rect: CGRect, seconds: Double, gif: Bool, out: URL?, countdown: Bool = false) {
        guard state == .idle else { return }
        attempt &+= 1
        let id = attempt
        let deliver: (Capture) -> Void = { capture in
            Task { await DebugRecording.deliver(capture, gif: gif, out: out) }
        }
        Task {
            await record(Job(rect: rect, gif: gif, deliver: deliver), attempt: id, countdownSeconds: countdown ? 3 : 0)
            guard attempt == id, isCapturing else { return }
            try? await Task.sleep(for: .seconds(seconds))
            guard attempt == id, isCapturing else { return }
            stop()
        }
    }

    var debugRecorder: StreamRecorder? { session?.debugRecorder }
    /// Moves the logged pointer along a scripted path, in fractions of the area by seconds since recording began, instead of reading the real one.
    @ObservationIgnored var debugCursorPath: ((Double) -> CGPoint)?
    var debugCursor: CursorRecorder? { session?.cursor }
    #endif
}
