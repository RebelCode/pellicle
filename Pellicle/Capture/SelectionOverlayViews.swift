import AppKit
import Imaging
import Utilities

final class OverlayPanel: NSPanel {
    let overlayView: OverlayView

    init(screen: NSScreen, overlay: AreaSelectionOverlay) {
        overlayView = OverlayView(screen: screen, overlay: overlay)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
        contentView = overlayView
        initialFirstResponder = overlayView
    }

    override var canBecomeKey: Bool { true }
}

final class OverlayView: NSView {
    private let screen: NSScreen
    private unowned let overlay: AreaSelectionOverlay
    private let canvas: SelectionCanvas
    private let windowLabel = WindowLabel()
    private let hint: HintView
    private let bar: SelectionBar
    private let loupe = LoupeView()
    private let modeBar: ModeBar?
    private var shownWindow: CGWindowID?
    private var shownPurpose: SelectionPurpose?

    init(screen: NSScreen, overlay: AreaSelectionOverlay) {
        self.screen = screen
        self.overlay = overlay
        let bounds = NSRect(origin: .zero, size: screen.frame.size)
        canvas = SelectionCanvas(frame: bounds, scale: screen.backingScaleFactor)
        hint = HintView()
        bar = SelectionBar(overlay: overlay)
        modeBar = overlay.isAllInOne && overlay.homeScreen == screen ? ModeBar(overlay: overlay) : nil
        super.init(frame: bounds)
        wantsLayer = true
        [canvas, windowLabel, hint, bar, loupe].forEach(addSubview)
        if let modeBar { addSubview(modeBar, positioned: .below, relativeTo: loupe) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }
    override func mouseMoved(with event: NSEvent) {
        overlay.mouseMoved(event)
        updateCursor()
    }
    override func mouseDown(with event: NSEvent) {
        if overlay.isEditingSize { bar.commitTypedSize() }
        window?.makeFirstResponder(self)
        overlay.mouseDown(event)
        updateCursor()
    }
    override func mouseDragged(with event: NSEvent) {
        overlay.mouseDragged(event)
        updateCursor()
    }
    override func mouseUp(with event: NSEvent) {
        overlay.mouseUp(event)
        updateCursor()
    }
    override func keyDown(with event: NSEvent) { overlay.keyDown(event) }
    override func keyUp(with event: NSEvent) { overlay.keyUp(event) }
    override func flagsChanged(with event: NSEvent) {
        overlay.flagsChanged(event)
        updateCursor()
    }

    private func updateCursor() {
        guard overlay.managesCursor else { return }
        let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        if !bar.isHidden && bar.frame.contains(point) || modeBar?.frame.contains(point) == true {
            NSCursor.arrow.set()
        } else {
            overlay.cursor(at: NSEvent.mouseLocation).set()
        }
    }

    /// The dim fades in over the frozen frame, which matches the screen, so opening never flickers.
    func fadeIn() {
        canvas.fadeIn()
        modeBar?.present()
        for view in [hint, windowLabel] {
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                view.animator().alphaValue = 1
            }
        }
    }

    func refresh(animated: Bool) {
        let origin = screen.frame.origin
        func local(_ rect: NSRect) -> NSRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
        let phase = overlay.phase
        let mouseHere = NSMouseInRect(overlay.mouse, screen.frame, false)
        let point = NSPoint(x: overlay.mouse.x - origin.x, y: overlay.mouse.y - origin.y)
        let selection = overlay.selection.map(local)
        let window = overlay.hoveredWindow
        let windowChanged = window?.id != shownWindow
        let hoverMorph = windowChanged && shownWindow != nil && window != nil
        let purpose = overlay.purpose
        let wholeScreen = purpose == .fullscreen && mouseHere ? bounds : nil

        canvas.render(
            frozen: overlay.isFrozen ? overlay.snapshots[screen.displayID] : nil,
            selection: selection,
            window: selection == nil ? wholeScreen ?? window.map { local($0.frame) } : nil,
            windowRadius: wholeScreen != nil || window.map({ $0.frame == screen.frame }) == true ? 0 : Design.Radius.window,
            crosshair: mouseHere && overlay.purpose.allowsDrag && selection == nil && phase != .adjusting ? point : nil,
            handles: selection != nil && phase != .drawing,
            duration: animated ? 0.2 : hoverMorph ? 0.12 : 0
        )
        shownWindow = selection == nil ? window?.id : nil

        if selection == nil, let window, NSMouseInRect(overlay.mouse, screen.frame, false) {
            if windowChanged || windowLabel.isHidden {
                windowLabel.show(window, in: local(window.frame), bounds: bounds, animated: hoverMorph)
            }
        } else {
            windowLabel.isHidden = true
        }

        if purpose != shownPurpose {
            shownPurpose = purpose
            let size = "\(Int(screen.frame.width)) × \(Int(screen.frame.height))"
            let text = purpose == .fullscreen ? "Click to capture \(screen.localizedName), \(size)" : purpose.hint
            hint.configure(text: text, keys: purpose.keyHints)
            hint.needsLayout = true
        }
        hint.isHidden = !(mouseHere && phase == .idle && selection == nil)
        if !hint.isHidden {
            let size = hint.fittingSize
            let top = screen.visibleFrame.maxY - origin.y
            hint.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: (top - size.height - 28).rounded(), width: size.width, height: size.height)
        }

