import AppKit
import ApplicationServices
import OSLog
import Stitching

/// Scrolling capture: pick an area, then frames of it are grabbed while the person scrolls
/// (or while Pellicle auto-scrolls) and stitched into one tall image.
final class ScrollCaptureController {
    static let shared = ScrollCaptureController()
    static let maxHeight = 20_000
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
    private var pendingScroll = 0.0
    private var lastGrab = Date.distantPast
    private var throttleTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var autoTask: Task<Void, Never>?
    private var latest: StitchUpdate?
    private var notice: String?
    private var isDebugPresentation = false
    /// Bumped on every present and teardown so work that outlives its session can tell it's stale.
    private var session = 0

    var isActive: Bool { phase != .idle }

    private var limitReached: Bool { (latest?.height ?? 0) >= Self.maxHeight }

    func start(userInitiated: Bool = false) {
        guard phase == .idle else { return }
        phase = .selecting
        Task {
            guard let selection = await select(userInitiated: userInitiated) else {
                phase = .idle
                return
            }
            present(area: selection.rect, screen: selection.screen)
        }
    }

    /// Takes focus for the overlay only when a person asked for the capture, then hands it back
    /// so the content to scroll is active again.
    private func select(userInitiated: Bool) async -> AreaSelection? {
        guard userInitiated else { return await AreaSelectionOverlay.select(purpose: .scrolling) }
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        let selection = await AreaSelectionOverlay.select(purpose: .scrolling)
        if let previous, previous != NSRunningApplication.current {
            previous.activate(options: [])
        }
        return selection
    }

    private func present(area: CGRect, screen: NSScreen, appearance: NSAppearance? = nil) {
        session &+= 1
        self.area = area
        phase = .ready
        worker = StitchWorker()
        latest = nil
        notice = nil
        pendingScroll = 0

        let appKitArea = Displays.appKitRect(fromGlobal: area)
        let outline = ScrollAreaOutline(around: appKitArea)
        let hud = ScrollCaptureHUD()
        hud.onStart = { [weak self] in self?.beginCapturing() }
        hud.onDone = { [weak self] in self?.finish() }
        hud.onCancel = { [weak self] in self?.cancel() }
        hud.onAutoScroll = { [weak self] in self?.autoScroll() }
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
            hud.orderBack(nil)
        } else {
            outline.orderFrontRegardless()
            hud.orderFrontRegardless()
        }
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
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let points = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * Self.pointsPerWheelLine
            MainActor.assumeIsolated { self?.scrolled(downBy: -points) }
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    private func scrolled(downBy points: Double) {
        guard phase == .capturing, NSMouseInRect(NSEvent.mouseLocation, Displays.appKitRect(fromGlobal: area), false) else { return }
        pendingScroll = max(0, pendingScroll + points)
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
            let hint = Int((pendingScroll * Double(grabber.scale)).rounded())
            let consumed = pendingScroll
            let update = await worker.add(frame, previewWidth: hud.previewPixelWidth, scrollHint: hint > 0 ? hint : nil)
            guard session == id else { return nil }
            if update.outcome.isAccepted { pendingScroll = max(0, pendingScroll - consumed) }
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
        case .noMatch:
            notice = "Lost track of the content. Scroll back up a little, then go on more slowly."
        case .appended, .started:
            notice = nil
        default:
            break
        }
        if update.outcome.isAccepted || latest == nil {
            latest = update
        }
        render()
    }

    // MARK: Auto-scroll

    private func autoScroll() {
        guard AXIsProcessTrusted() else {
            hud?.showAccessibilityHelp()
            return
        }
        guard phase == .ready || phase == .capturing else { return }
        phase = .autoScrolling
        removeScrollMonitor()
        render()
        autoTask = Task { [weak self] in
            guard let self, await prepare() else { return }
            var step = max(40, Int(area.height * 0.6))
            var unchanged = 0
            for _ in 0..<500 {
                guard !Task.isCancelled, phase == .autoScrolling, !limitReached else { break }
                postScroll(points: step)
                pendingScroll += Double(step)
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let update = await grab() else { break }
                switch update.outcome {
                case .duplicate:
                    unchanged += 1
                case .noMatch, .ambiguous:
                    unchanged = 0
                    step = max(40, step / 2)
                default:
                    unchanged = 0
                }
                if unchanged >= 2 { break }
            }
            if !Task.isCancelled, phase == .autoScrolling {
                finish()
            }
        }
    }

    private func postScroll(points: Int) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-points), wheel2: 0, wheel3: 0) else { return }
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
            AppCoordinator.shared.didCapture(Capture(kind: .image(image, scale: scale), sourceRect: rect))
        }
    }

    private func cancel() {
        teardown()
    }

    private func teardown() {
        session &+= 1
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
        notice = nil
        wantsGrab = false
        pendingScroll = 0
        isDebugPresentation = false
        phase = .idle
    }

    private func render() {
        guard let hud else { return }
        let hudPhase: ScrollCaptureHUD.Phase
        let status: String
        switch phase {
        case .idle, .selecting, .ready:
            hudPhase = .ready
            status = "Click Start, then scroll down through the content at a steady pace."
        case .capturing:
            hudPhase = .capturing
            if limitReached {
                status = "That's as tall as a capture can get. Click Done to finish."
            } else if latest == nil {
                status = "Getting ready…"
            } else {
                status = notice ?? "Scroll down slowly. Click Done when you reach the end."
            }
        case .autoScrolling:
            hudPhase = .autoScrolling
            status = "Scrolling for you. Click Done to stop early."
        case .finishing:
            hudPhase = .finishing
            status = "Stitching…"
        }
        hud.update(
            phase: hudPhase, status: status, frames: latest?.frames ?? 0, height: latest?.height ?? 0,
            preview: latest?.preview, autoScrollAvailable: AXIsProcessTrusted()
        )
    }

    #if DEBUG
    var debugHasGrabber: Bool { grabber != nil }
    var debugFrameCount: Int { latest?.frames ?? 0 }
    func debugBegin() { beginCapturing() }
    func debugCancel() { cancel() }
    func debugFinish() { finish() }

    /// Shows the outline and controls for a given rect without the selection overlay, feeding
    /// frames from files instead of the screen. Windows sit at normal level, behind other apps.
    func debugPresent(area: CGRect, state: String, frames: [CGImage], appearance: NSAppearance?) {
        if phase != .idle { teardown() }
        isDebugPresentation = true
        let screen = Displays.screen(mostlyContaining: Displays.appKitRect(fromGlobal: area)) ?? Displays.screenUnderMouse()
        present(area: area, screen: screen, appearance: appearance)
        Task {
            if !frames.isEmpty {
                phase = .capturing
                for frame in frames {
                    let update = await worker.add(frame, previewWidth: hud?.previewPixelWidth ?? 448)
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
            case "help":
                hud?.showAccessibilityHelp()
            case "nomatch":
                phase = .capturing
                notice = "Lost track of the content. Scroll back up a little, then go on more slowly."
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
