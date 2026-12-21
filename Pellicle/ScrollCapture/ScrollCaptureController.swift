import AppKit
import ApplicationServices
import OSLog
import Stitching
import Utilities

/// Scrolling capture: pick an area, then frames of it are grabbed while the person scrolls down or
/// sideways (or while Pellicle scrolls for them) and stitched into one long image.
final class ScrollCaptureController {
    static let shared = ScrollCaptureController()
    static let maxLength = 20_000
    /// Share of the length limit past which the capture warns that it's nearly full.
    static let warningFraction = 0.85
    private static let pointsPerWheelLine = 10.0

    private enum Phase {
        case idle
        case selecting
        case ready
        case capturing
        case autoScrolling
        case finishing
    }

    private var phase = Phase.idle
    private var area = CGRect.zero
    private var hud: ScrollCaptureHUD?
    private var outline: ScrollAreaOutline?
    private var grabber: ScrollFrameGrabber?
    private var worker = StitchWorker()
    private var scrollMonitor: Any?
    private var isGrabbing = false
    private var wantsGrab = false
    /// Scroll distance in points since the last accepted frame, from the scroll-wheel events.
    private var pending = (right: 0.0, down: 0.0)
    private var lastGrab = Date.distantPast
    private var throttleTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var autoTask: Task<Void, Never>?
    private var latest: StitchUpdate?
    private var freshPreview: CGImage?
    private var notice: ScrollCaptureHUD.Message?
    private var limit = ScrollCaptureController.maxLength
    private var isDebugPresentation = false
    private var userInitiated = false
    /// True while Return and Escape belong to the capture.
    private(set) var keysActive = false
    /// Bumped on every present and teardown so work that outlives its session can tell it's stale.
    private var session = 0

    var isActive: Bool { phase != .idle }

    private var limitReached: Bool { (latest?.length ?? 0) >= limit }

    private var limitText: String { "\(limit.formatted(.number)) px" }

    /// Opens the area picker, or goes straight to the capture bar for an area already picked (global points).
    /// autoStart begins capturing as soon as the bar is up, and autoScroll scrolls for the person too.
    func start(userInitiated: Bool = false, area: CGRect? = nil, screen: NSScreen? = nil, autoStart: Bool = false, autoScroll: Bool = false) {
        guard phase == .idle else { return }
        self.userInitiated = userInitiated
        if let area {
            present(area: area, screen: screen ?? Displays.screenUnderMouse())
            return startRequested(autoStart: autoStart, autoScroll: autoScroll)
        }
        phase = .selecting
        Task {
            guard let selection = await select(userInitiated: userInitiated) else {
                phase = .idle
                return
            }
            present(area: selection.rect, screen: selection.screen)
            startRequested(autoStart: autoStart, autoScroll: autoScroll)
        }
    }

    private func startRequested(autoStart: Bool, autoScroll: Bool) {
        if autoScroll {
            toggleAutoScroll()
        } else if autoStart {
            beginCapturing()
        }
    }

    /// Return and Escape from the bar's hotkeys.
    func handle(_ key: ScrollCaptureKey) {
        let stage: ScrollCaptureStage
        switch phase {
        case .idle, .selecting: return
        case .ready: stage = .ready
        case .capturing: stage = .capturing
        case .autoScrolling: stage = .autoScrolling
        case .finishing: stage = .finishing
        }
        switch ScrollCaptureCommand(key: key, stage: stage) {
        case .start: beginCapturing()
        case .done: finish()
        case .cancel: cancel()
        case nil: break
        }
    }

    /// Takes focus for the overlay only when a person asked for the capture, then hands it back
    /// so the content to scroll is active again.
    private func select(userInitiated: Bool) async -> AreaSelection? {
        await AreaSelectionOverlay.select(purpose: .scrolling, activating: userInitiated)
    }

