import AppKit
import AVFoundation
import OSLog
import Recording

/// The camera in a circle or rounded rectangle inside the recorded area. It's a real window over the area, so the
/// recording holds it exactly as it looks on screen. Drag it anywhere; it settles inside the edges and remembers
/// where it was. Hovering shows a small bar for shape and size under it, which is never recorded; a right-click
/// offers the same choices plus mirroring. The camera can also fill the whole area, from the bar, the menu, a
/// double-click or a shortcut, and go back to its bubble the same way.
final class CameraBubbleWindow: NSPanel {
    var onChange: (() -> Void)?
    var onTurnOff: (() -> Void)?

    private let settings = SettingsStore.shared
    private let bubble = BubbleView()
    private var area: NSRect
    private var feed: CameraFeed?
    private var bar: CameraBubbleBar?
    private var hoverTimer: Timer?
    private var outsideTicks = 0
    private(set) var isFullFrame = false
    /// The camera shown; nil shows the debug test pattern.
    let deviceID: String?

    init(globalArea: CGRect, deviceID: String?) {
        self.deviceID = deviceID
        area = Displays.appKitRect(fromGlobal: globalArea)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        setAccessibilityLabel("Camera")
        contentView = bubble
        bubble.onHover = { [weak self] in self?.showBar() }
        bubble.onDragBegan = { [weak self] in self?.hideBar() }
        bubble.onDragEnded = { [weak self] in self?.settle() }
        bubble.menuProvider = { [weak self] in self?.choicesMenu() }
        bubble.onDoubleClick = { [weak self] in
            guard let self else { return }
            setFullFrame(!isFullFrame, animated: true)
        }
        bubble.hoverRegion = { [weak self] in self?.hoverRegion() }
        alphaValue = 0
        applySettings(animated: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Opens the camera and fades the bubble in once frames arrive.
    func show() async {
        orderFrontRegardless()
        guard let deviceID else {
            #if DEBUG
            bubble.showTestPattern()
            #endif
            fadeIn()
            return
        }
        let feed = CameraFeed()
        self.feed = feed
        bubble.showPlaceholder()
        fadeIn()
        do {
            try await feed.start(deviceID: deviceID)
            guard self.feed === feed else { return feed.stop() }
            bubble.showPreview(of: feed.session)
        } catch {
            guard self.feed === feed else { return }
            Logger.pellicle.error("Camera failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't open the camera", symbol: "video.slash")
            onTurnOff?()
        }
    }

    /// Sends the camera to recorder, so the recording can leave the bubble out of its picture; false when there's
    /// nothing to send.
    func record(to recorder: CameraRecorder) async -> Bool {
        guard deviceID != nil else {
            #if DEBUG
            recorder.startTestPattern()
            return true
            #else
            return false
            #endif
        }
        guard let feed else { return false }
        return await feed.add(recorder)
    }

    /// Where the bubble shows, as a fraction of the area from its top-left corner.
    var placementInArea: CGRect {
        CGRect(x: (frame.minX - area.minX) / area.width, y: (area.maxY - frame.maxY) / area.height, width: frame.width / area.width, height: frame.height / area.height)
    }

    var areaSize: CGSize { area.size }

    func dismiss() {
        hideBar(animated: false)
        feed?.stop()
        feed = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.15
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { self.orderOut(nil) }
        }
    }

    /// True while macOS Presenter Overlay puts the person into the recording itself, so the bubble steps aside
    /// instead of showing them twice. The camera keeps running, since the overlay needs it.
    private(set) var isStandingAsideForPresenterOverlay = false

    func standAsideForPresenterOverlay(_ aside: Bool) {
        guard aside != isStandingAsideForPresenterOverlay else { return }
        isStandingAsideForPresenterOverlay = aside
        if aside { hideBar(animated: false) }
        ignoresMouseEvents = aside
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.2
            animator().alphaValue = aside ? 0 : 1
        }
    }

    func setArea(_ globalArea: CGRect) {
        area = Displays.appKitRect(fromGlobal: globalArea)
        applySettings(animated: false)
    }

    /// Fills the recorded area with the camera, or puts it back in its bubble.
    func setFullFrame(_ on: Bool, animated: Bool) {
        guard on != isFullFrame else { return }
        isFullFrame = on
        bubble.isFullFrame = on
        hideBar(animated: false)
        applySettings(animated: animated)
        onChange?()
    }

