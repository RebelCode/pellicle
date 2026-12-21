import AVFoundation
import AppKit
import Quartz
import Utilities

final class QuickAccessPanel: NSPanel {
    static let shadowPadding = Design.Floating.shadowOutset

    private(set) var cardSize: NSSize
    /// restorable is false when the card's file went to the Trash.
    var onDismiss: ((_ restorable: Bool) -> Void)?
    var onConvertToGIF: (() -> Void)?
    var onCancelConversion: (() -> Void)?
    var onCloseAll: (() -> Void)?
    var onSaveAll: (() -> Void)?
    /// Where the controller placed the card; a swipe moves the window away from it and back.
    var restingFrame = NSRect.zero

    private let cardView: QuickAccessView
    private let size: QuickAccessSize
    private var autoCloseTask: Task<Void, Never>?
    private var isDismissing = false
    private var previousKeyWindow: NSWindow?
    private var holdsKeyboard = false
    private var swipe = SwipeState()
    private var quickLookActivatedApp = false
    var isBusy = false
    /// Hidden with Show or Hide Thumbnails: off screen, still in the stack, its auto-close waiting.
    private(set) var isConcealed = false

    /// The card's capture, including a file it was saved to and the GIF once converted.
    var capture: Capture { cardView.capture }
    var isConverting: Bool { cardView.isConverting }

    init(capture: Capture, size: QuickAccessSize, forceHover: Bool, previewProgress: Double? = nil) {
        self.size = size
        var content = CGSize.zero
        if let image = capture.image {
            content = CGSize(width: CGFloat(image.width) / capture.scale, height: CGFloat(image.height) / capture.scale)
        }
        cardSize = QuickAccessLayout.cardSize(for: content, size: size)
        let frame = NSRect(origin: .zero, size: Self.windowSize(for: cardSize))
        cardView = QuickAccessView(frame: frame, capture: capture, forceHover: forceHover)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        cardView.panel = self
        contentView = cardView
        scheduleAutoClose()
        if let previewProgress {
            cardView.showProgress(previewProgress)
        }
    }

    func frame(forCardOrigin origin: NSPoint) -> NSRect {
        NSRect(origin: NSPoint(x: origin.x - Self.shadowPadding, y: origin.y - Self.shadowPadding), size: Self.windowSize(for: cardSize))
    }

    private static func windowSize(for card: NSSize) -> NSSize {
        NSSize(width: card.width + shadowPadding * 2, height: card.height + shadowPadding * 2)
    }

