import AppKit
import Observation
import Utilities

@Observable
final class PinController {
    static let shared = PinController()

    private(set) var lockedCount = 0
    private(set) var count = 0
    private(set) var areHidden = false
    @ObservationIgnored private var windows: [PinWindow] = []

    func pin(capture: Capture, sendToBack: Bool = false) {
        guard let image = capture.image else {
            HUD.show("Only screenshots can be pinned", symbol: "pin.slash")
            return
        }
        unlockAll()
        if areHidden { showAll() }
        let window = PinWindow(capture: capture, image: image)
        window.onClose = { [weak self] window in self?.remove(window) }
        window.onLockChange = { [weak self] in self?.refreshCounts() }
        window.place(offset: CGFloat(windows.count % 6) * 24)
        windows.append(window)
        refreshCounts()
        window.present(behindOthers: sendToBack)
    }

    #if DEBUG
    var debugWindows: [NSPanel] { windows }

    func debugCapture(of window: NSPanel) -> Capture? {
        (window as? PinWindow)?.capture
    }

    func applyDebug(scale: Double?, opacity: Double?, locked: Bool, hover: Bool, label: Bool, holdLabel: Bool = false) {
        guard let window = windows.last else { return }
        window.debugHoldsLabel = holdLabel
        if let scale { window.setScale(scale, showsLabel: label) }
        if let opacity { window.setOpacity(opacity, showsLabel: label && scale == nil) }
        if locked { window.setLocked(true) }
        if hover { window.debugShowControls() }
    }
    #endif

    /// Pins this capture or, when one already shows it, brings that pin forward with the new image.
    func pinOrUpdate(capture: Capture) {
        guard let image = capture.image else { return pin(capture: capture) }
        guard let existing = windows.last(where: { $0.capture.id == capture.id }) else { return pin(capture: capture) }
        if areHidden { showAll() }
        existing.replaceImage(image, scale: capture.scale)
        existing.orderFrontRegardless()
        existing.flash()
    }

    func hasPin(for id: UUID) -> Bool {
        windows.contains { $0.capture.id == id }
    }

    /// A pin follows its capture: when the capture is edited, cropped or annotated, its pins show the result.
    func updatePins(for id: UUID, image: CGImage, scale: CGFloat) {
        for window in windows where window.capture.id == id {
            window.replaceImage(image, scale: scale)
        }
    }

    func refreshBorders() {
        windows.forEach { $0.refreshBorder() }
    }

    func unlockAll() {
        for window in windows where window.isLocked {
            window.setLocked(false)
        }
        refreshCounts()
    }

    func closeAll() {
        windows.forEach { $0.dismiss() }
    }

    func toggleHidden() {
        areHidden ? showAll() : hideAll()
    }

    private func hideAll() {
        guard !windows.isEmpty else { return }
        areHidden = true
        windows.forEach { $0.conceal() }
    }

    private func showAll() {
        areHidden = false
        windows.forEach { $0.reveal() }
    }

    private func remove(_ window: PinWindow) {
        windows.removeAll { $0 === window }
        if windows.isEmpty { areHidden = false }
        refreshCounts()
    }

    private func refreshCounts() {
        count = windows.count
        lockedCount = windows.filter(\.isLocked).count
    }
}

private final class PinWindow: NSPanel {
    private(set) var capture: Capture
    var onClose: ((PinWindow) -> Void)?
    var onLockChange: (() -> Void)?
    private(set) var isLocked = false
    private(set) var scale = 1.0
    private(set) var opacity = 1.0
    private var baseSize: NSSize
    private let content: PinContentView
    private var controls: PinControlsPanel?
    /// How many of the bar's optional controls the current controls panel holds.
    private var barExtras = 0
    private var pointerOverPin = false
    private var pointerOverControls = false
    private var hideControlsTask: Task<Void, Never>?
    private var isClosing = false