    /// Size, shape, mirroring and position from the settings, or the whole area while it fills it.
    func applySettings(animated: Bool) {
        let target: NSRect
        let radius: CGFloat
        if isFullFrame {
            target = area
            radius = 0
        } else {
            let aspect: CGFloat = settings.recordingCameraShape == .circle ? 1 : 4 / 3
            let preferred: CGFloat = switch settings.recordingCameraSize {
            case .small: 128
            case .medium: 184
            case .large: 256
            }
            let height = BubblePlacement.fittedHeight(preferred: preferred, aspect: aspect, area: area.size)
            let size = CGSize(width: (height * aspect).rounded(), height: height)
            target = BubblePlacement.frame(size: size, in: area, anchor: settings.recordingCameraAnchor)
            radius = settings.recordingCameraShape == .circle ? height / 2 : (height * 0.16).rounded()
        }
        hasShadow = !isFullFrame
        bubble.mirrored = settings.recordingCameraMirror
        let animate = animated && isVisible && !Motion.reduced
        bubble.setCornerRadius(radius, animated: animate)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(target, display: true)
            } completionHandler: {
                MainActor.assumeIsolated { self.invalidateShadow() }
            }
        } else {
            setFrame(target, display: true)
            invalidateShadow()
        }
        bar?.refresh(fullFrame: isFullFrame)
        if bar?.isVisible == true { bar?.sit(on: target, inside: isFullFrame) }
    }

    /// Filling the area, the bar answers only to the pointer near the bottom middle, so it stays out of the way.
    private func hoverRegion() -> NSRect? {
        guard isFullFrame else { return nil }
        let width = min(frame.width, 360)
        return NSRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: min(frame.height, 110))
    }

    private func fadeIn() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.2
            animator().alphaValue = 1
        }
    }

    private func settle() {
        let settled = BubblePlacement.settle(frame, in: area)
        settings.recordingCameraAnchor = BubblePlacement.anchor(for: settled, in: area)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(settled, display: true)
        }
    }

    private func choicesMenu() -> NSMenu {
        let menu = NSMenu()
        func change(_ apply: @escaping (SettingsStore) -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                apply(settings)
                // Shape and size describe the bubble, so choosing one brings the bubble back.
                isFullFrame = false
                bubble.isFullFrame = false
                applySettings(animated: true)
                onChange?()
            }
        }
        menu.addItem(MenuChoice.item("Fill Recording Area", checked: isFullFrame) { [weak self] in
            guard let self else { return }
            setFullFrame(!isFullFrame, animated: true)
        })
        menu.addItem(.separator())
        for (shape, title) in [(CameraShape.circle, "Circle"), (.roundedRect, "Rounded Rectangle")] {
            menu.addItem(MenuChoice.item(title, checked: settings.recordingCameraShape == shape, run: change { $0.recordingCameraShape = shape }))
        }
        menu.addItem(.separator())
        for (size, title) in [(CameraSize.small, "Small"), (.medium, "Medium"), (.large, "Large")] {
            menu.addItem(MenuChoice.item(title, checked: settings.recordingCameraSize == size, run: change { $0.recordingCameraSize = size }))
        }
        menu.addItem(.separator())
        menu.addItem(MenuChoice.item("Mirror", checked: settings.recordingCameraMirror, run: change { $0.recordingCameraMirror.toggle() }))
        menu.addItem(.separator())
        menu.addItem(MenuChoice.item("Turn Off Camera") { [weak self] in self?.onTurnOff?() })
        return menu
    }

    // MARK: Hover bar

    func showBar() {
        guard !bubble.isDragging else { return }
        outsideTicks = 0
        if bar == nil {
            let bar = CameraBubbleBar()
            bar.onChange = { [weak self] in
                self?.applySettings(animated: true)
                self?.onChange?()
            }
            bar.onTurnOff = { [weak self] in self?.onTurnOff?() }
            bar.onFullFrame = { [weak self] in
                guard let self else { return }
                setFullFrame(!isFullFrame, animated: true)
            }
            self.bar = bar
        }
        guard let bar, !bar.isVisible || bar.alphaValue < 1 else { return }
        bar.refresh(fullFrame: isFullFrame)
        if bar.parent == nil { addChildWindow(bar, ordered: .above) }
        bar.present()
        bar.sit(on: frame, inside: isFullFrame)
        hoverTimer?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func checkHover() {
        let mouse = NSEvent.mouseLocation
        let region = hoverRegion() ?? frame
        let inside = region.insetBy(dx: -6, dy: -6).contains(mouse) || (bar?.frame.insetBy(dx: -6, dy: -6).contains(mouse) ?? false)
        outsideTicks = inside ? 0 : outsideTicks + 1
        if outsideTicks >= 3 { hideBar() }
    }

    private func hideBar(animated: Bool = true) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard let bar, bar.isVisible else { return }
        removeChildWindow(bar)
        if animated { bar.dismiss() } else { bar.orderOut(nil) }
    }

    #if DEBUG
    var debugBar: CameraBubbleBar? { bar }

    var debugEdgeOpacity: Float { bubble.debugEdgeOpacity }

    func debugShowBar() {
        showBar()
        hoverTimer?.invalidate()
        hoverTimer = nil
    }
    #endif
}