        layoutModeBar(phase: phase)
        layoutBar(selection: selection, phase: phase, animated: animated)
        let overControls = !bar.isHidden && bar.frame.contains(point) || modeBar?.frame.contains(point) == true
        layoutLoupe(at: point, visible: mouseHere && overlay.showsLoupe && !overControls)
    }

    /// Centred above the Dock; it steps aside while an area is being drawn, moved or resized.
    private func layoutModeBar(phase: SelectionPhase) {
        guard let modeBar else { return }
        modeBar.update()
        let size = modeBar.preferredSize
        let floor = screen.visibleFrame.minY - screen.frame.minY
        modeBar.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: (floor + 28).rounded(), width: size.width, height: size.height)
        modeBar.setTucked([.drawing, .moving, .resizing].contains(phase))
    }

    private func layoutBar(selection: NSRect?, phase: SelectionPhase, animated: Bool) {
        guard let selection, let global = overlay.selection, Displays.screen(mostlyContaining: global) == screen else {
            bar.isHidden = true
            return
        }
        let wasHidden = bar.isHidden
        bar.isHidden = false
        bar.update(expanded: phase != .drawing, editing: overlay.isEditingSize)
        let size = bar.preferredSize
        let gap = Design.Space.md, margin = Design.Space.sm
        var origin = NSPoint(x: selection.midX - size.width / 2, y: selection.minY - gap - size.height)
        origin.x = min(max(origin.x, margin), bounds.maxX - size.width - margin)
        let modeBarFrame = modeBar.flatMap { $0.isTucked ? nil : $0.frame.insetBy(dx: -margin, dy: -margin) }
        let hitsModeBar = modeBarFrame?.intersects(NSRect(origin: origin, size: size)) ?? false
        if origin.y < margin || hitsModeBar {
            origin.y = selection.maxY + gap
            if origin.y + size.height > bounds.maxY - margin { origin.y = selection.minY + gap }
        }
        let frame = NSRect(origin: NSPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
        let oldFrame = bar.frame, oldRadius = bar.shownRadius
        bar.frame = frame
        if !wasHidden, size.width > oldFrame.width, phase != .drawing {
            bar.reveal(from: oldFrame, fromRadius: oldRadius)
        }
        if overlay.isEditingSize, !bar.isEditingFieldFocused {
            bar.focusSizeField()
        }
    }

    private func layoutLoupe(at point: NSPoint, visible: Bool) {
        guard visible, let snapshot = overlay.snapshots[screen.displayID] else {
            loupe.isHidden = true
            return
        }
        loupe.isHidden = false
        let local = NSPoint(x: point.x, y: point.y)
        let scale = CGFloat(snapshot.width) / bounds.width
        let color = overlay.color(at: overlay.mouse)
        loupe.update(
            snapshot: snapshot,
            pixel: (x: Int((local.x * scale).rounded(.down)), y: Int(((bounds.height - local.y) * scale).rounded(.down))),
            color: color,
            coordinates: Displays.globalPoint(fromAppKit: overlay.mouse),
            copied: overlay.copiedColor
        )
        let size = loupe.preferredSize
        let offset: CGFloat = 22
        var origin = NSPoint(x: point.x + offset, y: point.y - offset - size.height)
        if origin.x + size.width > bounds.maxX - 6 { origin.x = point.x - offset - size.width }
        if origin.y < bounds.minY + 6 { origin.y = point.y + offset }
        loupe.frame = NSRect(origin: NSPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }
}

/// Everything drawn straight onto the screen: the frozen frame, the dim with its cut-out, the window
/// highlight, the selection edge, the crosshair and the handles. Layers keep each mouse move cheap.
private final class SelectionCanvas: NSView {
    private let scale: CGFloat
    private let frozenLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let highlightLayer = CAShapeLayer()
    private let edgeLayer = CAShapeLayer()
    private let crosshairLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private weak var frozen: CGImage?

    init(frame: NSRect, scale: CGFloat) {
        self.scale = scale
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        for sublayer in [frozenLayer, dimLayer, highlightLayer, crosshairLayer, edgeLayer, handlesLayer] {
            sublayer.contentsScale = scale
            sublayer.frame = bounds
            layer?.addSublayer(sublayer)
        }
        frozenLayer.contentsGravity = .resize
        dimLayer.fillColor = NSColor(white: 0, alpha: 0.38).cgColor
        dimLayer.fillRule = .evenOdd
        highlightLayer.lineWidth = 2
        edgeLayer.fillColor = nil
        edgeLayer.strokeColor = NSColor(white: 1, alpha: 0.95).cgColor
        edgeLayer.lineWidth = 1 / scale
        crosshairLayer.strokeColor = NSColor(white: 1, alpha: 0.42).cgColor
        crosshairLayer.lineWidth = 1 / scale
        handlesLayer.fillColor = NSColor.white.cgColor
        handlesLayer.lineWidth = Design.Handle.ringWidth
        Design.Handle.shadow.apply(to: handlesLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func fadeIn() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dimLayer.add(fade, forKey: "fadeIn")
    }

    func render(frozen image: CGImage?, selection: NSRect?, window: NSRect?, windowRadius: CGFloat, crosshair: NSPoint?, handles: Bool, duration: CFTimeInterval) {
        CATransaction.begin()
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        if image !== frozen {
            frozen = image
            frozenLayer.contents = image
        }

        var accent = NSColor.controlAccentColor
        effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? accent }

        let dim = CGMutablePath()
        dim.addRect(bounds)
        if let selection {
            dim.addPath(Self.rounded(selection, radius: 0))
        } else if let window {
            dim.addPath(Self.rounded(window, radius: windowRadius))
        }
        dimLayer.path = dim

        if let window {
            highlightLayer.path = Self.rounded(window.insetBy(dx: 1, dy: 1), radius: max(0, windowRadius - 1))
            highlightLayer.fillColor = accent.withAlphaComponent(0.07).cgColor
            highlightLayer.strokeColor = accent.cgColor
            highlightLayer.isHidden = false
        } else {
            highlightLayer.isHidden = true
        }

        if let selection {
            let hairline = 1 / scale
            edgeLayer.path = CGPath(rect: selection.insetBy(dx: -hairline / 2, dy: -hairline / 2), transform: nil)
            edgeLayer.isHidden = false
        } else {
            edgeLayer.isHidden = true
        }

        if let crosshair {
            let x = ((crosshair.x * scale).rounded(.down) + 0.5) / scale
            let y = ((crosshair.y * scale).rounded(.down) + 0.5) / scale
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: bounds.maxX, y: y))
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: bounds.maxY))
            crosshairLayer.path = path
            crosshairLayer.isHidden = false
        } else {
            crosshairLayer.isHidden = true
        }

        if let selection, handles {
            let path = CGMutablePath()
            let showEdges = min(selection.width, selection.height) > 48
            for handle in ResizeHandle.corners + (showEdges ? ResizeHandle.edges : []) {
                let center = handle.point(in: selection)
                path.addEllipse(in: Design.Handle.rect(at: center).insetBy(dx: Design.Handle.ringWidth / 2, dy: Design.Handle.ringWidth / 2))
            }
            handlesLayer.path = path
            handlesLayer.strokeColor = accent.cgColor
            handlesLayer.isHidden = false
        } else {
            handlesLayer.isHidden = true
        }
        CATransaction.commit()
    }

    /// Always curved corners, even square ones, so the cut-out morphs cleanly between a window and a selection.
    private static func rounded(_ rect: NSRect, radius: CGFloat) -> CGPath {
        let radius = min(max(radius, 0.01), rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

/// The floating surface for chrome inside the overlay window. It blurs within the window, so the glass
/// shows the dimmed frozen frame under it rather than the live, undimmed screen behind the overlay.
class HUDSurface: FloatingSurface {
    init() {
        super.init(cornerRadius: Design.Radius.md)
        content.blendingMode = .withinWindow
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Grows the surface out of the shape it had at `old` (in the superview), carrying the contents
    /// from where they were, so the readout glides into its place in the open bar and the rest is uncovered.
    func reveal(from old: NSRect, fromRadius: CGFloat, duration: CFTimeInterval = Motion.entrance) {
        layoutSubtreeIfNeeded()
        guard !Motion.reduced, let contentLayer = content.layer else { return }
        let offset = CGPoint(x: old.minX - frame.minX, y: old.minY - frame.minY)
        let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        func shape(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let start = CGRect(origin: .zero, size: old.size), end = CGRect(origin: .zero, size: bounds.size)
        let mask = CAShapeLayer()
        mask.frame = contentLayer.bounds
        mask.path = shape(end, cornerRadius)
        contentLayer.mask = mask
        func animate(_ layer: CALayer, _ key: String, from: Any, to: Any) {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.timingFunction = timing
            layer.add(animation, forKey: "reveal." + key)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak contentLayer, weak mask] in
            if contentLayer?.mask === mask { contentLayer?.mask = nil }
        }
        animate(mask, "path", from: shape(start, fromRadius), to: shape(end, cornerRadius))
        animate(contentLayer, "transform", from: CATransform3DMakeTranslation(offset.x, offset.y, 0), to: CATransform3DIdentity)
        for layer in shadowLayers {
            animate(layer, "shadowPath", from: shape(start.offsetBy(dx: offset.x, dy: offset.y), fromRadius), to: shape(end, cornerRadius))
        }
        CATransaction.commit()
    }
}

private func label(_ text: String, font: NSFont, color: NSColor = .labelColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.lineBreakMode = .byClipping
    return field
}

/// Hovering a window: its app and size, centred in the highlight.
private final class WindowLabel: HUDSurface {
    private let icon = NSImageView()
    private let name = label("", font: Design.Typography.emphasis.nsFont)
    private let size = label("", font: Design.Typography.caption.nsFont, color: .secondaryLabelColor)

    override init() {
        super.init()
        isHidden = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        [icon, name, size].forEach(content.addSubview)
    }

    func show(_ window: WindowPicker.Item, in rect: NSRect, bounds: NSRect, animated: Bool) {
        let app = NSRunningApplication(processIdentifier: window.pid)
        icon.image = app?.icon
        name.stringValue = window.owner
        size.stringValue = "\(Int(window.frame.width)) × \(Int(window.frame.height))"
        name.sizeToFit()
        size.sizeToFit()
        let hasIcon = icon.image != nil
        let height = Design.Bar.compactHeight
        let iconSide: CGFloat = 22
        var x = hasIcon ? Design.Space.sm : Design.Space.lg
        if hasIcon {
            icon.frame = NSRect(x: x, y: ((height - iconSide) / 2).rounded(), width: iconSide, height: iconSide)
            x += iconSide + Design.Space.xs
        }
        name.frame.origin = NSPoint(x: x, y: ((height - name.frame.height) / 2).rounded())
        x += name.frame.width + Design.Space.sm
        size.frame.origin = NSPoint(x: x, y: ((height - size.frame.height) / 2).rounded())
        x += size.frame.width + Design.Space.lg
        cornerRadius = Design.Radius.capsule(height: height)
        let frame = NSRect(x: (rect.midX - x / 2).rounded(), y: (rect.maxY - height - 16).rounded(), width: x, height: height)
        isHidden = rect.width < x + 24 || rect.height < height + 24
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.allowsImplicitAnimation = true
                animator().frame = frame
            }
        } else {
            self.frame = frame
        }
    }
}

/// What to do, at the top of the screen until the first drag.
private final class HintView: HUDSurface {
    private let stack = NSStackView()

    override init() {
        super.init()
        stack.spacing = Design.Space.md
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Design.Space.lg, bottom: 0, right: Design.Space.lg)
        isHidden = true
        cornerRadius = Design.Radius.capsule(height: Design.Bar.compactHeight)
        content.addSubview(stack)
    }

    func configure(text: String, keys: [(key: String, label: String)]) {
        var views: [NSView] = [label(text, font: Design.Typography.body.nsFont)]
        for (index, hint) in keys.enumerated() {
            let pair = NSStackView(views: [KeyCap(hint.key), label(hint.label, font: Design.Typography.label.nsFont, color: .secondaryLabelColor)])
            pair.spacing = Design.Space.xs
            if index == 0 { views.append(BarDivider()) }
            views.append(pair)
        }
        stack.setViews(views, in: .leading)
    }

    override var fittingSize: NSSize {
        NSSize(width: ceil(stack.fittingSize.width), height: Design.Bar.compactHeight)
    }

    override func layout() {
        super.layout()
        let height = ceil(stack.fittingSize.height)
        stack.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    }
}