    init(capture: Capture, image: CGImage) {
        self.capture = capture
        baseSize = NSSize(width: CGFloat(image.width) / capture.scale, height: CGFloat(image.height) / capture.scale)
        content = PinContentView(image: image, scale: capture.scale)
        super.init(contentRect: NSRect(origin: .zero, size: baseSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        content.owner = self
        contentView = content
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let step: CGFloat = flags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53, 51, 117: dismiss(); return
        case 123: nudge(dx: -step, dy: 0); return
        case 124: nudge(dx: step, dy: 0); return
        case 125: nudge(dx: 0, dy: -step); return
        case 126: nudge(dx: 0, dy: step); return
        default: break
        }
        guard flags.contains(.command) else {
            super.keyDown(with: event)
            return
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": copyImage()
        case "s": saveImage()
        case "w": dismiss()
        case "0": resetScale()
        case "=", "+": setScale(PinScale.adjusted(scale, by: 0.1), animated: true)
        case "-": setScale(PinScale.adjusted(scale, by: -0.1), animated: true)
        default: super.keyDown(with: event)
        }
    }

    /// Over the source area when the capture has one, clamped to the display holding most of that area;
    /// otherwise centred on the display under the mouse.
    func place(offset: CGFloat) {
        var screen = Displays.screenUnderMouse()
        var origin: NSPoint
        if let source = capture.sourceRect {
            let area = Displays.appKitRect(fromGlobal: source)
            origin = NSPoint(x: area.minX, y: area.maxY - baseSize.height)
            if let holder = Displays.screen(mostlyContaining: area), !holder.frame.intersection(area).isNull {
                screen = holder
            }
        } else {
            origin = NSPoint(x: screen.visibleFrame.midX - baseSize.width / 2 + offset, y: screen.visibleFrame.midY - baseSize.height / 2 - offset)
        }
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - baseSize.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - baseSize.height))
        setFrameOrigin(origin)
    }

    func present(behindOthers: Bool) {
        alphaValue = 0
        if behindOthers {
            orderBack(nil)
        } else {
            orderFrontRegardless()
        }
        invalidateShadow()
        Task { await fade(to: opacity, duration: 0.16) }
    }

    func conceal() {
        hideControls(immediately: true)
        orderOut(nil)
    }

    func reveal() {
        present(behindOthers: false)
    }

    func setScale(_ newScale: Double, animated: Bool = false, showsLabel: Bool = true) {
        let clamped = PinScale.clamped(newScale)
        let center = NSPoint(x: frame.midX, y: frame.midY)
        scale = clamped
        let size = NSSize(width: (baseSize.width * clamped).rounded(), height: (baseSize.height * clamped).rounded())
        let target = NSRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(), width: size.width, height: size.height)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            Task {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animator().setFrame(target, display: true)
                }
                invalidateShadow()
                rebuildControlsIfNeeded()
                positionControls()
            }
        } else {
            setFrame(target, display: true)
            invalidateShadow()
            rebuildControlsIfNeeded()
        }
        positionControls()
        if showsLabel { content.flashLabel(PinScale.label(for: clamped)) }
    }

    func setOpacity(_ value: Double, showsLabel: Bool = true) {
        opacity = PinOpacity.adjusted(value, by: 0)
        alphaValue = opacity
        if showsLabel { content.flashLabel(PinOpacity.label(for: opacity)) }
    }

    func adjustOpacity(by amount: Double) {
        setOpacity(PinOpacity.adjusted(opacity, by: amount))
    }

    func resetScale() {
        setScale(1, animated: true)
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        ignoresMouseEvents = locked
        if locked { hideControls(immediately: true) }
        content.showLocked(locked)
        onLockChange?()
    }

    func dismiss() {
        guard !isClosing else { return }
        isClosing = true
        hideControls(immediately: true)
        Task {
            await fade(to: 0, duration: 0.12)
            orderOut(nil)
            onClose?(self)
        }
    }

    /// Swaps in an edited image, keeping the pin's top-left corner, zoom and opacity where they were.
    func replaceImage(_ image: CGImage, scale imageScale: CGFloat) {
        var updated = Capture(id: capture.id, kind: .image(image, scale: imageScale), sourceRect: capture.sourceRect, createdAt: capture.createdAt)
        updated.isWindow = capture.isWindow
        capture = updated
        baseSize = NSSize(width: CGFloat(image.width) / imageScale, height: CGFloat(image.height) / imageScale)
        content.setImage(image, scale: imageScale)
        let size = NSSize(width: (baseSize.width * scale).rounded(), height: (baseSize.height * scale).rounded())
        let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
        rebuildControlsIfNeeded()
        positionControls()
    }

    /// A brief brightening, so a pin brought forward from the editor is easy to spot.
    func flash() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        content.flash()
    }

    func refreshBorder() {
        content.refreshEdge()
        invalidateShadow()
    }

    /// Drags the image out as a file, into Finder, Mail or any app that takes images. The pin stays.
    func beginFileDrag(with event: NSEvent, from view: NSView) {
        guard let url = try? OutputService.shared.fileForDragging(capture) else {
            HUD.show("Couldn't prepare the file", symbol: "exclamationmark.triangle")
            return
        }
        // From the pin itself the bar steps aside; from the bar's own button it has to stay, as the drag's source.
        if view === content { hideControls(immediately: true) }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(cgImage: content.image, size: frame.size)
        let fitted = PinWindow.fit(frame.size, in: NSSize(width: 220, height: 160))
        let location = view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: location.x - fitted.width / 2, y: location.y - fitted.height / 2, width: fitted.width, height: fitted.height), contents: preview)
        let session = view.beginDraggingSession(with: [item], event: event, source: content)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    private static func fit(_ size: NSSize, in box: NSSize) -> NSSize {
        guard size.width > 0, size.height > 0 else { return box }
        let factor = min(box.width / size.width, box.height / size.height, 1)
        return NSSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
    }

    func copyImage() {
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    func saveImage() {
        do {
            _ = try OutputService.shared.save(capture)
            HUD.show("Saved", symbol: "checkmark.circle")
        } catch {
            HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
        }
    }

    func annotate() {
        AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
    }

    func copyText() {
        guard let image = capture.image else { return }
        Task { await TextCaptureController.shared.recognize(image: image) }
    }

    func lock() {
        setLocked(true)
        HUD.show("Locked. Unlock from the menu bar", symbol: "lock")
    }

    func beginDrag(with event: NSEvent) {
        hideControls(immediately: true)
        performDrag(with: event)
        if pointerOverPin { showControls() }
    }

    private func nudge(dx: CGFloat, dy: CGFloat) {
        setFrameOrigin(NSPoint(x: frame.minX + dx, y: frame.minY + dy))
    }

    private func fade(to value: Double, duration: TimeInterval) async {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = value
            return
        }
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: value > 0 ? .easeOut : .easeIn)
            animator().alphaValue = value
        }
    }

    func pointerOverPinChanged(_ inside: Bool) {
        pointerOverPin = inside
        inside ? showControls() : scheduleHideControls()
    }

    func pointerOverControlsChanged(_ inside: Bool) {
        pointerOverControls = inside
        inside ? showControls() : scheduleHideControls()
    }

    #if DEBUG
    var debugHoldsLabel: Bool {
        get { content.debugHoldsLabel }
        set { content.debugHoldsLabel = newValue }
    }

    func debugShowControls() {
        pointerOverPin = true
        showControls()
    }
    #endif

    private func showControls() {
        hideControlsTask?.cancel()
        guard !isLocked, !isClosing, isVisible else { return }
        let panel = controls ?? makeControls()
        if panel.parent == nil {
            positionControls()
            panel.alphaValue = 0
            addChildWindow(panel, ordered: .above)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private func scheduleHideControls() {
        hideControlsTask?.cancel()
        hideControlsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, !pointerOverPin, !pointerOverControls else { return }
            hideControls(immediately: false)
        }
    }

    private func hideControls(immediately: Bool) {
        hideControlsTask?.cancel()
        guard let panel = controls, panel.parent != nil else { return }
        guard !immediately else {
            detach(panel)
            return
        }
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 0
            }
            guard !pointerOverPin, !pointerOverControls else { return }
            detach(panel)
        }
    }

    private func detach(_ panel: PinControlsPanel) {
        removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Controls the bar sheds, from the end of this list, when the pin is too narrow to carry them all.
    /// They stay in the right-click menu.
    private enum BarExtra: CaseIterable {
        case save, drag, annotate, lock, copyText
    }

    private func fittingBarExtras() -> Int {
        let button = Design.ControlHeight.small + Design.Bar.itemSpacing
        let divider = PinControlsPanel.dividerSpacing * 2 + 1 - Design.Bar.itemSpacing
        let fixed = PinControlsPanel.inset * 2 + Design.ControlHeight.small * 2 + Design.Bar.itemSpacing
        let widths = BarExtra.allCases.map { $0 == .copyText ? button + divider : button }
        return PinBar.fittingCount(fixedWidth: fixed, optionalWidths: widths, pinWidth: frame.width)
    }

    static let dragSymbol = "arrow.up.forward.app"

    private func makeControls() -> PinControlsPanel {
        barExtras = fittingBarExtras()
        let kept = Set(BarExtra.allCases.prefix(barExtras))
        var items: [PinControlsPanel.Control] = [.button(Design.Symbol.close, "Close (Esc)") { [weak self] in self?.dismiss() }]
        if kept.contains(.copyText) { items.append(.divider) }
        items.append(.button(Design.Symbol.copy, "Copy (\u{2318}C)") { [weak self] in self?.copyImage() })
        if kept.contains(.save) {
            items.append(.button(Design.Symbol.save, "Save (\u{2318}S)") { [weak self] in self?.saveImage() })
        }
        if kept.contains(.drag) {
            items.append(.dragSource(PinWindow.dragSymbol, "Drag to Another App (or \u{2318}-drag the pin)") { [weak self] event, view in
                self?.beginFileDrag(with: event, from: view)
            })
        }
        if kept.contains(.annotate) {
            items.append(.button(Design.Symbol.annotate, "Annotate") { [weak self] in self?.annotate() })
        }
        if kept.contains(.copyText) {
            items.append(.button(Design.Symbol.ocr, "Copy Text") { [weak self] in self?.copyText() })
        }
        if kept.contains(.lock) {
            items.append(.button("lock", "Lock in Place") { [weak self] in self?.lock() })
        }
        let panel = PinControlsPanel(controls: items)
        panel.onHover = { [weak self] inside in self?.pointerOverControlsChanged(inside) }
        controls = panel
        return panel
    }

    /// After a resize, swaps the bar for one that fits the pin's new width.
    private func rebuildControlsIfNeeded() {
        guard let panel = controls, fittingBarExtras() != barExtras else { return }
        let attached = panel.parent != nil
        if attached { detach(panel) }
        controls = nil
        guard attached else { return }
        let replacement = makeControls()
        positionControls()
        addChildWindow(replacement, ordered: .above)
    }

    /// Centred above the pin, or below it when the pin touches the top of the screen.
    private func positionControls() {
        guard let panel = controls else { return }
        let size = panel.frame.size
        let gap: CGFloat = 8
        let visible = screen?.visibleFrame ?? Displays.screenUnderMouse().visibleFrame
        var origin = NSPoint(x: (frame.midX - size.width / 2).rounded(), y: frame.maxY + gap)
        if origin.y + size.height > visible.maxY {
            origin.y = frame.minY - gap - size.height
        }
        if origin.y < visible.minY {
            origin.y = frame.maxY - gap - size.height
        }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        panel.setFrameOrigin(origin)
    }
}

