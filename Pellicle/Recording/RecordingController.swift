import AppKit
import AVFoundation
import Naming
import Observation
import OSLog
import ScreenCaptureKit

@Observable
final class RecordingController {
    static let shared = RecordingController()

    enum State {
        case idle, selecting, countdown, recording, finishing
    }

    private(set) var state: State = .idle
    private(set) var elapsedSeconds = 0

    /// True from the countdown until the recording is stopped, so the record hotkey toggles.
    var isRecording: Bool { state == .countdown || state == .recording }

    private struct Job {
        var rect: CGRect
        var gif: Bool
        var deliver: ((Capture) -> Void)?
    }

    @ObservationIgnored private let settings = SettingsStore.shared
    @ObservationIgnored private var session: RecordingSession?
    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var border: RecordingBorderWindow?
    @ObservationIgnored private var clickHighlight: ClickHighlightWindow?
    @ObservationIgnored private var countdown: CountdownWindow?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var startedAt = Date()
    /// Bumped by every start and by cancelling a countdown; work from an older attempt stops at its next await.
    @ObservationIgnored private var attempt = 0

    static var recordingsDirectory: URL {
        OutputService.shared.cacheDirectory.appendingPathComponent("Recordings", isDirectory: true)
    }

    func start(gif: Bool, userInitiated: Bool = false) {
        guard state == .idle else { return }
        state = .selecting
        attempt &+= 1
        let id = attempt
        Task {
            let selection = await select(userInitiated: userInitiated)
            guard attempt == id else { return }
            guard let selection else {
                state = .idle
                return
            }
            await record(Job(rect: selection.rect, gif: gif), attempt: id, withCountdown: true)
        }
    }

    func stop() {
        switch state {
        case .countdown:
            attempt &+= 1
            closeCountdown()
            state = .idle
        case .recording:
            state = .finishing
            Task { await finish() }
        case .idle, .selecting, .finishing:
            break
        }
    }

    // MARK: Start

    /// Activates Pellicle for the overlay only when a person triggered the recording, then hands focus back.
    private func select(userInitiated: Bool) async -> AreaSelection? {
        guard userInitiated else { return await AreaSelectionOverlay.select(purpose: .recording) }
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        let selection = await AreaSelectionOverlay.select(purpose: .recording)
        if let previous, previous != NSRunningApplication.current {
            previous.activate(options: [])
        }
        return selection
    }

    private func record(_ job: Job, attempt id: Int, withCountdown: Bool) async {
        state = .countdown
        if withCountdown {
            guard await runCountdown(around: job.rect, attempt: id) else { return }
        }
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

    private func runCountdown(around rect: CGRect, attempt id: Int) async -> Bool {
        let window = CountdownWindow(globalRect: rect)
        window.onCancel = { [weak self] in
            guard let self, attempt == id else { return }
            stop()
        }
        countdown = window
        for number in [3, 2, 1] {
            guard isCurrent(id) else {
                dismiss(window)
                return false
            }
            window.show(number)
            try? await Task.sleep(for: .seconds(1))
        }
        dismiss(window)
        guard isCurrent(id) else { return false }
        try? await Task.sleep(for: .milliseconds(120))
        return isCurrent(id)
    }

    private func isCurrent(_ id: Int) -> Bool {
        attempt == id && state == .countdown
    }

    private func dismiss(_ window: CountdownWindow) {
        window.orderOut(nil)
        if countdown === window { countdown = nil }
    }

    private func closeCountdown() {
        countdown?.orderOut(nil)
        countdown = nil
    }

    /// Everything this attempt creates stays local until it is still current after the last await, so a
    /// cancelled attempt cleans up only its own windows and file.
    private func begin(_ job: Job, attempt id: Int) async throws {
        var keptWindows: Set<CGWindowID> = []
        var highlight: ClickHighlightWindow?
        if settings.recordingHighlightClicks {
            let window = ClickHighlightWindow(globalRect: job.rect)
            window.start()
            highlight = window
            keptWindows.insert(CGWindowID(window.windowNumber))
        }
        var committed = false
        defer { if !committed { highlight?.stop() } }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard isCurrent(id) else { return }
        let requested = CGRect(x: job.rect.minX.rounded(), y: job.rect.minY.rounded(), width: job.rect.width.rounded(), height: job.rect.height.rounded())
        guard let display = content.displays.max(by: { overlap($0.frame, requested) < overlap($1.frame, requested) }),
              overlap(display.frame, requested) > 0 else { throw RecordingError.noDisplay }
        let area = requested.intersection(display.frame)
        guard area.width >= 8, area.height >= 8 else { throw RecordingError.emptyArea }

        let filter = CaptureService.shared.displayFilter(display, content: content, keeping: keptWindows)
        let scale = CGFloat(filter.pointPixelScale)

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = evenPixels(area.width * scale)
        configuration.height = evenPixels(area.height * scale)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.recordingFPS))
        configuration.queueDepth = 6
        configuration.showsCursor = settings.recordingShowCursor
        configuration.capturesAudio = settings.recordingSystemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = await microphoneAllowed()
        guard isCurrent(id) else { return }