private final class KeyCap: NSView {
    private let text: NSAttributedString

    init(_ key: String) {
        text = NSAttributedString(string: key, attributes: [
            .font: Design.Typography.caption.nsFont,
            .foregroundColor: NSColor.labelColor,
        ])
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(20, ceil(text.size().width) + 10), height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: rect, xRadius: Design.Radius.xs, yRadius: Design.Radius.xs)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        shape.fill()
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        shape.lineWidth = 1 / (window?.backingScaleFactor ?? 2)
        shape.stroke()
        let size = text.size()
        text.draw(at: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded() + 0.5))
    }
}

/// Size readout while dragging; once the drag ends it opens into the size field, ratio presets and the confirm button.
private final class SelectionBar: HUDSurface, NSTextFieldDelegate {
    private unowned let overlay: AreaSelectionOverlay
    private let readout = SelectionBarButton(style: .readout)
    private let widthField = SizeField()
    private let heightField = SizeField()
    private let times = label("×", font: Design.Typography.labelEmphasis.nsFont, color: .secondaryLabelColor)
    private let firstSeparator = BarDivider()
    private let secondSeparator = BarDivider()
    private let ratios: [(AspectRatio?, SelectionBarButton)]
    private let cancelButton = SelectionBarButton(style: .icon)
    private let confirmButton = SelectionBarButton(style: .primary)
    private var expanded = false
    private var editing = false
    private(set) var preferredSize = NSSize(width: 80, height: SelectionBar.height)
    private(set) var shownRadius: CGFloat = 0

