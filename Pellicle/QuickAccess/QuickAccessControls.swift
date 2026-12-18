import AppKit

/// Dark capsule with white text for a duration, GIF tag or pixel size; readable over any capture.
final class InfoBadge: NSView {
    static let height: CGFloat = 18

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private(set) var text = ""

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.5).cgColor
        layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        layer?.borderWidth = 0.5
        layer?.cornerCurve = .continuous
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        label.textColor = NSColor(white: 1, alpha: 0.95)
        icon.contentTintColor = NSColor(white: 1, alpha: 0.95)
        addSubview(icon)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func set(text: String, symbol: String?) {
        self.text = text
        label.stringValue = text
        label.sizeToFit()
        let height = Self.height
        var x: CGFloat = 7
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold)) {
            icon.image = image
            icon.isHidden = false
            icon.frame = NSRect(x: x, y: ((height - image.size.height) / 2).rounded(), width: image.size.width, height: image.size.height)
            x += image.size.width + 4
        } else {
            icon.isHidden = true
        }
        label.frame.origin = NSPoint(x: x, y: ((height - label.frame.height) / 2).rounded())
        setFrameSize(NSSize(width: ceil(x + label.frame.width + 7), height: height))
        layer?.cornerRadius = height / 2
        superview?.needsLayout = true
    }
}

final class ProgressCover: NSView {
    private let title = NSTextField(labelWithString: "Converting to GIF")
    private let track = CALayer()
    private let fill = CALayer()

    var progress: Double = 0 {
        didSet { needsLayout = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        title.font = .systemFont(ofSize: 11.5, weight: .semibold)
        title.textColor = .white
        title.alignment = .center
        addSubview(title)
        track.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        fill.backgroundColor = NSColor.white.cgColor
        layer?.addSublayer(track)
        track.addSublayer(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        title.sizeToFit()
        let width = min(bounds.width - 48, 160)
        title.frame = NSRect(x: 0, y: (bounds.midY + 3).rounded(), width: bounds.width, height: title.frame.height)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        track.frame = CGRect(x: ((bounds.width - width) / 2).rounded(), y: (bounds.midY - 9).rounded(), width: width, height: 4)
        track.cornerRadius = 2
        fill.cornerRadius = 2
        fill.frame = CGRect(x: 0, y: 0, width: max(4, width * min(max(progress, 0), 1)), height: 4)
        CATransaction.commit()
    }
}

/// Shown while a swipe away from the screen edge would save the card.
final class SwipeHint: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let badge = NSView()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "Save")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.6).cgColor
        badge.layer?.cornerCurve = .continuous
        icon.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
        icon.contentTintColor = .white
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .white
        badge.addSubview(icon)
        badge.addSubview(label)
        addSubview(badge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        label.sizeToFit()
        let iconSize = icon.image?.size ?? .zero
        let height: CGFloat = 24
        let width = ceil(10 + iconSize.width + 5 + label.frame.width + 11)
        badge.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        badge.layer?.cornerRadius = height / 2
        icon.frame = NSRect(x: 10, y: ((height - iconSize.height) / 2).rounded(), width: iconSize.width, height: iconSize.height)
        label.frame.origin = NSPoint(x: 10 + iconSize.width + 5, y: ((height - label.frame.height) / 2).rounded())
    }

    func update(progress: CGFloat, armed: Bool) {
        alphaValue = min(max((progress - 0.2) / 0.8, 0), 1)
        badge.layer?.backgroundColor = (armed ? NSColor.controlAccentColor.withAlphaComponent(0.92) : NSColor(white: 0, alpha: 0.6)).cgColor
        needsLayout = true
    }
}

/// Compact button for the card: dark glass circles and capsules for secondary actions, light capsules for Copy and Save.
final class QuickAccessButton: NSButton {
    private enum Style { case glass, light }

    static let cornerSize: CGFloat = 22

    private let handler: () -> Void
    private let style: Style
    private var isInside = false
    private var isPressed = false

    init(symbol: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .glass
        super.init(frame: NSRect(x: 0, y: 0, width: Self.cornerSize, height: Self.cornerSize))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: symbol == "xmark" ? 9 : 10, weight: .bold))
        imagePosition = .imageOnly
        contentTintColor = NSColor(white: 1, alpha: 0.95)
        configure(help: help)
    }

    init(badge: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .glass
        let font = NSFont.systemFont(ofSize: 10, weight: .bold)
        let width = ceil((badge as NSString).size(withAttributes: [.font: font]).width) + 16
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.cornerSize))
        attributedTitle = NSAttributedString(string: badge, attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.95), .kern: 0.3])
        configure(help: help)
    }

    init(title: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .light
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let width = max(54, ceil((title as NSString).size(withAttributes: [.font: font]).width) + 24)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor(white: 0.08, alpha: 0.92)])
        configure(help: help)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func configure(help: String) {
        isBordered = false
        bezelStyle = .regularSquare
        toolTip = help
        setAccessibilityLabel(help)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
        layer?.cornerCurve = .continuous
        if style == .light {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.2
            layer?.shadowRadius = 2.5
            layer?.shadowOffset = CGSize(width: 0, height: -1)
        } else {
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        }
        target = self
        action = #selector(run)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        refresh()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        isInside = true
        refresh()
    }

    override func mouseExited(with event: NSEvent) {
        isInside = false
        refresh()
    }

    /// Tracks the press itself so the pressed look follows the pointer in and out, like a native button.
    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refresh()
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            inside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp { break }
            if inside != isPressed {
                isPressed = inside
                refresh()
            }
        }
        isPressed = false
        isInside = inside
        refresh()
        if inside { sendAction(action, to: target) }
    }

    private func refresh() {
        guard let layer else { return }
        let fill: NSColor
        switch style {
        case .glass: fill = NSColor(white: isPressed ? 0.22 : (isInside ? 0.16 : 0.06), alpha: isPressed ? 0.82 : (isInside ? 0.74 : 0.58))
        case .light: fill = NSColor(white: isPressed ? 0.84 : 1, alpha: isPressed ? 0.96 : (isInside ? 1 : 0.9))
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(isPressed ? 0.05 : 0.12)
        layer.backgroundColor = fill.cgColor
        CATransaction.commit()
    }

    @objc private func run() {
        handler()
    }
}