        let url = try newRecordingURL()
        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = url
        recording.outputFileType = .mp4
        recording.videoCodecType = settings.recordingCodec == .hevc && recording.availableVideoCodecTypes.contains(.hevc) ? .hevc : .h264

        func makeSession() -> RecordingSession {
            let session = RecordingSession(url: url)
            session.onUnexpectedStop = { [weak self] in
                guard let self, attempt == id else { return }
                stop()
            }
            return session
        }
        var session = makeSession()
        do {
            try await session.start(filter: filter, configuration: configuration, recording: recording)
        } catch {
            // ScreenCaptureKit sometimes refuses a stream that starts right after another one stopped; one retry clears it.
            guard isCurrent(id) else { throw error }
            Logger.pellicle.info("Recording start failed, retrying: \(error.localizedDescription, privacy: .public)")
            try await Task.sleep(for: .milliseconds(400))
            guard isCurrent(id) else { return }
            try? FileManager.default.removeItem(at: url)
            session = makeSession()
            try await session.start(filter: filter, configuration: configuration, recording: recording)
        }
        guard isCurrent(id) else {
            _ = try? await session.stop()
            try? FileManager.default.removeItem(at: url)
            return
        }

        committed = true
        clickHighlight = highlight
        self.session = session
        var job = job
        job.rect = area
        self.job = job
        let border = RecordingBorderWindow(globalRect: area)
        border.show()
        self.border = border
        startedAt = Date()
        elapsedSeconds = 0
        timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        state = .recording
    }

    private func microphoneAllowed() async -> Bool {
        guard settings.recordingMicrophone else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            HUD.show("Microphone access is off for Pellicle", symbol: "mic.slash")
            return false
        }
    }

    private func newRecordingURL() throws -> URL {
        try FileManager.default.createDirectory(at: Self.recordingsDirectory, withIntermediateDirectories: true)
        let name = FilenameTemplate(settings.filenameTemplate).expand(date: Date())
        let unique = FilenameTemplate.uniqueFileName(base: name, fileExtension: "mp4") {
            FileManager.default.fileExists(atPath: Self.recordingsDirectory.appendingPathComponent($0).path)
        }
        return Self.recordingsDirectory.appendingPathComponent(unique)
    }

    private func tick() {
        let seconds = Int(Date().timeIntervalSince(startedAt))
        if seconds != elapsedSeconds { elapsedSeconds = seconds }
    }

    // MARK: Stop

    private func finish() async {
        let job = self.job
        let session = self.session
        teardown()
        defer { state = .idle }
        guard let session, let job else { return }
        do {
            try await session.stop()
            let size = (try? FileManager.default.attributesOfItem(atPath: session.url.path)[.size] as? Int) ?? 0
            guard size > 0 else { throw RecordingError.emptyFile }
        } catch {
            Logger.pellicle.error("Recording failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("The recording failed", symbol: "exclamationmark.triangle")
            return
        }
        let capture = Capture(kind: .video(session.url, gifURL: nil), sourceRect: job.rect)
        if let deliver = job.deliver {
            deliver(capture)
        } else if job.gif {
            QuickAccessController.shared.deliverRecordedGIF(capture)
        } else {
            AppCoordinator.shared.didCapture(capture)
        }
    }

    private func teardown() {
        timer?.invalidate()
        timer = nil
        border?.orderOut(nil)
        border = nil
        clickHighlight?.stop()
        clickHighlight = nil
        closeCountdown()
        session = nil
        job = nil
        elapsedSeconds = 0
    }

    private func evenPixels(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded()) / 2 * 2)
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    #if DEBUG
    @ObservationIgnored private(set) var debugLastStartError: String?

    func debugFakeRecording(seconds: Int) {
        state = .recording
        elapsedSeconds = seconds
    }

    /// Records a rect for a few seconds with no overlay or countdown, for hands-free tests.
    func debugRecord(rect: CGRect, seconds: Double, gif: Bool, out: URL?, countdown: Bool = false) {
        guard state == .idle else { return }
        attempt &+= 1
        let id = attempt
        let deliver: (Capture) -> Void = { capture in
            Task { await DebugRecording.deliver(capture, gif: gif, out: out) }
        }
        Task {
            await record(Job(rect: rect, gif: gif, deliver: deliver), attempt: id, withCountdown: countdown)
            guard attempt == id, state == .recording else { return }
            try? await Task.sleep(for: .seconds(seconds))
            guard attempt == id, state == .recording else { return }
            stop()
        }
    }
    #endif
}