    private static let height = Design.Bar.floatingHeight
    private static let inset = Design.Bar.inset

    init(overlay: AreaSelectionOverlay) {
        self.overlay = overlay
        ratios = ([nil] + AspectRatio.presets).map { ratio in
            let button = SelectionBarButton(style: .segment)
            button.title = ratio?.label ?? "Free"
            return (ratio, button)
        }
        super.init()
        isHidden = true
        cornerRadius = Design.Radius.lg
        readout.toolTip = "Type an exact size"
        readout.action = { [unowned overlay] in overlay.beginSizeEditing() }
        for (ratio, button) in ratios {
            button.action = { [unowned overlay] in overlay.setAspect(ratio) }
        }
        cancelButton.symbol = "xmark"
        cancelButton.toolTip = "Cancel (esc)"
        cancelButton.action = { [unowned overlay] in overlay.cancel() }
        confirmButton.trailingGlyph = "↩"
        confirmButton.action = { [unowned overlay] in overlay.confirm() }
        for field in [widthField, heightField] {
            field.delegate = self
        }
        widthField.nextKeyView = heightField
        heightField.nextKeyView = widthField
        [readout, widthField, times, heightField, firstSeparator, secondSeparator, cancelButton, confirmButton].forEach(content.addSubview)
        ratios.forEach { content.addSubview($0.1) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for view in content.subviews.reversed() where !view.isHidden && view.alphaValue > 0 {
            if let hit = view.hitTest(convert(local, to: content)) { return hit }
        }
        return self
    }

    var isEditingFieldFocused: Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.delegate === widthField || editor.delegate === heightField
    }

    func focusSizeField() {
        window?.makeFirstResponder(widthField)
        widthField.currentEditor()?.selectAll(nil)
    }

