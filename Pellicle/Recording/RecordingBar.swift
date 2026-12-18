import AppKit

/// Shared look for the floating bars around a recording: the setup bar before it starts and the
/// controls bar while it runs. Non-activating panels, so the app being recorded keeps focus.
class RecordingBarPanel: NSPanel {
    static let height: CGFloat = 44
    private static let gap: CGFloat = 12

    let stack = NSStackView()
    private var area: NSRect = .zero
    private var placedOrigin: NSPoint?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: Self.height),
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
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        contentView = background

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.heightAnchor.constraint(equalToConstant: Self.height),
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
        let size = NSSize(width: ceil(stack.fittingSize.width), height: Self.height)
        let screen = Displays.screen(mostlyContaining: area) ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var origin: NSPoint
        if isVisible, placedOrigin != nil {
            origin = NSPoint(x: frame.midX - size.width / 2, y: frame.minY)
        } else {
            origin = NSPoint(x: area.midX - size.width / 2, y: area.minY - Self.gap - size.height)
            if origin.y < visible.minY + 8 {
                origin.y = area.maxY + Self.gap
                if origin.y + size.height > visible.maxY - 8 {
                    origin.y = max(area.minY, visible.minY) + 20
                }
            }
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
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

    static func separator() -> NSView {
        let line = NSBox()
        line.boxType = .custom
        line.borderWidth = 0
        line.fillColor = .separatorColor
        line.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: 13),
            holder.heightAnchor.constraint(equalToConstant: 20),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 20),
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        ])
        return holder
    }
}

/// Draws a hairline that keeps the bar's edge crisp on backgrounds close to its own colour.
private final class BarBackground: NSVisualEffectView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.borderWidth = 1
        layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)).cgColor
    }
}

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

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

    private var isHovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(symbol: String, help: String, style: Style = .plain) {
        self.symbol = symbol
        self.style = style
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        toolTip = help
        setAccessibilityLabel(help)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 32).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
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
        var size = super.intrinsicContentSize
        size.height = 32
        size.width = label == nil && !showsChevron ? 32 : ceil(size.width) + (label == nil ? 14 : 20)
        return size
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
            } else if isHighlighted && isEnabled {
                fill = NSColor.labelColor.withAlphaComponent(0.16)
            } else if isHovered && isEnabled {
                fill = NSColor.labelColor.withAlphaComponent(0.08)
            }
            layer?.backgroundColor = fill.cgColor
        }
        layer?.cornerRadius = 8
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
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        contentTintColor = tint
        let text = NSMutableAttributedString()
        if let label {
            text.append(NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: tint,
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

    init(title: String?, symbol: String, fill: NSColor, help: String) {
        self.fill = fill
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        toolTip = help
        setAccessibilityLabel(help)
        contentTintColor = .white
        if let title {
            let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let text = NSMutableAttributedString()
            if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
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
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
            imagePosition = .imageOnly
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: attributedTitle.length == 0 ? 32 : ceil(size.width) + 26, height: 32)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = isHighlighted ? (fill.blended(withFraction: 0.18, of: .black) ?? fill) : fill
            layer?.backgroundColor = color.cgColor
        }
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
    }
}

/// Two-option switch drawn like a compact system segmented control, legible whether or not the bar is key.
final class BarSegmentedControl: NSControl {
    private let titles: [String]
    private let thumb = CALayer()
    private var labels: [NSTextField] = []
    private static let height: CGFloat = 26
    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)

    var selectedIndex = 0 {
        didSet {
            guard selectedIndex != oldValue else { return }
            needsLayout = true
            layoutThumb(animated: true)
            setAccessibilityValue(titles[selectedIndex])
        }
    }

    init(titles: [String], help: String) {
        self.titles = titles
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = help
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(help)
        setAccessibilityValue(titles[0])
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        layer?.cornerRadius = 8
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
        return ceil(widest) + 22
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
            thumb.cornerRadius = 6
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
