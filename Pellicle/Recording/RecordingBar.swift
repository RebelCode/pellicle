import AppKit

/// Shared look for the floating bars around a recording: the setup bar before it starts and the
/// controls bar while it runs. Non-activating panels, so the app being recorded keeps focus.
class RecordingBarPanel: NSPanel {
    static let height = Design.Bar.floatingHeight
    private static let gap = Design.Space.md

    let stack = NSStackView()
    private let barHeight: CGFloat
    private var area: NSRect = .zero
    private var placedOrigin: NSPoint?

    /// A compact bar passes a smaller height, its radius and inset, keeping the corners concentric with its buttons.
    init(height: CGFloat = RecordingBarPanel.height, cornerRadius: CGFloat = Design.Radius.lg, inset: CGFloat = Design.Bar.inset) {
        barHeight = height
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = BarBackground()
        Design.Floating.style(background, cornerRadius: cornerRadius)
        contentView = background

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Design.Bar.itemSpacing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.heightAnchor.constraint(equalToConstant: height),
        ])
    }

    override var canBecomeMain: Bool { false }

    /// Centres the bar under the area, above it when there's no room below, or inside its bottom edge
    /// when the area fills the screen. The bar is Pellicle's own window, so it never shows in the recording.
    func place(near globalArea: CGRect) {
        area = Displays.appKitRect(fromGlobal: globalArea)
        placedOrigin = nil
        relayout()
    }

    /// Resizes to fit the content, keeping the bar centred where it was placed or dragged to.
    func relayout() {
        stack.layoutSubtreeIfNeeded()
        let size = NSSize(width: ceil(stack.fittingSize.width), height: barHeight)
        let screen = Displays.screen(mostlyContaining: area) ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var origin: NSPoint
        if isVisible, placedOrigin != nil {
            origin = NSPoint(x: frame.midX - size.width / 2, y: frame.minY)
        } else {
            origin = NSPoint(x: area.midX - size.width / 2, y: area.minY - Self.gap - size.height)
            if origin.y < visible.minY + Design.Space.sm {
                origin.y = area.maxY + Self.gap
                if origin.y + size.height > visible.maxY - Design.Space.sm {
                    origin.y = max(area.minY, visible.minY) + Design.Space.xl
                }
            }
        }
        origin.x = min(max(origin.x, visible.minX + Design.Space.sm), visible.maxX - size.width - Design.Space.sm)
        setFrame(NSRect(origin: origin, size: size), display: true)
        placedOrigin = origin
        invalidateShadow()
    }

    func present() {
        relayout()
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.18
            animator().alphaValue = 1
        }
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.14
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { self.orderOut(nil) }
        }
    }

    /// The divider between groups, with the stack's item spacing on each side making up the group gap.
    static func separator() -> NSView {
        let line = BarDivider()
        line.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: Design.Bar.groupSpacing - Design.Bar.itemSpacing * 2 + 1),
            holder.heightAnchor.constraint(equalToConstant: Design.Bar.dividerHeight),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: Design.Bar.dividerHeight),
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        ])
        return holder
    }
}

/// The floating material with its hairline kept in step with the appearance.
final class BarBackground: NSVisualEffectView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        Design.Floating.updateHairline(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        Design.Floating.updateHairline(self)
    }
}

/// A one-pixel line between groups of controls in every floating bar.
final class BarDivider: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 1, height: Design.Bar.dividerHeight) }
    override var allowsVibrancy: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: ((bounds.width - pixel) / 2), y: 0, width: pixel, height: bounds.height).fill()
    }
}

/// Size readouts in the bars: the selection size and the recording area.
let barReadoutFont = Design.TextStyle(size: Design.Typography.labelEmphasis.size, weight: .medium, monospacedDigits: true).nsFont

/// Borderless icon button with hover and pressed fills, an optional text label and an on state for toggles.
/// Takes the first click, since the bars are rarely key.
class BarButton: NSButton {
    enum Style {
        case plain
        case toggle
        case destructive
    }

    var symbol: String { didSet { refresh() } }
    var label: String? { didSet { refresh() } }
    var showsChevron = false { didSet { refresh() } }
    var isOn = false { didSet { refresh() } }
    var style: Style { didSet { refresh() } }
    var armedTint: NSColor? { didSet { refresh() } }
    private let size: Design.IconButton.Size

    private var isHovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(symbol: String, help: String, style: Style = .plain, size: Design.IconButton.Size = .regular) {
        self.symbol = symbol
        self.style = style
        self.size = size
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        toolTip = help
        setAccessibilityLabel(help)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: size.height).isActive = true
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var isEnabled: Bool { didSet { refresh() } }

