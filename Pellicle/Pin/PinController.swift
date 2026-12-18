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
    func applyDebug(scale: Double?, opacity: Double?, locked: Bool, hover: Bool, label: Bool) {
        guard let window = windows.last else { return }
        if let scale { window.setScale(scale, showsLabel: label) }
        if let opacity { window.setOpacity(opacity, showsLabel: label && scale == nil) }
        if locked { window.setLocked(true) }
        if hover { window.debugShowControls() }
    }
    #endif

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
    let capture: Capture
    var onClose: ((PinWindow) -> Void)?
    var onLockChange: (() -> Void)?
    private(set) var isLocked = false
    private(set) var scale = 1.0
    private(set) var opacity = 1.0
    private let baseSize: NSSize
    private let content: PinContentView
    private var controls: PinControlsPanel?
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
                positionControls()
            }
        } else {
            setFrame(target, display: true)
            invalidateShadow()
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

    private func makeControls() -> PinControlsPanel {
        let panel = PinControlsPanel(controls: [
            .button("xmark", "Close (Esc)") { [weak self] in self?.dismiss() },
            .divider,
            .button("doc.on.doc", "Copy (\u{2318}C)") { [weak self] in self?.copyImage() },
            .button("square.and.arrow.down", "Save (\u{2318}S)") { [weak self] in self?.saveImage() },
            .button("pencil.tip.crop.circle", "Annotate") { [weak self] in self?.annotate() },
            .button("text.viewfinder", "Copy Text") { [weak self] in self?.copyText() },
            .button("lock", "Lock in Place") { [weak self] in self?.lock() },
        ])
        panel.onHover = { [weak self] inside in self?.pointerOverControlsChanged(inside) }
        controls = panel
        return panel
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

private final class PinContentView: NSView {
    weak var owner: PinWindow?
    private let label = NSTextField(labelWithString: "")
    private let labelBackground = NSVisualEffectView()
    private var hideTask: Task<Void, Never>?

    init(image: CGImage, scale: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsScale = scale
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .trilinear
        layer?.minificationFilter = .trilinear
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 0.5, alpha: 0.28).cgColor

        labelBackground.material = .hudWindow
        labelBackground.blendingMode = .withinWindow
        labelBackground.state = .active
        labelBackground.wantsLayer = true
        labelBackground.layer?.cornerCurve = .continuous
        labelBackground.layer?.masksToBounds = true
        labelBackground.alphaValue = 0
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        labelBackground.addSubview(label)
        addSubview(labelBackground)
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
    }

    func flashLabel(_ text: String) {
        label.stringValue = text
        positionLabel()
        hideTask?.cancel()
        if labelBackground.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                labelBackground.animator().alphaValue = 1
            }
        }
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                labelBackground.animator().alphaValue = 0
            }
        }
    }

    private func positionLabel() {
        label.sizeToFit()
        let size = NSSize(width: max(label.frame.width + 24, 56), height: label.frame.height + 12)
        labelBackground.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        labelBackground.layer?.cornerRadius = size.height / 2
        label.frame = NSRect(x: 0, y: ((size.height - label.frame.height) / 2).rounded(), width: size.width, height: label.frame.height)
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        if event.clickCount == 2 {
            owner.dismiss()
        } else {
            owner.beginDrag(with: event)
        }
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
    @objc private func close() { owner?.dismiss() }
    @objc private func closeAll() { PinController.shared.closeAll() }
    @objc private func hideAll() { PinController.shared.toggleHidden() }
}
