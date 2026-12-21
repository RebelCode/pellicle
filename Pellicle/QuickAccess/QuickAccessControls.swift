import AppKit

/// Dark capsule with white text for a duration, GIF tag or pixel size; readable over any capture.
final class InfoBadge: NSView {
    static let height = Design.ControlHeight.mini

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
        icon.contentTintColor = NSColor(white: 1, alpha: 0.95)
        addSubview(icon)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// detail follows the text in a dimmer white, such as the "@2x" after a pixel size.
    func set(text: String, detail: String? = nil, symbol: String?) {
        self.text = text
        let font = Design.Typography.caption.nsFont
        let title = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.95)])
        if let detail {
            title.append(NSAttributedString(string: " \(detail)", attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.55)]))
        }
        label.attributedStringValue = title
        label.sizeToFit()
        let height = Self.height
        var x = Design.Space.sm
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: .medium, scale: .small)) {
            icon.image = image
            icon.isHidden = false
            icon.frame = NSRect(x: x, y: ((height - image.size.height) / 2).rounded(), width: image.size.width, height: image.size.height)
            x += image.size.width + Design.Space.xxs
        } else {
            icon.isHidden = true
        }
        label.frame.origin = NSPoint(x: x, y: ((height - label.frame.height) / 2).rounded())
        setFrameSize(NSSize(width: ceil(x + label.frame.width + Design.Space.sm), height: height))
        layer?.cornerRadius = Design.Radius.capsule(height: height)
        superview?.needsLayout = true
    }
}

/// Marks the newest card in a stack: an accent dot in a white ring, the colours of a selection handle.
final class NewestDot: NSView {
    static let size: CGFloat = 10

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        guard let layer else { return }
        layer.cornerRadius = Self.size / 2
        layer.borderWidth = Design.Handle.ringWidth
        layer.borderColor = NSColor.white.cgColor
        Design.Handle.shadow.apply(to: layer)
        setAccessibilityElement(false)
        updateColour()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColour()
    }

    private func updateColour() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
    }
}

/// Covers the card while a recording converts to GIF or a capture uploads, with a button that cancels it.
final class ProgressCover: NSView {
    private let title = NSTextField(labelWithString: "Converting to GIF")

    /// What's happening, and the cancel button's tooltip to match.
    func setTitle(_ text: String, cancelHelp: String) {
        title.stringValue = text
        cancelButton.toolTip = cancelHelp
        cancelButton.setAccessibilityLabel(cancelHelp)
        needsLayout = true
    }

    #if DEBUG
    var debugTitle: String { title.stringValue }
    #endif
    private let percent = NSTextField(labelWithString: "0%")
    private let track = CALayer()
    private let fill = CALayer()
    private let cancelButton: QuickAccessButton

    var progress: Double = 0 {
        didSet {
            percent.stringValue = "\(Int((min(max(progress, 0), 1) * 100).rounded(.down)))%"
            needsLayout = true
        }
    }

    init(onCancel: @escaping () -> Void) {
        cancelButton = QuickAccessButton(symbol: Design.Symbol.close, help: "Cancel Conversion", handler: onCancel)
        super.init(frame: .zero)
        wantsLayer = true
        title.font = Design.Typography.emphasis.nsFont
        title.textColor = .white
        title.alignment = .center
        addSubview(title)
        percent.font = Design.Typography.caption.nsFont
        percent.textColor = NSColor(white: 1, alpha: 0.8)
        addSubview(percent)
        track.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        fill.backgroundColor = NSColor.white.cgColor
        layer?.addSublayer(track)
        track.addSublayer(fill)
        addSubview(cancelButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        title.sizeToFit()
        let inset = QuickAccessButton.cornerInset
        cancelButton.setFrameOrigin(NSPoint(x: inset, y: bounds.maxY - inset - cancelButton.frame.height))
        // The bar and its percentage sit centred as one line under the title.
        percent.sizeToFit()
        let percentWidth = ceil(("100%" as NSString).size(withAttributes: [.font: Design.Typography.caption.nsFont]).width)
        let width = min(bounds.width - 48 - percentWidth - Design.Space.sm, 140)
        let barHeight: CGFloat = 4
        let gap = Design.Space.sm
        let block = title.frame.height + gap + percent.frame.height
        let top = ((bounds.height + block) / 2).rounded()
        title.frame = NSRect(x: 0, y: top - title.frame.height, width: bounds.width, height: title.frame.height)
        let barX = ((bounds.width - width - Design.Space.sm - percentWidth) / 2).rounded()
        let lineMid = top - block + percent.frame.height / 2
        percent.frame = NSRect(x: barX + width + Design.Space.sm, y: top - block, width: percentWidth, height: percent.frame.height)
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.layout)
        track.frame = CGRect(x: barX, y: (lineMid - barHeight / 2).rounded(), width: width, height: barHeight)
        track.cornerRadius = barHeight / 2
        fill.cornerRadius = barHeight / 2
        fill.frame = CGRect(x: 0, y: 0, width: max(barHeight, width * min(max(progress, 0), 1)), height: barHeight)
        CATransaction.commit()
    }
}