    /// Calls ready once the card knows its final size: at once for images, after the first frame for recordings.
    /// A recording is measured against the area it recorded, or at displayScale when that isn't known.
    func prepare(displayScale: CGFloat, _ ready: @escaping () -> Void) {
        guard case .video(let url, _) = capture.kind else { return ready() }
        let maximum = size.maximum
        let recordedArea = capture.sourceRect?.size
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            var content = CGSize.zero
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let loaded = try? await track.load(.naturalSize, .preferredTransform) {
                let oriented = loaded.0.applying(loaded.1)
                let pixels = CGSize(width: abs(oriented.width), height: abs(oriented.height))
                content = QuickAccessLayout.videoContentSize(pixelSize: pixels, recordedArea: recordedArea, fallbackScale: displayScale)
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maximum.width * 2, height: maximum.height * 2)
            let poster = try? await generator.image(at: .zero).image
            let seconds = try? await asset.load(.duration).seconds
            guard let self else { return }
            if content != .zero {
                resizeCard(to: QuickAccessLayout.cardSize(for: content, size: size))
            }
            cardView.setVideo(poster: poster, duration: seconds.flatMap { $0.isFinite ? $0 : nil })
            ready()
        }
    }

    private func resizeCard(to newSize: NSSize) {
        guard newSize != cardSize else { return }
        cardSize = newSize
        setContentSize(Self.windowSize(for: newSize))
    }

    func showProgress(_ value: Double) {
        cardView.showProgress(value)
    }

    func conversionFinished(_ capture: Capture) {
        cardView.finishConversion(with: capture)
        scheduleAutoClose()
    }

    func conversionFailed() {
        cardView.failConversion()
        scheduleAutoClose()
    }

    func setNewest(_ newest: Bool, animated: Bool) {
        cardView.setNewest(newest, animated: animated)
    }

    /// Saves the card for Save All, returning where it went, or nil when it couldn't be saved.
    func saveForSaveAll() -> URL? {
        cardView.saveForSaveAll()
    }

    func conceal() {
        guard !isConcealed, !isDismissing else { return }
        isConcealed = true
        autoCloseTask?.cancel()
        returnKeyboard()
        cardView.endHover()
        orderOut(nil)
    }

    func reveal() {
        guard isConcealed, !isDismissing else { return }
        isConcealed = false
        setFrame(restingFrame == .zero ? frame : restingFrame, display: false)
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.15 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
        scheduleAutoClose()
    }

    override var canBecomeKey: Bool { true }

    /// The card stays inside the visible frame on its own; only its transparent shadow margin may reach under
    /// the menu bar, so AppKit mustn't push a top-corner card down to keep the whole window clear of it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    // MARK: Keyboard

    /// While the pointer is over the card it takes the keyboard, so its shortcuts work without activating the app.
    func takeKeyboard() {
        guard !isKeyWindow, !isDismissing else { return }
        previousKeyWindow = NSApp.keyWindow
        holdsKeyboard = true
        makeKey()
    }

    /// Gives the keyboard back: to the window that had it inside this app, otherwise to the frontmost app,
    /// which gets it back as soon as this panel stops being key.
    func returnKeyboard() {
        guard holdsKeyboard else { return }
        holdsKeyboard = false
        defer { previousKeyWindow = nil }
        guard isKeyWindow, !isBusy else { return }
        if let previous = previousKeyWindow, previous.isVisible, NSApp.isActive {
            previous.makeKey()
        } else if !NSApp.isActive {
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.contains(.command), handle(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !handle(event) { super.keyDown(with: event) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        guard let command = QuickAccessCommand.command(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
            command: flags.contains(.command), shift: flags.contains(.shift)
        ) else { return false }
        cardView.perform(command, keepOpen: flags.contains(.option))
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss(animated: true)
    }

    // MARK: Swipe

    private struct SwipeState {
        var isTracking = false
        var isHorizontal: Bool?
        var offset: CGFloat = 0
        var velocity: CGFloat = 0
        var lastTimestamp: TimeInterval = 0
        var shown = QuickAccessSwipe.Outcome.settle
    }

    var isSwiping: Bool { swipe.isTracking && swipe.isHorizontal == true }

    private var edgeDirection: CGFloat {
        SettingsStore.shared.quickAccessCorner.isLeft ? -1 : 1
    }

    /// Two-finger swipes on a trackpad: towards the screen edge closes the card, away from it saves.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, !isDismissing, !isConverting else { return super.scrollWheel(with: event) }
        if !event.momentumPhase.isEmpty { return }
        switch event.phase {
        case .began, .mayBegin:
            swipe = SwipeState(isTracking: true, lastTimestamp: event.timestamp)
            autoCloseTask?.cancel()
        case .changed:
            guard swipe.isTracking else { return }
            if swipe.isHorizontal == nil {
                guard abs(event.scrollingDeltaX) + abs(event.scrollingDeltaY) > 1 else { return }
                swipe.isHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }
            guard swipe.isHorizontal == true else { return }
            let delta = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            let elapsed = max(event.timestamp - swipe.lastTimestamp, 1.0 / 120)
            swipe.velocity = swipe.velocity * 0.4 + (delta / elapsed) * 0.6
            swipe.lastTimestamp = event.timestamp
            swipe.offset += delta
            applySwipe(offset: swipe.offset)
        case .ended, .cancelled:
            guard swipe.isTracking else { return }
            let horizontal = swipe.isHorizontal == true
            let offset = swipe.offset
            let velocity = event.phase == .cancelled ? 0 : swipe.velocity
            swipe = SwipeState()
            guard horizontal else { return scheduleAutoClose() }
            finishSwipe(offset: offset, velocity: velocity)
        default:
            break
        }
    }

    func applySwipe(offset: CGFloat) {
        let width = cardSize.width
        let shown = QuickAccessSwipe.displayedOffset(offset, edgeDirection: edgeDirection, cardWidth: width)
        let towardEdge = max(0, shown * edgeDirection)
        setFrameOrigin(NSPoint(x: restingFrame.minX + shown, y: restingFrame.minY))
        alphaValue = 1 - min(towardEdge / (width * 1.2), 0.6)
        let outcome = QuickAccessSwipe.outcome(offset: offset, edgeDirection: edgeDirection, cardWidth: width)
        if outcome != swipe.shown {
            swipe.shown = outcome
            if outcome != .settle {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        cardView.showSwipeHint(progress: max(0, -shown * edgeDirection) / (width * 0.4), armed: outcome == .save)
    }

    func finishSwipe(offset: CGFloat, velocity: CGFloat) {
        switch QuickAccessSwipe.outcome(offset: offset, velocity: velocity, edgeDirection: edgeDirection, cardWidth: cardSize.width) {
        case .close:
            dismiss(animated: true)
        case .save:
            cardView.showSwipeHint(progress: 0, armed: false)
            settle()
            cardView.perform(.save, keepOpen: false)
        case .settle:
            cardView.showSwipeHint(progress: 0, armed: false)
            settle()
            scheduleAutoClose()
        }
    }

    private func settle() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.32
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            animator().setFrame(restingFrame, display: true)
            animator().alphaValue = 1
        }
    }

    // MARK: Appear and dismiss

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func slideIn(from corner: QuickAccessCorner) {
        let target = restingFrame == .zero ? frame : restingFrame
        let shift = reduceMotion ? 0 : cardSize.width * 0.5 + Self.shadowPadding
        setFrame(target.offsetBy(dx: corner.isLeft ? -shift : shift, dy: 0), display: false)
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.2 : 0.42
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            animator().setFrame(target, display: true)
            animator().alphaValue = 1
        }
    }

    func dismiss(animated: Bool, notify: Bool = true, restorable: Bool = true) {
        guard !isDismissing else { return }
        isDismissing = true
        autoCloseTask?.cancel()
        returnKeyboard()
        guard animated else { return finishDismiss(notify: notify, restorable: restorable) }
        let direction = edgeDirection
        let swipedTowardEdge = (frame.minX - restingFrame.minX) * direction > 8
        let distance = reduceMotion ? 0 : (swipedTowardEdge ? cardSize.width + Self.shadowPadding : 48)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.15 : 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.9, 0.6)
            animator().setFrame(frame.offsetBy(dx: distance * direction, dy: 0), display: true)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in self?.finishDismiss(notify: notify, restorable: restorable) }
        }
    }

    private func finishDismiss(notify: Bool, restorable: Bool) {
        isConcealed = false
        orderOut(nil)
        if notify { onDismiss?(restorable) }
    }

    func scheduleAutoClose() {
        autoCloseTask?.cancel()
        let seconds = SettingsStore.shared.quickAccessAutoClose
        guard seconds > 0 else { return }
        autoCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !isConcealed else { return }
            if cardView.isHovering || cardView.isConverting || isBusy || isSwiping {
                scheduleAutoClose()
            } else {
                dismiss(animated: true)
            }
        }
    }

    // MARK: Quick Look

    func showQuickLook() {
        guard let preview = QLPreviewPanel.shared() else { return }
        if preview.isVisible {
            preview.orderOut(nil)
            return
        }
        isBusy = true
        quickLookActivatedApp = !NSApp.isActive
        NSApp.activate()
        makeKey()
        preview.makeKeyAndOrderFront(nil)
    }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            isBusy = false
            if quickLookActivatedApp {
                quickLookActivatedApp = false
                NSApp.deactivate()
            }
            scheduleAutoClose()
        }
    }

    #if DEBUG
    func debugPerform(_ command: QuickAccessCommand, keepOpen: Bool) {
        cardView.perform(command, keepOpen: keepOpen)
    }

    var debugMenuTitles: [String] { cardView.debugMenuTitles }
    var debugIsNewest: Bool { cardView.isNewest }

    func debugMenuItem(_ title: String) -> NSMenuItem? { cardView.debugMenuItem(title) }
    #endif
}

extension QuickAccessPanel: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        cardView.quickLookURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        cardView.quickLookURL.map { $0 as NSURL }
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        cardView.fittedContentRect.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: (any QLPreviewItem)!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        cardView.thumbnail
    }
}