    private func present(area: CGRect, screen: NSScreen, appearance: NSAppearance? = nil) {
        session &+= 1
        self.area = area
        phase = .ready
        worker = StitchWorker()
        latest = nil
        freshPreview = nil
        notice = nil
        pending = (0, 0)

        let appKitArea = Displays.appKitRect(fromGlobal: area)
        let outline = ScrollAreaOutline(around: area)
        let hud = ScrollCaptureHUD()
        hud.onStart = { [weak self] in self?.beginCapturing() }
        hud.onDone = { [weak self] in self?.finish() }
        hud.onCancel = { [weak self] in self?.cancel() }
        hud.onAutoScroll = { [weak self] in self?.toggleAutoScroll() }
        for panel in [outline, hud] as [NSPanel] {
            panel.appearance = appearance
            if isDebugPresentation {
                panel.level = .normal
            }
        }
        hud.place(beside: appKitArea, on: screen)
        self.outline = outline
        self.hud = hud
        render()
        if isDebugPresentation {
            outline.orderBack(nil)
        } else {
            outline.orderFrontRegardless()
        }
        hud.present(behind: isDebugPresentation)
        setKeysActive(true)
    }

    private func setKeysActive(_ active: Bool) {
        guard keysActive != active else { return }
        keysActive = active
        Hotkeys.setScrollCaptureKeysActive(active)
    }

    // MARK: Capturing

    private func beginCapturing() {
        guard phase == .ready else { return }
        phase = .capturing
        render()
        Task {
            guard await prepare(), phase == .capturing else { return }
            installScrollMonitor()
        }
    }

    /// Looks up the display once and grabs the first frame. Returns false quietly when the session
    /// was cancelled or replaced while waiting.
    private func prepare() async -> Bool {
        if grabber != nil { return true }
        let id = session
        let made: ScrollFrameGrabber
        do {
            made = try await ScrollFrameGrabber(rect: area)
        } catch {
            guard isStillCapturing(id) else { return false }
            Logger.pellicle.error("Scrolling capture failed to start: \(error.localizedDescription, privacy: .public)")
            teardown()
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return false
        }
        guard isStillCapturing(id) else { return false }
        grabber = made
        let first = await grab()
        guard isStillCapturing(id) else { return false }
        guard first != nil else {
            teardown()
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return false
        }
        return true
    }

    private func isStillCapturing(_ id: Int) -> Bool {
        session == id && (phase == .capturing || phase == .autoScrolling)
    }

    private func installScrollMonitor() {
        guard scrollMonitor == nil, !limitReached else { return }
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let scale = event.hasPreciseScrollingDeltas ? 1 : Self.pointsPerWheelLine
            let right = -event.scrollingDeltaX * scale
            let down = -event.scrollingDeltaY * scale
            MainActor.assumeIsolated { self?.scrolled(right: right, down: down) }
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    private func scrolled(right: Double, down: Double) {
        guard phase == .capturing, NSMouseInRect(NSEvent.mouseLocation, Displays.appKitRect(fromGlobal: area), false) else { return }
        pending.right = max(0, pending.right + right)
        pending.down = max(0, pending.down + down)
        requestGrab()
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.requestGrab()
        }
    }