/// Draws the bubble: the camera picture clipped to the shape, a hairline edge and a placeholder until the
/// first frames arrive. Dragging it moves the window.
private final class BubbleView: NSView {
    var onHover: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var onDoubleClick: (() -> Void)?
    /// Where hovering shows the bar, in screen points; nil is the whole bubble.
    var hoverRegion: (() -> NSRect?)?
    private(set) var isDragging = false

    /// Filling the area: no edge, and dragging doesn't move it.
    var isFullFrame = false {
        didSet {
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.reduced ? 0 : 0.22)
            edge.opacity = isFullFrame ? 0 : 1
            CATransaction.commit()
            if isFullFrame { NSCursor.arrow.set() }
        }
    }

    #if DEBUG
    var debugEdgeOpacity: Float { edge.opacity }
    #endif

    var mirrored = true {
        didSet { applyMirror() }
    }

    private let clip = CALayer()
    private let placeholder = CALayer()
    private let edge = CALayer()
    private var picture: CALayer?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        clip.masksToBounds = true
        clip.cornerCurve = .continuous
        placeholder.contentsGravity = .center
        edge.cornerCurve = .continuous
        edge.borderWidth = 1
        clip.addSublayer(placeholder)
        layer?.addSublayer(clip)
        layer?.addSublayer(edge)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Camera")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [clip, edge] { sublayer.frame = bounds }
        placeholder.frame = clip.bounds
        picture?.frame = clip.bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            clip.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
            edge.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        }
        let symbol = NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .medium).applying(.init(paletteColors: [NSColor(white: 1, alpha: 0.35)])))
        placeholder.contents = symbol
        placeholder.contentsScale = window?.backingScaleFactor ?? 2
    }

    func setCornerRadius(_ radius: CGFloat, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        clip.cornerRadius = radius
        edge.cornerRadius = radius
        CATransaction.commit()
    }

    func showPlaceholder() {
        placeholder.opacity = 1
    }

    func showPreview(of session: AVCaptureSession) {
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        show(preview)
    }

    #if DEBUG
    func showTestPattern() {
        show(CameraTestPattern())
    }
    #endif

    private func show(_ layer: CALayer) {
        picture?.removeFromSuperlayer()
        layer.frame = clip.bounds
        layer.opacity = 0
        clip.addSublayer(layer)
        picture = layer
        applyMirror()
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.reduced ? 0 : 0.25)
        layer.opacity = 1
        placeholder.opacity = 0
        CATransaction.commit()
    }

    private func applyMirror() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture?.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        #if DEBUG
        (picture as? CameraTestPattern)?.keepLabelReadable(mirrored: mirrored)
        #endif
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if !isFullFrame { NSCursor.openHand.set() }
        hoverIfInRegion()
    }

    override func mouseMoved(with event: NSEvent) {
        if !isDragging && !isFullFrame { NSCursor.openHand.set() }
        hoverIfInRegion()
    }

    private func hoverIfInRegion() {
        if let region = hoverRegion?(), !region.contains(NSEvent.mouseLocation) { return }
        onHover?()
    }

    override func mouseExited(with event: NSEvent) {
        if !isDragging { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            dragStart = nil
            onDoubleClick?()
            return
        }
        guard let window, !isFullFrame else { return }
        dragStart = (NSEvent.mouseLocation, window.frame.origin)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let window, !isFullFrame else { return }
        if !isDragging {
            isDragging = true
            onDragBegan?()
        }
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: dragStart.origin.x + mouse.x - dragStart.mouse.x, y: dragStart.origin.y + mouse.y - dragStart.mouse.y))
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if !isFullFrame { NSCursor.openHand.set() }
        guard isDragging else { return }
        isDragging = false
        onDragEnded?()
        onHover?()
    }
}

/// Shape, size, filling the area and turning the camera off, in a compact bar centred just under the bubble while
/// the pointer is over it, narrow enough to sit within a medium bubble's width. Filling the area, the bar keeps only
/// the way back and the off switch, inside the bottom edge. Mirroring lives in the right-click menu.
final class CameraBubbleBar: RecordingBarPanel {
    var onChange: (() -> Void)?
    var onTurnOff: (() -> Void)?
    var onFullFrame: (() -> Void)?

    private static let inset = (Design.Bar.compactHeight - Design.ControlHeight.small) / 2
    private static let gap = Design.Space.sm

    private let settings = SettingsStore.shared
    private let shape = BarButton(symbol: "rectangle", help: "Rounded rectangle", size: .small)
    private let size = BarSegmentedControl(titles: ["S", "M", "L"], help: "Camera size", padding: 14)
    private let fullFrame = BarButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Fill the recording area", size: .small)
    private let off = BarButton(symbol: "video.slash", help: "Turn off camera", size: .small)
    private let shapeDivider = CameraBubbleBar.separator()