    func update(expanded: Bool, editing: Bool) {
        guard let selection = overlay.selection else { return }
        let width = Int(selection.width), height = Int(selection.height)
        readout.title = "\(width) × \(height)"
        readout.isEnabled = expanded
        if !editing || !self.editing {
            widthField.stringValue = "\(width)"
            heightField.stringValue = "\(height)"
        }
        for (ratio, button) in ratios {
            button.isSelected = ratio == overlay.aspect
        }
        confirmButton.title = overlay.confirmTitle
        shownRadius = cornerRadius
        // A lone readout is a pill; the open bar takes the bar radius.
        cornerRadius = expanded ? Design.Radius.lg : Design.Radius.capsule(height: Self.height)
        self.expanded = expanded
        self.editing = editing && expanded
        layoutItems()
    }

    private func layoutItems() {
        let height = Self.height, inset = Self.inset
        let item = Design.ControlHeight.regular, gap = Design.Bar.itemSpacing
        var x = inset
        func place(_ view: NSView, width: CGFloat, height itemHeight: CGFloat = item) {
            view.frame = NSRect(x: x, y: ((height - itemHeight) / 2).rounded(), width: width, height: itemHeight)
            x += width
        }
        func divider(_ separator: NSView) {
            x += Design.Bar.groupSpacing / 2
            place(separator, width: 1, height: Design.Bar.dividerHeight)
            x += Design.Bar.groupSpacing / 2
        }
        let sizeViews: [NSView] = [widthField, times, heightField]
        sizeViews.forEach { $0.isHidden = !editing }
        readout.isHidden = editing
        if editing {
            place(widthField, width: 56, height: Design.ControlHeight.mini)
            times.sizeToFit()
            x += gap
            place(times, width: times.frame.width, height: times.frame.height)
            x += gap
            place(heightField, width: 56, height: Design.ControlHeight.mini)
        } else {
            place(readout, width: readout.preferredWidth)
        }
        let collapsedWidth = x + inset

        let controls: [NSView] = [firstSeparator, secondSeparator, cancelButton, confirmButton] + ratios.map(\.1)
        controls.forEach { $0.alphaValue = expanded ? 1 : 0 }
        divider(firstSeparator)
        for (index, (_, button)) in ratios.enumerated() {
            if index > 0 { x += gap }
            place(button, width: button.preferredWidth)
        }
        divider(secondSeparator)
        place(cancelButton, width: item)
        x += gap
        place(confirmButton, width: confirmButton.preferredWidth)
        let expandedWidth = x + inset

        preferredSize = NSSize(width: expanded ? expandedWidth : collapsedWidth, height: height)
    }

    func commitTypedSize() {
        overlay.commitSize(width: Int(widthField.stringValue), height: Int(heightField.stringValue))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            commitTypedSize()
            window?.makeFirstResponder(superview)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            overlay.endSizeEditing()
            window?.makeFirstResponder(superview)
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            window?.makeFirstResponder(control === widthField ? heightField : widthField)
            (control === widthField ? heightField : widthField).currentEditor()?.selectAll(nil)
            return true
        default:
            return false
        }
    }
}

private final class SizeField: NSTextField {
    init() {
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        alignment = .center
        font = barReadoutFont
        textColor = .labelColor
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.sm
        layer?.cornerCurve = .continuous
    }

    override class var cellClass: AnyClass? {
        get { CenteredTextFieldCell.self }
        set {}
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(Design.IconButton.onAlpha).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        let digits = stringValue.filter(\.isNumber)
        if digits != stringValue { stringValue = String(digits.prefix(5)) }
    }
}

private final class CenteredTextFieldCell: NSTextFieldCell {
    override init(textCell string: String) {
        super.init(textCell: string)
        usesSingleLineMode = true
        isScrollable = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let base = super.drawingRect(forBounds: rect)
        let height = ceil(cellSize(forBounds: rect).height)
        return NSRect(x: base.minX, y: base.minY + ((base.height - height) / 2).rounded(), width: base.width, height: height)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

/// A flat bar control with hover and pressed states, drawn to sit on a translucent surface.
private final class SelectionBarButton: NSView {
    enum Style {
        case readout
        case segment
        case icon
        case primary
    }

    let style: Style
    var title = "" { didSet { needsDisplay = true } }
    var trailingGlyph: String?
    var symbol: String?
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isEnabled = true { didSet { if !isEnabled { hovered = false } } }
    var action: (() -> Void)?

    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title.isEmpty ? toolTip : title }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func isAccessibilitySelected() -> Bool { isSelected }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        action?()
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var font: NSFont {
        switch style {
        case .readout: barReadoutFont
        case .segment: Design.Typography.labelEmphasis.nsFont
        case .icon, .primary: Design.Typography.emphasis.nsFont
        }
    }

    private var attributedTitle: NSAttributedString {
        let color: NSColor = switch style {
        case .primary: .white
        case .segment: isSelected || hovered ? .labelColor : .secondaryLabelColor
        default: .labelColor
        }
        let text = NSMutableAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        if let trailingGlyph {
            text.append(NSAttributedString(string: "  " + trailingGlyph, attributes: [
                .font: Design.Typography.labelEmphasis.nsFont,
                .foregroundColor: color.withAlphaComponent(0.7),
            ]))
        }
        return text
    }

    var preferredWidth: CGFloat {
        let padding = style == .primary ? Design.Space.md : Design.Space.sm + 2
        let floor = style == .segment ? Design.ControlHeight.regular + Design.Space.xxs : 0
        return max(floor, ceil(attributedTitle.size().width) + padding * 2)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = isEnabled }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return super.mouseDown(with: event) }
        pressed = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return super.mouseDragged(with: event) }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return super.mouseUp(with: event) }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = Design.IconButton.cornerRadius
        let shape = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        if style == .primary {
            var fill = NSColor.controlAccentColor
            if pressed { fill = fill.blended(withFraction: 0.18, of: .black) ?? fill } else if hovered { fill = fill.blended(withFraction: 0.1, of: .white) ?? fill }
            fill.setFill()
            shape.fill()
        } else {
            let alpha = Design.IconButton.fillAlpha(hovered: hovered, pressed: pressed, on: isSelected)
            if alpha > 0 {
                NSColor.labelColor.withAlphaComponent(alpha).setFill()
                shape.fill()
            }
        }
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(Design.IconButton.Size.small.symbolConfiguration) {
            let tinted = image.tinted(hovered ? .labelColor : .secondaryLabelColor)
            let size = tinted.size
            tinted.draw(in: NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height))
            return
        }
        let text = attributedTitle
        let size = text.size()
        text.draw(at: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded()))
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return image
    }
}