    /// At most about ten grabs a second, one at a time; a request during a grab runs right after it.
    private func requestGrab() {
        guard phase == .capturing, !limitReached else { return }
        if isGrabbing {
            wantsGrab = true
            return
        }
        let wait = 0.1 - Date().timeIntervalSince(lastGrab)
        if wait > 0 {
            guard throttleTask == nil else { return }
            throttleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                self?.throttleTask = nil
                self?.requestGrab()
            }
            return
        }
        Task {
            await grab()
            if wantsGrab {
                wantsGrab = false
                requestGrab()
            }
        }
    }

    @discardableResult
    private func grab() async -> StitchUpdate? {
        guard let grabber, let hud, !isGrabbing else { return nil }
        let id = session
        isGrabbing = true
        lastGrab = Date()
        defer { isGrabbing = false }
        do {
            let frame = try await grabber.grab()
            guard session == id else { return nil }
            let consumed = pending
            let axis = latest?.axis ?? (consumed.right > consumed.down ? .horizontal : .vertical)
            let hint = Int(((axis == .horizontal ? consumed.right : consumed.down) * Double(grabber.scale)).rounded())
            let update = await worker.add(
                frame, previewBreadth: hud.previewPixelBreadth, scrollHint: hint > 0 ? hint : nil, hintAxis: axis
            )
            guard session == id else { return nil }
            if update.outcome.isAccepted {
                pending = (max(0, pending.right - consumed.right), max(0, pending.down - consumed.down))
            }
            apply(update)
            return update
        } catch {
            Logger.pellicle.error("Scrolling capture frame failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func apply(_ update: StitchUpdate) {
        guard phase != .idle else { return }
        switch update.outcome {
        case .noMatch where phase == .capturing:
            notice = .init(text: "Lost track of the content. Scroll back a little, then go on more slowly.", tone: .warning)
        case .appended, .started:
            notice = nil
        default:
            break
        }
        if update.outcome.isAccepted || latest == nil {
            latest = update
            freshPreview = update.preview ?? freshPreview
        }
        if limitReached {
            // Stop listening at the limit; the frames so far are kept and Done saves them.
            removeScrollMonitor()
            settleTask?.cancel()
            throttleTask?.cancel()
            throttleTask = nil
        }
        render()
    }

    // MARK: Auto-scroll

    private func toggleAutoScroll() {
        if phase == .autoScrolling {
            endAutoScroll(notice: nil)
            return
        }
        guard AXIsProcessTrusted() else {
            hud?.showAccessibilityHelp()
            return
        }
        guard phase == .ready || phase == .capturing, !limitReached else { return }
        phase = .autoScrolling
        removeScrollMonitor()
        notice = nil
        render()
        let id = session
        autoTask = Task { [weak self] in
            guard let self, await prepare() else { return }
            var planner = AutoScrollPlanner(viewport: area.width, area.height, axis: latest?.axis)
            var step = planner.start()
            while case .scroll(let axis, let points, let settle) = step {
                await glide(axis: axis, points: points)
                if axis == .horizontal { pending.right = max(0, pending.right + points) } else { pending.down = max(0, pending.down + points) }
                try? await Task.sleep(for: .seconds(settle))
                guard !Task.isCancelled, session == id, phase == .autoScrolling else { return }
                guard let update = await grab() else {
                    step = .stop(.lostTrack)
                    break
                }
                guard !Task.isCancelled, phase == .autoScrolling else { return }
                step = planner.next(after: update.outcome, length: update.length, limit: limit, stitcherAxis: update.axis)
            }
            guard !Task.isCancelled, session == id, phase == .autoScrolling, case .stop(let reason) = step else { return }
            switch reason {
            case .reachedEnd:
                finish()
            case .limit:
                endAutoScroll(notice: nil)
            case .noProgress:
                endAutoScroll(notice: .init(text: "Auto-scroll couldn't move this content. Scroll it by hand instead.", tone: .warning))
            case .lostTrack:
                endAutoScroll(notice: .init(text: "Auto-scroll lost its place and stopped. Scroll back a little, then carry on by hand.", tone: .warning))
            }
        }
    }

    /// Back to scrolling by hand, keeping every frame stitched so far.
    private func endAutoScroll(notice: ScrollCaptureHUD.Message?) {
        guard phase == .autoScrolling else { return }
        autoTask?.cancel()
        autoTask = nil
        phase = .capturing
        self.notice = notice
        if latest != nil { installScrollMonitor() }
        render()
    }

    /// Scrolls the content by `points` in small eased steps, so it glides like a trackpad scroll
    /// instead of jumping, and the person can follow what's being captured.
    private func glide(axis: ScrollStitcher.Axis, points: Double) async {
        let duration = min(0.36, max(0.18, abs(points) / 2400))
        let ticks = max(1, Int((duration * 60).rounded()))
        var sent = 0.0
        for tick in 1...ticks {
            guard !Task.isCancelled, phase == .autoScrolling else { return }
            let t = Double(tick) / Double(ticks)
            let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            let delta = (points * eased - sent).rounded()
            if delta != 0 {
                postScroll(axis: axis, points: Int(delta))
                sent += delta
            }
            if tick < ticks { try? await Task.sleep(for: .milliseconds(16)) }
        }
    }

    private func postScroll(axis: ScrollStitcher.Axis, points: Int) {
        let vertical = axis == .vertical ? Int32(-points) : 0
        let horizontal = axis == .horizontal ? Int32(-points) : 0
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0) else { return }
        event.location = CGPoint(x: area.midX, y: area.midY)
        event.post(tap: .cghidEventTap)
    }

    // MARK: Finishing

    private func finish() {
        guard phase == .capturing || phase == .autoScrolling else { return }
        phase = .finishing
        autoTask?.cancel()
        removeScrollMonitor()
        render()
        Task {
            while isGrabbing {
                try? await Task.sleep(for: .milliseconds(20))
            }
            let image = await worker.compose()
            let scale = grabber?.scale ?? 1
            let rect = grabber?.rect ?? area
            teardown()
            guard let image else {
                HUD.show("Couldn't stitch the capture", symbol: "exclamationmark.triangle")
                return
            }
            await AppCoordinator.shared.deliver(Capture(kind: .image(image, scale: scale), sourceRect: rect), userInitiated: userInitiated)
        }
    }

    private func cancel() {
        teardown()
    }

    private func teardown() {
        session &+= 1
        setKeysActive(false)
        removeScrollMonitor()
        for task in [throttleTask, settleTask, autoTask] { task?.cancel() }
        throttleTask = nil
        settleTask = nil
        autoTask = nil
        hud?.orderOut(nil)
        outline?.orderOut(nil)
        hud = nil
        outline = nil
        grabber = nil
        latest = nil
        freshPreview = nil
        notice = nil
        wantsGrab = false
        pending = (0, 0)
        limit = Self.maxLength
        isDebugPresentation = false
        phase = .idle
    }

    private func render() {
        guard let hud else { return }
        var state = ScrollCaptureHUD.State()
        state.frames = latest?.frames ?? 0
        state.length = latest?.length ?? 0
        state.limit = limit
        state.axis = latest?.axis
        state.autoScrollAvailable = AXIsProcessTrusted()
        state.areaSize = area.size
        let nearlyFull = Double(state.length) >= Double(limit) * Self.warningFraction
        switch phase {
        case .idle, .selecting, .ready:
            state.phase = .ready
            state.message = .init(text: "Click Start or press Return, then scroll slowly.")
        case .capturing:
            state.phase = .capturing
            if limitReached {
                state.message = .init(text: "Reached the \(limitText) limit, so capturing stopped. Press Return to save.", tone: .warning)
            } else if let notice {
                state.message = notice
            } else if nearlyFull {
                state.message = .init(text: "Nearly at the \(limitText) limit. Press Return to save soon.", tone: .warning)
            } else if latest != nil {
                state.message = .init(text: "Scroll slowly. Press Return at the end.")
            }
        case .autoScrolling:
            state.phase = .autoScrolling
            state.message = nearlyFull
                ? .init(text: "Nearly at the \(limitText) limit.", tone: .warning)
                : .init(text: "Scrolling for you. Press Return to stop and save.")
        case .finishing:
            state.phase = .finishing
        }
        hud.apply(state, preview: freshPreview)
        freshPreview = nil
        outline?.apply(phase == .ready ? .ready : state.message?.tone == .warning ? .warning : .capturing)
    }

    #if DEBUG
    var debugHasGrabber: Bool { grabber != nil }
    var debugFrameCount: Int { latest?.frames ?? 0 }
    var debugLength: Int { latest?.length ?? 0 }
    var debugAxis: ScrollStitcher.Axis? { latest?.axis }
    var debugIsListening: Bool { scrollMonitor != nil }
    func debugBegin() { beginCapturing() }
    func debugCancel() { cancel() }
    func debugFinish() { finish() }

    /// Shows the outline and controls for a given rect without the selection overlay, feeding
    /// frames from files instead of the screen. Windows sit at normal level, behind other apps.
    var debugPhase: String { "\(phase)" }

    func debugPresent(area: CGRect, state: String, frames: [CGImage], appearance: NSAppearance?, limit: Int? = nil) {
        if phase != .idle { teardown() }
        isDebugPresentation = true
        let screen = Displays.screen(mostlyContaining: Displays.appKitRect(fromGlobal: area)) ?? Displays.screenUnderMouse()
        present(area: area, screen: screen, appearance: appearance)
        if let limit { self.limit = limit }
        Task {
            if !frames.isEmpty {
                phase = .capturing
                for frame in frames {
                    let update = await worker.add(frame, previewBreadth: hud?.previewPixelBreadth ?? 608)
                    apply(update)
                }
            }
            switch state {
            case "ready":
                phase = .ready
            case "auto":
                phase = .autoScrolling
            case "finishing":
                phase = .finishing
            case "nomatch":
                phase = .capturing
                notice = .init(text: "Lost track of the content. Scroll back a little, then go on more slowly.", tone: .warning)
            case "noprogress":
                phase = .capturing
                notice = .init(text: "Auto-scroll couldn't move this content. Scroll it by hand instead.", tone: .warning)
            default:
                break
            }
            render()
            if state == "help" { hud?.showAccessibilityHelp() }
            hud?.orderBack(nil)
        }
    }
    #endif
}