private final class PinContentView: NSView, NSDraggingSource {
    weak var owner: PinWindow?
    private(set) var image: CGImage
    /// Set by a Command-click, which drags the image out as a file instead of moving the pin.
    private var fileDragStart: NSPoint?
    private let label = NSTextField(labelWithString: "")
    /// The scale and opacity readout: the floating material over a solid backing, so it reads the same over
    /// any image instead of taking on its colour.
    private let labelHost = NSView()
    private let labelBacking = NSView()
    private let labelBackground = NSVisualEffectView()
    /// While locked: a dashed accent edge and a lock badge, so a pin that ignores the mouse looks it.
    private let lockOutline = CAShapeLayer()
    private let lockBadge = NSView()
    private static let lockDash: [NSNumber] = [4, 3]
    private var hideTask: Task<Void, Never>?
    #if DEBUG
    var debugHoldsLabel = false
    #endif

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsScale = scale
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .trilinear
        layer?.minificationFilter = .trilinear
        layer?.cornerRadius = Design.Radius.sm
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        lockOutline.fillColor = nil
        lockOutline.lineWidth = 1.5
        lockOutline.lineDashPattern = Self.lockDash
        lockOutline.opacity = 0
        layer?.addSublayer(lockOutline)
        buildLockBadge()

        updateEdge()