/// The All-In-One picker: cancel, the capture modes in three groups, and the self-timer.
private final class ModeBar: HUDSurface {
    private unowned let overlay: AreaSelectionOverlay
    private let cancelButton = ModeButton()
    private let modeButtons: [(CaptureMode, ModeButton)]
    private let timerButton = ModeButton()
    private let separators = [BarDivider(), BarDivider(), BarDivider(), BarDivider()]
    private let pill = SelectionPill()
    private var shownMode: CaptureMode?
    private(set) var isTucked = false
    private(set) var preferredSize = NSSize(width: 300, height: ModeBar.height)

    private static let height = Design.Bar.floatingHeight
    private static let inset = Design.Bar.inset
    static let modeWidth: CGFloat = 36

    init(overlay: AreaSelectionOverlay) {
        self.overlay = overlay
        modeButtons = CaptureMode.allCases.map { mode in
            let button = ModeButton()
            switch mode {
            case .gif: button.badge = "GIF"
            default: button.symbol = mode.symbol
            }
            button.toolTip = "\(mode.title)  \(String(mode.key).uppercased())"
            button.setAccessibilityLabel(mode.title)
            return (mode, button)
        }
        super.init()
        cornerRadius = Design.Radius.lg
        cancelButton.symbol = "xmark"
        cancelButton.symbolSize = Design.IconButton.Size.small.symbolPointSize
        cancelButton.toolTip = "Cancel  esc"
        cancelButton.setAccessibilityLabel("Cancel")
        cancelButton.action = { [unowned overlay] in overlay.cancel() }
        for (mode, button) in modeButtons {
            button.action = { [unowned overlay] in overlay.setMode(mode) }
        }
        timerButton.symbol = "timer"
        timerButton.symbolSize = Design.IconButton.Size.small.symbolPointSize
        timerButton.action = { [unowned overlay] in overlay.cycleTimer() }
        content.addSubview(pill)
        ([cancelButton, timerButton] + modeButtons.map(\.1) + separators).forEach(content.addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Capture mode")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isTucked else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for view in content.subviews.reversed() where view is ModeButton && !view.isHidden {
            if let hit = view.hitTest(convert(local, to: content)) { return hit }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {}

    /// Rises into place as the overlay fades in.
    func present() {
        guard !Motion.reduced, let layer else { return }
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = -10
        rise.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [rise, fade]
        group.duration = 0.26
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        layer.add(group, forKey: "present")
    }

    func setTucked(_ tucked: Bool) {
        guard tucked != isTucked else { return }
        isTucked = tucked
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : tucked ? 0.12 : 0.2
            animator().alphaValue = tucked ? 0 : 1
        }
    }

    func update() {
        let mode = overlay.mode
        for (candidate, button) in modeButtons {
            button.isSelected = candidate == mode
        }
        let timer = overlay.timer
        timerButton.isEnabled = mode.supportsTimer
        timerButton.caption = timer == 0 || !mode.supportsTimer ? "Off" : "\(timer)s"
        timerButton.isSelected = false
        timerButton.isActive = timer > 0 && mode.supportsTimer
        timerButton.toolTip = mode.supportsTimer ? "Self-timer: click to change" : "Recordings and scrolling captures start when you're ready"
        timerButton.setAccessibilityLabel(timer == 0 ? "Self-timer off" : "Self-timer \(timer) seconds")
        layoutItems()
        guard let selected = modeButtons.first(where: { $0.0 == mode })?.1 else { return }
        let target = selected.frame
        if shownMode == nil || Motion.reduced {
            pill.frame = target
        } else if shownMode != mode {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
                pill.animator().frame = target
            }
        }
        shownMode = mode
    }

    private func layoutItems() {
        let height = Self.height, inset = Self.inset
        let item = Design.ControlHeight.regular
        var x = inset
        func place(_ view: NSView, width: CGFloat, height itemHeight: CGFloat = item) {
            view.frame = NSRect(x: x, y: ((height - itemHeight) / 2).rounded(), width: width, height: itemHeight)
            x += width
        }
        func divider(_ index: Int) {
            x += Design.Bar.groupSpacing / 2
            place(separators[index], width: 1, height: Design.Bar.dividerHeight)
            x += Design.Bar.groupSpacing / 2
        }
        place(cancelButton, width: item)
        divider(0)
        var previous: CaptureMode?
        for (mode, button) in modeButtons {
            switch previous {
            case .fullscreen: divider(1)
            case .text: divider(2)
            case nil: break
            default: x += Design.Bar.itemSpacing
            }
            place(button, width: Self.modeWidth)
            previous = mode
        }
        divider(3)
        place(timerButton, width: timerButton.preferredWidth)
        preferredSize = NSSize(width: x + inset, height: height)
    }
}

