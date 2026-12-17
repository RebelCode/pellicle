import AppKit
import Observation
import Utilities

@Observable
final class PinController {
    static let shared = PinController()

    private(set) var lockedCount = 0
    @ObservationIgnored private var windows: [PinWindow] = []

    func pin(capture: Capture, sendToBack: Bool = false) {
        guard let image = capture.image else {
            HUD.show("Only screenshots can be pinned", symbol: "pin.slash")
            return
        }
        unlockAll()
        let window = PinWindow(capture: capture, image: image)
        window.onClose = { [weak self] window in self?.remove(window) }
        window.onLockChange = { [weak self] in self?.refreshLockedCount() }
        window.place(offset: CGFloat(windows.count % 6) * 24)
        windows.append(window)
        if sendToBack {
            window.orderBack(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    #if DEBUG
    func applyDebug(scale: Double?, opacity: Double?, locked: Bool) {
        guard let window = windows.last else { return }
        if let scale { window.setScale(scale) }
        if let opacity { window.alphaValue = opacity }
        if locked { window.setLocked(true) }
    }
    #endif

    func unlockAll() {
        for window in windows where window.isLocked {
            window.setLocked(false)
        }
        refreshLockedCount()
    }

    private func remove(_ window: PinWindow) {
        windows.removeAll { $0 === window }
        refreshLockedCount()
    }

    private func refreshLockedCount() {
        lockedCount = windows.filter(\.isLocked).count
    }
}

private final class PinWindow: NSPanel {
    let capture: Capture
    var onClose: ((PinWindow) -> Void)?
    var onLockChange: (() -> Void)?
    private(set) var isLocked = false
    private(set) var scale = 1.0
    private let baseSize: NSSize
    private let content: PinContentView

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
        if event.keyCode == 53 {
            dismiss()
        } else {
            super.keyDown(with: event)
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

    func setScale(_ newScale: Double) {
        let clamped = PinScale.clamped(newScale)
        let center = NSPoint(x: frame.midX, y: frame.midY)
        scale = clamped
        let size = NSSize(width: baseSize.width * clamped, height: baseSize.height * clamped)
        setFrame(NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height), display: true)
        invalidateShadow()
        content.flashLabel(PinScale.label(for: clamped))
    }

    func resetScale() {
        setScale(1)
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        ignoresMouseEvents = locked
        onLockChange?()
    }

    func dismiss() {
        orderOut(nil)
        onClose?(self)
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
}

private final class PinContentView: NSView {
    weak var owner: PinWindow?
    private let label = NSTextField(labelWithString: "")
    private let labelBackground = NSView()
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

        labelBackground.wantsLayer = true
        labelBackground.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        labelBackground.layer?.cornerRadius = 8
        labelBackground.alphaValue = 0
        label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        label.textColor = .white
        labelBackground.addSubview(label)
        addSubview(labelBackground)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        positionLabel()
    }

    func flashLabel(_ text: String) {
        label.stringValue = text
        positionLabel()
        labelBackground.alphaValue = 1
        hideTask?.cancel()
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
        let size = NSSize(width: label.frame.width + 20, height: label.frame.height + 10)
        labelBackground.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        label.frame.origin = NSPoint(x: 10, y: 5)
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        if event.clickCount == 2 {
            owner.dismiss()
        } else {
            owner.performDrag(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let owner else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 6
        guard delta != 0 else { return }
        owner.setScale(PinScale.adjusted(owner.scale, by: delta * 0.004))
    }

    override func magnify(with event: NSEvent) {
        guard let owner else { return }
        owner.setScale(PinScale.adjusted(owner.scale, by: event.magnification))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let owner else { return nil }
        let menu = NSMenu()
        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for percent in [25, 50, 75, 100] {
            let item = NSMenuItem(title: "\(percent)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = percent
            item.state = Int((owner.alphaValue * 100).rounded()) == percent ? .on : .off
            submenu.addItem(item)
        }
        opacity.submenu = submenu
        menu.addItem(opacity)
        menu.addItem(item("Actual Size", #selector(actualSize)))
        menu.addItem(.separator())
        menu.addItem(item("Copy", #selector(copyImage)))
        menu.addItem(item("Save", #selector(saveImage)))
        menu.addItem(item("Annotate", #selector(annotate)))
        menu.addItem(.separator())
        menu.addItem(item("Lock in Place", #selector(lock)))
        menu.addItem(item("Close", #selector(close)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func setOpacity(_ sender: NSMenuItem) { owner?.alphaValue = CGFloat(sender.tag) / 100 }
    @objc private func actualSize() { owner?.resetScale() }
    @objc private func copyImage() { owner?.copyImage() }
    @objc private func saveImage() { owner?.saveImage() }
    @objc private func annotate() { owner?.annotate() }
    @objc private func lock() {
        owner?.setLocked(true)
        HUD.show("Locked. Unlock from the menu bar", symbol: "lock")
    }
    @objc private func close() { owner?.dismiss() }
}
