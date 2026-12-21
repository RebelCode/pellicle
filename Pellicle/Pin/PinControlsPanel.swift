import AppKit

/// The floating bar that appears beside a pin on hover, so the pinned image itself stays uncovered.
final class PinControlsPanel: NSPanel {
    enum Control {
        case button(String, String, () -> Void)
        /// A button you drag from rather than click; the handler starts the drag with the mouse-dragged event.
        case dragSource(String, String, (NSEvent, NSView) -> Void)
        case divider
    }

    /// Room between the bar's edge and its buttons, so the bar radius stays concentric with theirs.
    static let inset = (Design.Bar.compactHeight - Design.ControlHeight.small) / 2
    /// Space either side of the divider between the close button and the actions.
    static let dividerSpacing = Design.Space.xs

    var onHover: ((Bool) -> Void)?

    init(controls: [Control]) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let views: [NSView] = controls.map { control in
            switch control {
            case .button(let symbol, let help, let handler):
                return PinControlButton(symbol: symbol, help: help, handler: handler)
            case .dragSource(let symbol, let help, let handler):
                return PinControlButton(symbol: symbol, help: help, dragHandler: handler)
            case .divider:
                let line = NSBox()
                line.boxType = .separator
                line.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    line.widthAnchor.constraint(equalToConstant: 1),
                    line.heightAnchor.constraint(equalToConstant: Design.Bar.dividerHeight),
                ])
                return line
            }
        }
        let stack = NSStackView(views: views)
        stack.spacing = Design.Bar.itemSpacing
        for (index, view) in views.enumerated() where view is NSBox {
            stack.setCustomSpacing(Self.dividerSpacing, after: view)
            if index > 0 { stack.setCustomSpacing(Self.dividerSpacing, after: views[index - 1]) }
        }
        let inset = Self.inset
        stack.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)

        let background = PinControlsBackground()
        background.onHover = { [weak self] inside in self?.onHover?(inside) }
        Design.Floating.style(background, cornerRadius: Design.Radius.md)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        contentView = background
        setContentSize(stack.fittingSize)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PinControlsBackground: NSVisualEffectView {
    var onHover: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        Design.Floating.updateHairline(self)
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

private final class PinControlButton: NSButton {
    private let handler: () -> Void
    private var dragHandler: ((NSEvent, NSView) -> Void)?
    private var isHovering = false { didSet { refreshBackground() } }
    private var isPressed = false { didSet { refreshBackground() } }

    init(symbol: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        let size = Design.IconButton.Size.small
        super.init(frame: NSRect(x: 0, y: 0, width: size.height, height: size.height))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(size.symbolConfiguration)
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = .labelColor
        toolTip = help
        setAccessibilityLabel(help)
        wantsLayer = true
        layer?.cornerRadius = Design.IconButton.cornerRadius
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: size.height), heightAnchor.constraint(equalToConstant: size.height)])
    }

    convenience init(symbol: String, help: String, dragHandler: @escaping (NSEvent, NSView) -> Void) {
        self.init(symbol: symbol, help: help) {}
        self.dragHandler = dragHandler
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if dragHandler != nil { addCursorRect(bounds, cursor: .openHand) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        guard let window else { return }
        let start = convert(event.locationInWindow, from: nil)
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let point = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(point)
            if let dragHandler, next.type == .leftMouseDragged, hypot(point.x - start.x, point.y - start.y) > 3 {
                isPressed = false
                dragHandler(next, self)
                return
            }
            if next.type == .leftMouseUp {
                isPressed = false
                if inside { handler() }
                return
            }
            isPressed = inside
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBackground()
    }

    private func refreshBackground() {
        let alpha = Design.IconButton.fillAlpha(hovered: isHovering, pressed: isPressed)
        CATransaction.begin()
        CATransaction.setAnimationDuration(isPressed ? 0.05 : Motion.hover)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        }
        CATransaction.commit()
    }
}