/// The rounded tile behind the selected mode; it slides from mode to mode.
private final class SelectionPill: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Design.IconButton.cornerRadius
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.16 : 0.1).cgColor
    }
}

private final class ModeButton: NSView {
    var symbol: String? { didSet { needsDisplay = true } }
    var symbolSize = Design.IconButton.Size.regular.symbolPointSize
    /// Text drawn as the glyph, in a small outlined tag, for modes no symbol names well.
    var badge: String?
    var caption: String? { didSet { if caption != oldValue { needsDisplay = true } } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// Tints the glyph with the accent colour, for a control that's switched on.
    var isActive = false { didSet { if isActive != oldValue { needsDisplay = true } } }
    var isEnabled = true { didSet { if isEnabled != oldValue { hovered = false; needsDisplay = true } } }
    var action: (() -> Void)?

    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func isAccessibilitySelected() -> Bool { isSelected }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        action?()
        return true
    }

    private var captionAttributes: [NSAttributedString.Key: Any] {
        [.font: barReadoutFont, .foregroundColor: glyphColor]
    }

    var preferredWidth: CGFloat {
        guard caption != nil else { return ModeBar.modeWidth }
        let widest = ["Off", "10s"].map { NSAttributedString(string: $0, attributes: captionAttributes).size().width }.max() ?? 0
        return ceil(Design.Space.sm + 2 + symbolSize + Design.Space.xs + widest + Design.Space.sm + 2)
    }

    private var glyphColor: NSColor {
        if !isEnabled { return .tertiaryLabelColor }
        if isActive { return .controlAccentColor }
        return isSelected || hovered ? .labelColor : .secondaryLabelColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = isEnabled }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha = Design.IconButton.fillAlpha(hovered: hovered && !isSelected, pressed: pressed)
        if alpha > 0 {
            NSColor.labelColor.withAlphaComponent(alpha).setFill()
            let radius = Design.IconButton.cornerRadius
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        let color = glyphColor
        if let badge {
            drawBadge(badge, color: color)
            return
        }
        guard let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: symbolSize, weight: isSelected ? .medium : .regular)) else { return }
        let tinted = image.tinted(color)
        let size = tinted.size
        if let caption {
            let text = NSAttributedString(string: caption, attributes: captionAttributes)
            let textSize = text.size()
            let x = Design.Space.sm + 2
            tinted.draw(in: NSRect(x: x, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height))
            text.draw(at: NSPoint(x: x + symbolSize + Design.Space.xs, y: ((bounds.height - textSize.height) / 2).rounded()))
            return
        }
        tinted.draw(in: NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height))
    }

    /// The text in a rounded outline the size of a symbol, so it sits in the row like one.
    private func drawBadge(_ text: String, color: NSColor) {
        let base = NSFont.systemFont(ofSize: 8.5, weight: isSelected ? .heavy : .bold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 8.5) } ?? base
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .kern: 0.3])
        let size = string.size()
        let tag = NSRect(x: 0, y: 0, width: ceil(size.width) + 7, height: 14)
        let rect = tag.offsetBy(dx: ((bounds.width - tag.width) / 2).rounded(), dy: ((bounds.height - tag.height) / 2).rounded())
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: 3.5, yRadius: 3.5)
        outline.lineWidth = isSelected ? 1.5 : 1.25
        color.setStroke()
        outline.stroke()
        string.draw(at: NSPoint(x: rect.minX + ((rect.width - size.width) / 2) + 0.15, y: rect.minY + ((rect.height - size.height) / 2).rounded(.down) + 0.5))
    }
}

extension CaptureMode {
    var symbol: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .scrolling: "scroll"
        case .text: "text.viewfinder"
        case .video: "record.circle"
        case .gif: "photo.stack"
        }
    }
}

/// Magnified pixels around the pointer, with the colour and position of the centre pixel underneath.
private final class LoupeView: NSView {
    private static let cells = 15
    private static let cell: CGFloat = 8
    private static var diameter: CGFloat { CGFloat(cells) * cell }