    override var intrinsicContentSize: NSSize {
        var fitting = super.intrinsicContentSize
        let side = size.height
        fitting.height = side
        fitting.width = label == nil && !showsChevron ? side : ceil(fitting.width) + (label == nil ? 14 : 20)
        return fitting
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            var fill = NSColor.clear
            if let armedTint {
                fill = armedTint.withAlphaComponent(isHighlighted ? 0.24 : 0.14)
            } else if isEnabled {
                let on = style == .toggle && isOn
                fill = NSColor.labelColor.withAlphaComponent(Design.IconButton.fillAlpha(hovered: isHovered, pressed: isHighlighted, on: on))
            }
            layer?.backgroundColor = fill.cgColor
        }
        layer?.cornerRadius = Design.IconButton.cornerRadius
        layer?.cornerCurve = .continuous
    }

    private var tint: NSColor {
        if !isEnabled { return .tertiaryLabelColor }
        if let armedTint { return armedTint }
        switch style {
        case .plain: return .labelColor
        case .toggle: return isOn ? .controlAccentColor : .secondaryLabelColor
        case .destructive: return .labelColor
        }
    }

    func refresh() {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(size.symbolConfiguration)
        contentTintColor = tint
        let text = NSMutableAttributedString()
        if let label {
            text.append(NSAttributedString(string: label, attributes: [
                .font: Design.Typography.labelEmphasis.nsFont, .foregroundColor: tint,
            ]))
        }
        if showsChevron {
            let chevron = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
            let attachment = NSTextAttachment()
            attachment.image = chevron
            if let size = chevron?.size {
                attachment.bounds = NSRect(x: 0, y: 1, width: size.width, height: size.height)
            }
            if text.length > 0 { text.append(NSAttributedString(string: " ")) }
            let mark = NSMutableAttributedString(attachment: attachment)
            mark.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: NSRange(location: 0, length: mark.length))
            text.append(mark)
        }
        attributedTitle = text
        imagePosition = text.length == 0 ? .imageOnly : .imageLeading
        imageHugsTitle = true
        if style == .toggle { setAccessibilityValue(isOn ? "On" : "Off") }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }
}

/// The filled main action of a bar: Record before recording, Stop during it.
final class BarPrimaryButton: NSButton {
    private let fill: NSColor

    init(title: String?, symbol: String?, fill: NSColor, help: String) {
        self.fill = fill
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        toolTip = help
        setAccessibilityLabel(help)
        contentTintColor = .white
        if let title {
            let font = Design.Typography.emphasis.nsFont
            let text = NSMutableAttributedString()
            if let symbol, let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 8, weight: .bold).applying(.init(paletteColors: [.white]))) {
                let attachment = NSTextAttachment()
                attachment.image = glyph
                attachment.bounds = NSRect(x: 0, y: ((font.capHeight - glyph.size.height) / 2).rounded(), width: glyph.size.width, height: glyph.size.height)
                text.append(NSAttributedString(attachment: attachment))
                text.append(NSAttributedString(string: "  "))
            }
            text.append(NSAttributedString(string: title))
            text.addAttributes([.font: font, .foregroundColor: NSColor.white], range: NSRange(location: 0, length: text.length))
            attributedTitle = text
            imagePosition = .noImage
        } else {
            image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?.withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
            imagePosition = .imageOnly
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Design.ControlHeight.regular).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        let side = Design.ControlHeight.regular
        return NSSize(width: attributedTitle.length == 0 ? side : ceil(size.width) + Design.Space.md * 2, height: side)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = isHighlighted ? (fill.blended(withFraction: 0.18, of: .black) ?? fill) : fill
            layer?.backgroundColor = color.cgColor
        }
        layer?.cornerRadius = Design.IconButton.cornerRadius
        layer?.cornerCurve = .continuous
    }
}

/// Two-option switch drawn like a compact system segmented control, legible whether or not the bar is key.
final class BarSegmentedControl: NSControl {
    private let titles: [String]
    private let padding: CGFloat
    private let thumb = CALayer()
    private var labels: [NSTextField] = []
    private static let height = Design.ControlHeight.small
    private static let font = Design.Typography.labelEmphasis.nsFont

    var selectedIndex = 0 {
        didSet {
            guard selectedIndex != oldValue else { return }
            needsLayout = true
            layoutThumb(animated: true)
            setAccessibilityValue(titles[selectedIndex])
        }
    }

    init(titles: [String], help: String, padding: CGFloat = 22) {
        self.titles = titles
        self.padding = padding
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = help
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(help)
        setAccessibilityValue(titles[0])
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        layer?.cornerRadius = Design.Radius.sm
        layer?.cornerCurve = .continuous
        layer?.addSublayer(thumb)
        for title in titles {
            let label = NSTextField(labelWithString: title)
            label.font = Self.font
            label.alignment = .center
            addSubview(label)
            labels.append(label)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var segmentWidth: CGFloat {
        let widest = titles.map { ($0 as NSString).size(withAttributes: [.font: Self.font]).width }.max() ?? 30
        return ceil(widest) + padding
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: segmentWidth * CGFloat(titles.count) + 4, height: Self.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = min(titles.count - 1, max(0, Int((point.x - 2) / segmentWidth)))
        guard index != selectedIndex else { return }
        selectedIndex = index
        sendAction(action, to: target)
    }

    override func layout() {
        super.layout()
        for (index, label) in labels.enumerated() {
            let height = ceil(label.intrinsicContentSize.height)
            label.frame = NSRect(x: 2 + segmentWidth * CGFloat(index), y: ((bounds.height - height) / 2).rounded(), width: segmentWidth, height: height)
            label.textColor = index == selectedIndex ? .labelColor : .secondaryLabelColor
        }
        layoutThumb(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    private func layoutThumb(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.reduced)
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.1 : 0.07).cgColor
            thumb.frame = CGRect(x: 2 + segmentWidth * CGFloat(selectedIndex), y: 2, width: segmentWidth, height: bounds.height - 4)
            thumb.cornerRadius = Design.Radius.sm - 2
            thumb.cornerCurve = .continuous
            thumb.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.white).cgColor
            thumb.shadowColor = NSColor.black.cgColor
            thumb.shadowOpacity = dark ? 0 : 0.16
            thumb.shadowRadius = 1.5
            thumb.shadowOffset = CGSize(width: 0, height: -0.5)
        }
        CATransaction.commit()
    }
}