    init() {
        super.init(height: Design.Bar.compactHeight, cornerRadius: Design.IconButton.cornerRadius + Self.inset, inset: Self.inset)
        for (button, action) in [(shape, #selector(shapePressed)), (fullFrame, #selector(fullFramePressed)), (off, #selector(offPressed))] {
            button.target = self
            button.action = action
        }
        size.target = self
        size.action = #selector(sizeChanged)
        for view in [shape, size, shapeDivider, fullFrame, off] as [NSView] {
            stack.addArrangedSubview(view)
        }
        isMovableByWindowBackground = false
        refresh()
    }

    /// Centred under the bubble, or over it when the bubble sits at the bottom of the screen; `inside` puts it
    /// within the bubble's bottom edge, for a camera that fills the area.
    func sit(on bubble: NSRect, inside: Bool = false) {
        relayout()
        let screen = NSScreen.screens.first { $0.frame.intersects(bubble) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var origin = NSPoint(x: (bubble.midX - frame.width / 2).rounded(), y: bubble.minY - Self.gap - frame.height)
        if inside {
            origin.y = max(bubble.minY, visible.minY) + Design.Space.md
        } else if origin.y < visible.minY + Design.Space.sm {
            origin.y = bubble.maxY + Self.gap
        }
        origin.x = min(max(origin.x, visible.minX + Design.Space.sm), visible.maxX - frame.width - Design.Space.sm)
        setFrameOrigin(origin)
    }

    /// The shape button shows the shape it switches to; the full-frame button shows which way it goes.
    func refresh(fullFrame isFullFrame: Bool = false) {
        for view in [shape, size, shapeDivider] as [NSView] { view.isHidden = isFullFrame }
        fullFrame.symbol = isFullFrame ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        fullFrame.toolTip = isFullFrame ? "Back to a bubble" : "Fill the recording area"
        fullFrame.setAccessibilityLabel(fullFrame.toolTip)
        let circle = settings.recordingCameraShape == .circle
        shape.symbol = circle ? "rectangle" : "circle"
        shape.toolTip = circle ? "Switch to a rounded rectangle" : "Switch to a circle"
        shape.setAccessibilityLabel(shape.toolTip)
        size.selectedIndex = CameraSize.allCases.firstIndex(of: settings.recordingCameraSize) ?? 1
    }

    @objc private func shapePressed() {
        update { $0.recordingCameraShape = $0.recordingCameraShape == .circle ? .roundedRect : .circle }
    }

    @objc private func sizeChanged() { update { $0.recordingCameraSize = CameraSize.allCases[self.size.selectedIndex] } }
    @objc private func offPressed() { onTurnOff?() }
    @objc private func fullFramePressed() { onFullFrame?() }

    private func update(_ change: (SettingsStore) -> Void) {
        change(settings)
        refresh()
        onChange?()
    }
}

#if DEBUG
/// Stands in for a camera in tests and screenshots: a warm gradient with a dot sweeping across its top,
/// so moving frames are easy to see and its colour is easy to find in a recording.
nonisolated private final class CameraTestPattern: CAGradientLayer {
    private let dot = CALayer()
    private let label = CATextLayer()

    override init() {
        super.init()
        colors = [NSColor(srgbRed: 0.84, green: 0.14, blue: 0.43, alpha: 1).cgColor, NSColor(srgbRed: 0.95, green: 0.42, blue: 0.23, alpha: 1).cgColor]
        startPoint = CGPoint(x: 0, y: 0)
        endPoint = CGPoint(x: 1, y: 1)
        dot.backgroundColor = NSColor.white.cgColor
        addSublayer(dot)
        label.string = "TEST CAMERA"
        label.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        label.fontSize = 11
        label.alignmentMode = .center
        label.foregroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
        label.contentsScale = 2
        addSublayer(label)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// A real camera's mirror flips the scene; the fixture's caption stays readable in screenshots either way.
    func keepLabelReadable(mirrored: Bool) {
        label.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        let side = (bounds.height * 0.14).rounded()
        dot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        dot.cornerRadius = side / 2
        dot.position = CGPoint(x: bounds.midX, y: bounds.maxY - bounds.height * 0.22)
        label.frame = CGRect(x: 0, y: bounds.height * 0.16, width: bounds.width, height: 16)
        guard dot.animation(forKey: "sweep") == nil else { return }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = bounds.width * 0.3
        sweep.toValue = bounds.width * 0.7
        sweep.duration = 1.2
        sweep.autoreverses = true
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(sweep, forKey: "sweep")
    }
}
#endif