    private let readout = HUDSurface()
    private let swatch = NSView()
    private let hex = label("", font: LoupeView.hexFont)
    private let position = label("", font: Design.Typography.caption.nsFont, color: .secondaryLabelColor)
    private let copyKey = KeyCap("C")
    private let copyLabel = label("Copy", font: Design.Typography.caption.nsFont, color: .secondaryLabelColor)
    private static let hexFont = NSFont.monospacedSystemFont(ofSize: Design.Typography.caption.size, weight: .semibold)
    private var snapshot: CGImage?
    private var pixel = (x: 0, y: 0)
    private(set) var preferredSize = NSSize(width: 120, height: 152)

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        readout.cornerRadius = Design.Radius.capsule(height: Design.ControlHeight.mini)
        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = Design.Radius.xs
        swatch.layer?.cornerCurve = .continuous
        swatch.layer?.borderWidth = Design.Floating.hairlineWidth
        copyLabel.sizeToFit()
        [swatch, hex, position, copyKey, copyLabel].forEach(readout.content.addSubview)
        addSubview(readout)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(snapshot: CGImage, pixel: (x: Int, y: Int), color: SampledColor?, coordinates: CGPoint, copied: String?) {
        self.snapshot = snapshot
        self.pixel = pixel
        if let color {
            swatch.layer?.backgroundColor = CGColor(srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
        }
        swatch.layer?.borderColor = NSColor(white: 0.5, alpha: 0.5).cgColor
        if let copied {
            let text = NSMutableAttributedString(string: "Copied ", attributes: [.font: Design.Typography.caption.nsFont, .foregroundColor: NSColor.secondaryLabelColor])
            text.append(NSAttributedString(string: copied, attributes: [.font: Self.hexFont, .foregroundColor: NSColor.labelColor]))
            hex.attributedStringValue = text
            position.stringValue = ""
        } else {
            hex.attributedStringValue = NSAttributedString(string: color?.hex ?? "—", attributes: [
                .font: Self.hexFont, .foregroundColor: NSColor.labelColor,
            ])
            position.stringValue = "\(Int(coordinates.x)), \(Int(coordinates.y))"
        }
        copyKey.isHidden = copied != nil || color == nil
        copyLabel.isHidden = copyKey.isHidden
        hex.sizeToFit()
        position.sizeToFit()

        let height = Design.ControlHeight.mini
        let swatchSide: CGFloat = 12
        var x = (height - swatchSide) / 2
        swatch.frame = NSRect(x: x, y: x, width: swatchSide, height: swatchSide)
        x += swatchSide + Design.Space.xs
        hex.frame.origin = NSPoint(x: x, y: ((height - hex.frame.height) / 2).rounded())
        x += hex.frame.width
        if !position.stringValue.isEmpty {
            x += Design.Space.sm
            position.frame.origin = NSPoint(x: x, y: ((height - position.frame.height) / 2).rounded())
            x += position.frame.width
        }
        if !copyKey.isHidden {
            x += Design.Space.sm
            let key = copyKey.intrinsicContentSize
            let keyHeight: CGFloat = 16
            copyKey.frame = NSRect(x: x, y: ((height - keyHeight) / 2).rounded(), width: max(keyHeight, key.width - 4), height: keyHeight)
            x += copyKey.frame.width + Design.Space.xxs
            copyLabel.frame.origin = NSPoint(x: x, y: ((height - copyLabel.frame.height) / 2).rounded())
            x += copyLabel.frame.width
        }
        x += Design.Space.md - 2
        let width = max(Self.diameter, x)
        preferredSize = NSSize(width: width, height: Self.diameter + 8 + height)
        readout.frame = NSRect(x: ((width - x) / 2).rounded(), y: 0, width: x, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let snapshot, let context = NSGraphicsContext.current?.cgContext else { return }
        let diameter = Self.diameter, cell = Self.cell, count = Self.cells
        let circle = NSRect(x: ((bounds.width - diameter) / 2).rounded(), y: bounds.height - diameter, width: diameter, height: diameter)
        let scale = window?.backingScaleFactor ?? 2
        let hairline = 1 / scale

        for shadow in Design.Floating.shadows {
            NSGraphicsContext.saveGraphicsState()
            shadow.nsShadow.set()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: circle).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: circle).addClip()
        let half = count / 2
        let wanted = CGRect(x: pixel.x - half, y: pixel.y - half, width: count, height: count)
        let available = wanted.intersection(CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height))
        if !available.isNull, let crop = snapshot.cropping(to: available) {
            context.interpolationQuality = .none
            context.draw(crop, in: CGRect(
                x: circle.minX + (available.minX - wanted.minX) * cell,
                y: circle.maxY - (available.maxY - wanted.minY) * cell,
                width: available.width * cell, height: available.height * cell
            ))
        }
        let grid = NSBezierPath()
        for index in 1..<count {
            let offset = CGFloat(index) * cell
            grid.move(to: NSPoint(x: circle.minX + offset, y: circle.minY))
            grid.line(to: NSPoint(x: circle.minX + offset, y: circle.maxY))
            grid.move(to: NSPoint(x: circle.minX, y: circle.minY + offset))
            grid.line(to: NSPoint(x: circle.maxX, y: circle.minY + offset))
        }
        NSColor(white: 0.5, alpha: 0.16).setStroke()
        grid.lineWidth = hairline
        grid.stroke()
        let center = NSRect(x: circle.minX + CGFloat(half) * cell, y: circle.minY + CGFloat(half) * cell, width: cell, height: cell)
        NSColor(white: 0, alpha: 0.6).setStroke()
        let outer = NSBezierPath(rect: center.insetBy(dx: -hairline / 2, dy: -hairline / 2))
        outer.lineWidth = hairline
        outer.stroke()
        NSColor.white.setStroke()
        let inner = NSBezierPath(rect: center.insetBy(dx: hairline * 1.5, dy: hairline * 1.5))
        inner.lineWidth = hairline * 2
        inner.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor(white: 1, alpha: 0.95).setStroke()
        let ring = NSBezierPath(ovalIn: circle.insetBy(dx: 1, dy: 1))
        ring.lineWidth = 2
        ring.stroke()
        NSColor(white: 0, alpha: 0.25).setStroke()
        let edge = NSBezierPath(ovalIn: circle.insetBy(dx: -hairline / 2, dy: -hairline / 2))
        edge.lineWidth = hairline
        edge.stroke()
    }
}