        let pillRadius = Design.Radius.capsule(height: Design.ControlHeight.small)
        labelHost.wantsLayer = true
        labelHost.alphaValue = 0
        labelBacking.wantsLayer = true
        labelBacking.layer?.cornerRadius = pillRadius
        labelBacking.layer?.cornerCurve = .continuous
        Design.Floating.style(labelBackground, cornerRadius: pillRadius)
        labelBackground.blendingMode = .withinWindow
        let emphasis = Design.Typography.emphasis
        label.font = Design.TextStyle(size: emphasis.size, weight: emphasis.weight, monospacedDigits: true).nsFont
        label.textColor = .labelColor
        label.alignment = .center
        labelBackground.addSubview(label)
        labelHost.addSubview(labelBacking)
        labelHost.addSubview(labelBackground)
        addSubview(labelHost)
    }

    private func buildLockBadge() {
        let size = Design.ControlHeight.mini
        lockBadge.wantsLayer = true
        lockBadge.alphaValue = 0
        lockBadge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.55).cgColor
        lockBadge.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        lockBadge.layer?.borderWidth = 0.5
        lockBadge.layer?.cornerRadius = Design.Radius.capsule(height: size)
        lockBadge.frame.size = NSSize(width: size, height: size)
        let glyph = NSImageView()
        glyph.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked")?
            .withSymbolConfiguration(Design.IconButton.Size.mini.symbolConfiguration)
        glyph.contentTintColor = NSColor(white: 1, alpha: 0.95)
        glyph.frame = lockBadge.bounds
        lockBadge.addSubview(glyph)
        addSubview(lockBadge)
    }

    func showLocked(_ locked: Bool) {
        let duration = Motion.hover
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        lockOutline.opacity = locked ? 1 : 0
        CATransaction.commit()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            lockBadge.animator().alphaValue = locked ? 1 : 0
        }
        setAccessibilityValue(locked ? "Locked" : nil)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { owner?.pointerOverPinChanged(true) }
    override func mouseExited(with event: NSEvent) { owner?.pointerOverPinChanged(false) }

    override func layout() {
        super.layout()
        positionLabel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inset = lockOutline.lineWidth / 2
        let radius = Design.Radius.sm - inset
        lockOutline.frame = bounds
        lockOutline.path = CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
        let margin = Design.Space.xs
        lockBadge.setFrameOrigin(NSPoint(x: bounds.maxX - margin - lockBadge.frame.width, y: bounds.maxY - margin - lockBadge.frame.height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateEdge()
        Design.Floating.updateHairline(labelBackground)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateEdge()
    }

    func setImage(_ image: CGImage, scale: CGFloat) {
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        layer?.contentsScale = scale
        CATransaction.commit()
    }

    func flash() {
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.55
        pulse.toValue = 1
        pulse.duration = 0.35
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(pulse, forKey: "flash")
    }

    func refreshEdge() {
        updateEdge()
    }

    private func updateEdge() {
        let showsBorder = SettingsStore.shared.pinShowsBorder
        layer?.borderWidth = showsBorder ? Design.CaptureEdge.width(backingScale: window?.backingScaleFactor ?? 2) : 0
        layer?.borderColor = Design.CaptureEdge.color(for: effectiveAppearance).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            lockOutline.strokeColor = NSColor.controlAccentColor.cgColor
            labelBacking.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    func flashLabel(_ text: String) {
        label.stringValue = text
        positionLabel()
        hideTask?.cancel()
        if labelHost.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                labelHost.animator().alphaValue = 1
            }
        }
        #if DEBUG
        if debugHoldsLabel { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                labelHost.animator().alphaValue = 0
            }
        }
    }

    private func positionLabel() {
        label.sizeToFit()
        let height = Design.ControlHeight.small
        let size = NSSize(width: max(ceil(label.frame.width) + Design.Space.md * 2, 56), height: height)
        labelHost.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        labelBacking.frame = labelHost.bounds
        labelBackground.frame = labelHost.bounds
        label.frame = NSRect(x: 0, y: ((size.height - label.frame.height) / 2).rounded(), width: size.width, height: label.frame.height)
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        fileDragStart = nil
        if event.clickCount == 2 {
            owner.dismiss()
        } else if event.modifierFlags.contains(.command) {
            fileDragStart = convert(event.locationInWindow, from: nil)
        } else {
            owner.beginDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = fileDragStart, let owner else { return super.mouseDragged(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
        fileDragStart = nil
        owner.beginFileDrag(with: event, from: self)
    }

    override func mouseUp(with event: NSEvent) {
        fileDragStart = nil
        super.mouseUp(with: event)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            owner?.dismiss()
        } else {
            super.otherMouseDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let owner else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 6
        guard delta != 0 else { return }
        if event.modifierFlags.contains(.option) {
            owner.adjustOpacity(by: delta * 0.004)
        } else {
            owner.setScale(PinScale.adjusted(owner.scale, by: delta * 0.004))
        }
    }

    override func magnify(with event: NSEvent) {
        guard let owner else { return }
        owner.setScale(PinScale.adjusted(owner.scale, by: event.magnification))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let owner else { return nil }
        let menu = NSMenu()
        menu.addItem(item("Copy", #selector(copyImage), key: "c"))
        menu.addItem(item("Save", #selector(saveImage), key: "s"))
        menu.addItem(item("Annotate", #selector(annotate)))
        menu.addItem(item("Copy Text", #selector(copyText)))
        if let url = try? OutputService.shared.fileForDragging(owner.capture) {
            menu.addItem(Sharing.menuItem(for: [url]))
        }
        menu.addItem(.separator())
        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for percent in [25, 50, 75, 100] {
            let item = NSMenuItem(title: "\(percent)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = percent
            item.state = Int((owner.opacity * 100).rounded()) == percent ? .on : .off
            submenu.addItem(item)
        }
        opacity.submenu = submenu
        menu.addItem(opacity)
        menu.addItem(item("Actual Size", #selector(actualSize), key: "0"))
        menu.addItem(item("Lock in Place", #selector(lock)))
        let border = item("Show Border", #selector(toggleBorder))
        border.state = SettingsStore.shared.pinShowsBorder ? .on : .off
        menu.addItem(border)
        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(close), key: "w"))
        if PinController.shared.count > 1 {
            menu.addItem(item("Close All Pins", #selector(closeAll)))
        }
        menu.addItem(item(PinController.shared.count > 1 ? "Hide All Pins" : "Hide Pin", #selector(hideAll)))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func setOpacity(_ sender: NSMenuItem) { owner?.setOpacity(Double(sender.tag) / 100) }
    @objc private func actualSize() { owner?.resetScale() }
    @objc private func copyImage() { owner?.copyImage() }
    @objc private func saveImage() { owner?.saveImage() }
    @objc private func annotate() { owner?.annotate() }
    @objc private func copyText() { owner?.copyText() }
    @objc private func lock() { owner?.lock() }
    @objc private func toggleBorder() {
        SettingsStore.shared.pinShowsBorder.toggle()
        PinController.shared.refreshBorders()
    }
    @objc private func close() { owner?.dismiss() }
    @objc private func closeAll() { PinController.shared.closeAll() }
    @objc private func hideAll() { PinController.shared.toggleHidden() }
}