/// Shown while a swipe away from the screen edge would save the card: the Copy and Save pill style, which
/// grows to full size and takes the accent once letting go would save.
final class SwipeHint: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let badge = NSView()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "Save")
    private var isArmed = false
    private static let ink = NSColor(white: 0.08, alpha: 0.92)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
        badge.layer?.cornerCurve = .continuous
        if let layer = badge.layer { Design.Floating.contactShadow.apply(to: layer) }
        let font = Design.Typography.emphasis.nsFont
        icon.image = NSImage(systemSymbolName: Design.Symbol.save, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: .semibold))
        icon.contentTintColor = Self.ink
        label.font = font
        label.textColor = Self.ink
        badge.addSubview(icon)
        badge.addSubview(label)
        addSubview(badge)
        applyScale(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        label.sizeToFit()
        let iconSize = icon.image?.size ?? .zero
        let height = Design.ControlHeight.small
        let padding = Design.Space.md
        let gap = Design.Space.xs
        let width = ceil(padding + iconSize.width + gap + label.frame.width + padding)
        badge.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        badge.layer?.cornerRadius = Design.Radius.capsule(height: height)
        icon.frame = NSRect(x: padding, y: ((height - iconSize.height) / 2).rounded(), width: iconSize.width, height: iconSize.height)
        label.frame.origin = NSPoint(x: padding + iconSize.width + gap, y: ((height - label.frame.height) / 2).rounded())
        applyScale(animated: false)
    }

    func update(progress: CGFloat, armed: Bool) {
        alphaValue = min(max((progress - 0.2) / 0.8, 0), 1)
        guard armed != isArmed else { return }
        isArmed = armed
        let ink = armed ? NSColor.white : Self.ink
        icon.contentTintColor = ink
        label.textColor = ink
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.hover)
        badge.layer?.backgroundColor = (armed ? NSColor.controlAccentColor : NSColor(white: 1, alpha: 0.92)).cgColor
        CATransaction.commit()
        applyScale(animated: true)
    }

    /// 90% while the swipe is short of saving, full size once it would save, scaled about the pill's centre.
    private func applyScale(animated: Bool) {
        guard let layer = badge.layer else { return }
        let scale: CGFloat = isArmed ? 1 : 0.9
        let size = badge.bounds.size
        let transform = CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0), CATransform3DMakeScale(scale, scale, 1)),
            CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        )
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.reduced)
        CATransaction.setAnimationDuration(Motion.hover)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer.transform = transform
        CATransaction.commit()
    }
}

/// Compact button for the card: dark glass circles for the corner actions, light capsules for Copy and Save.
final class QuickAccessButton: NSButton {
    private enum Style { case glass, light }

    static let cornerSize = Design.ControlHeight.small
    /// Distance from the card edge to a corner button or badge.
    static let cornerInset = Design.Space.sm

    private let handler: () -> Void
    private let style: Style
    private var isInside = false
    private var isPressed = false

    init(symbol: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .glass
        super.init(frame: NSRect(x: 0, y: 0, width: Self.cornerSize, height: Self.cornerSize))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(Design.IconButton.Size.mini.symbolConfiguration)
        imagePosition = .imageOnly
        contentTintColor = NSColor(white: 1, alpha: 0.95)
        configure(help: help)
    }

    /// A corner button that names its action in a short word where no symbol reads clearly, such as GIF.
    init(text: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .glass
        super.init(frame: NSRect(x: 0, y: 0, width: Self.cornerSize, height: Self.cornerSize))
        let size = Design.IconButton.Size.mini
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size.symbolPointSize, weight: size.symbolWeight.appKit),
            .foregroundColor: NSColor(white: 1, alpha: 0.95),
        ])
        configure(help: help)
    }

    init(title: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        style = .light
        let font = Design.Typography.labelEmphasis.nsFont
        let width = max(56, ceil((title as NSString).size(withAttributes: [.font: font]).width) + Design.Space.md * 2)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Design.ControlHeight.mini))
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
        layer?.cornerRadius = Design.Radius.capsule(height: frame.height)
        layer?.cornerCurve = .continuous
        if style == .light, let layer {
            Design.Floating.contactShadow.apply(to: layer)
            layer.borderWidth = 0.5
            layer.borderColor = NSColor(white: 0, alpha: 0.1).cgColor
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
        case .light: fill = NSColor(white: isPressed ? 0.84 : 1, alpha: isPressed ? 0.96 : (isInside ? 1 : 0.92))
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(isPressed ? 0.05 : Motion.hover)
        layer.backgroundColor = fill.cgColor
        CATransaction.commit()
    }

    @objc private func run() {
        handler()
    }
}
