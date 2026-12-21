import AppKit
import Stitching

/// The floating controls shown next to the scrolling area, in the same material, radius and
/// buttons as the recording bar: a live preview of the stitched image, a line of guidance when
/// there is something to say, and a bar with the length so far and the actions. A non-activating
/// panel, so the app being captured keeps focus while the person scrolls it.
final class ScrollCaptureHUD: NSPanel {
    enum Phase {
        case ready
        case capturing
        case autoScrolling
        case finishing
    }

    struct Message: Equatable {
        enum Tone {
            case guidance
            case warning
        }

        var text: String
        var tone = Tone.guidance
    }

    struct State: Equatable {
        var phase = Phase.ready
        var message: Message?
        var frames = 0
        var length = 0
        var limit = 1
        var axis: ScrollStitcher.Axis?
        var autoScrollAvailable = true
        /// The scrolling area in points, shown before capturing starts.
        var areaSize = CGSize.zero
    }

    static let width: CGFloat = 340
    private static let inset = Design.Bar.inset
    private static var innerWidth: CGFloat { width - inset * 2 }

    var onStart: (() -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    var onAutoScroll: (() -> Void)?

    private let stack = NSStackView()
    private let preview = StitchPreview()
    private let gauge = LengthGauge()
    private let messageIcon = NSImageView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let messageRow = NSStackView()
    private let helpStack = NSStackView()
    private let dot = NSView()
    private let spinner = NSProgressIndicator()
    private let readout = NSTextField(labelWithString: "")
    private let autoButton = BarButton(symbol: "arrow.down.circle", help: "Scroll the content for you until it ends", style: .toggle)
    private let cancelButton = BarButton(symbol: "xmark", help: "Cancel (Esc)")
    private let startButton = BarPrimaryButton(title: "Start", symbol: nil, fill: .controlAccentColor, help: "Start capturing (Return)")
    private let doneButton = BarPrimaryButton(title: "Done", symbol: "checkmark", fill: .controlAccentColor, help: "Stop and save (Return)")
    private var anchorTop: NSPoint?
    private var placementScreen: NSScreen?
    private var state = State()
    private var pulsing = false

    /// Pixels the preview is drawn across, so the stitcher can scale its preview to match.
    var previewPixelBreadth: Int { Int(Self.innerWidth * (screen?.backingScaleFactor ?? 2)) }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 120),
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
        build()
        apply(State())
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func build() {
        let background = BarBackground()
        Design.Floating.style(background, cornerRadius: Design.Radius.lg)
        contentView = background

        messageIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        messageIcon.contentTintColor = .systemOrange
        messageIcon.setContentHuggingPriority(.required, for: .horizontal)
        let textInset = Design.Space.md - Self.inset
        messageLabel.font = Design.Typography.label.nsFont
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.preferredMaxLayoutWidth = Self.innerWidth - textInset * 2 - 18
        messageRow.orientation = .horizontal
        messageRow.alignment = .firstBaseline
        messageRow.spacing = Design.Space.xs
        messageRow.edgeInsets = NSEdgeInsets(top: 2, left: textInset, bottom: 0, right: textInset)
        messageRow.addArrangedSubview(messageIcon)
        messageRow.addArrangedSubview(messageLabel)

        let helpText = NSTextField(labelWithString: "Auto-scroll needs Accessibility access.")
        helpText.font = Design.Typography.label.nsFont
        helpText.textColor = .secondaryLabelColor
        let openSettings = LinkButton(title: "Open Settings", target: self, action: #selector(openAccessibilitySettings))
        openSettings.toolTip = "System Settings › Privacy & Security › Accessibility"
        helpStack.orientation = .horizontal
        helpStack.alignment = .firstBaseline
        helpStack.spacing = Design.Space.xs
        helpStack.edgeInsets = NSEdgeInsets(top: 2, left: textInset, bottom: 0, right: textInset)
        helpStack.addArrangedSubview(helpText)
        helpStack.addArrangedSubview(openSettings)
        helpStack.isHidden = true

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        readout.font = Self.readoutFont(started: false)
        readout.lineBreakMode = .byClipping
        readout.setContentCompressionResistancePriority(.required, for: .horizontal)
        readout.setContentHuggingPriority(.required, for: .horizontal)
        let status = NSStackView(views: [dot, spinner, readout])
        status.spacing = Design.Space.sm
        status.edgeInsets = NSEdgeInsets(top: 0, left: textInset, bottom: 0, right: 0)
        status.setAccessibilityElement(true)
        status.setAccessibilityRole(.staticText)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            spinner.widthAnchor.constraint(equalToConstant: 14), spinner.heightAnchor.constraint(equalToConstant: 14),
        ])

        autoButton.label = "Auto-scroll"
        for (button, action) in [(autoButton, #selector(autoScrollPressed)), (cancelButton, #selector(cancelPressed))] {
            button.target = self
            button.action = action
        }
        for button in [startButton, doneButton] {
            button.target = self
            button.action = #selector(primaryPressed)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [status, spacer, autoButton, cancelButton, RecordingBarPanel.separator(), startButton, doneButton])
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = Design.Bar.itemSpacing
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.heightAnchor.constraint(equalToConstant: Design.ControlHeight.regular).isActive = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Design.Space.sm
        stack.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [preview, gauge, messageRow, helpStack, bar] as [NSView] {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: Self.innerWidth).isActive = true
        }
        stack.setCustomSpacing(6, after: preview)
        stack.setCustomSpacing(4, after: messageRow)
        stack.setCustomSpacing(4, after: helpStack)

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
    }

    func apply(_ next: State, preview image: CGImage? = nil) {
        let previous = state
        state = next
        let hasFrames = next.frames > 0
        if let image { preview.show(image, axis: next.axis ?? .vertical) }
        preview.isHidden = !hasFrames
        gauge.isHidden = !hasFrames || Double(next.length) < Double(next.limit) * 0.5
        gauge.update(fraction: Double(next.length) / Double(next.limit))

        messageRow.isHidden = next.message == nil
        if let message = next.message {
            messageLabel.stringValue = message.text
            messageIcon.isHidden = message.tone != .warning
            messageLabel.textColor = message.tone == .warning ? .labelColor : .secondaryLabelColor
        }
        if next.phase != .ready && next.phase != .capturing { helpStack.isHidden = true }

        let warning = next.message?.tone == .warning
        let finishing = next.phase == .finishing
        let started = next.phase != .ready
        readout.stringValue = switch next.phase {
        case .ready: "\(Int(next.areaSize.width)) × \(Int(next.areaSize.height))"
        case .finishing: "Stitching…"
        case .capturing, .autoScrolling: hasFrames ? Self.lengthText(next.length) : "Starting…"
        }
        readout.textColor = hasFrames || finishing ? .labelColor : .secondaryLabelColor
        readout.font = Self.readoutFont(started: started)
        readout.superview?.setAccessibilityLabel(hasFrames
            ? "\(Self.lengthText(next.length)), \(next.frames) \(next.frames == 1 ? "frame" : "frames")"
            : readout.stringValue)
        readout.toolTip = hasFrames ? "\(next.frames) \(next.frames == 1 ? "frame" : "frames") stitched" : nil
        dot.isHidden = !started || finishing
        spinner.isHidden = !finishing
        finishing ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = (warning ? NSColor.systemOrange : NSColor.systemRed).cgColor
        }
        setPulse(started && !finishing && !warning && hasFrames)

        startButton.isHidden = started
        doneButton.isHidden = !started
        doneButton.isEnabled = hasFrames && !finishing
        doneButton.alphaValue = doneButton.isEnabled ? 1 : 0.45
        cancelButton.isEnabled = !finishing
        autoButton.isHidden = finishing
        autoButton.isEnabled = next.length < next.limit
        autoButton.symbol = next.axis == .horizontal ? "arrow.right.circle" : "arrow.down.circle"
        autoButton.isOn = next.phase == .autoScrolling
        autoButton.toolTip = switch next.phase {
        case .autoScrolling: "Stop scrolling and carry on by hand"
        default: next.autoScrollAvailable ? "Scroll the content for you until it ends" : "Needs Accessibility access"
        }
        autoButton.setAccessibilityLabel(autoButton.toolTip)

        if next != previous || image != nil { resizeToFit() }
    }

    private static func readoutFont(started: Bool) -> NSFont {
        started ? Design.TextStyle(size: Design.Typography.emphasis.size, weight: .semibold, monospacedDigits: true).nsFont : barReadoutFont
    }

    private static func lengthText(_ pixels: Int) -> String {
        "\(pixels.formatted(.number)) px"
    }

    private func setPulse(_ on: Bool) {
        guard on != pulsing else { return }
        pulsing = on
        dot.layer?.removeAnimation(forKey: "pulse")
        guard on, !Motion.reduced else { return }
        // Once a second, like the recording indicator.
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.4
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.layer?.add(pulse, forKey: "pulse")
    }

    func showAccessibilityHelp() {
        helpStack.isHidden = false
        resizeToFit()
    }

    /// Puts the panel beside the area (right, then left), top-aligned, or inside it when neither side has room.
    func place(beside area: NSRect, on screen: NSScreen) {
        let size = stack.fittingSize
        let visible = screen.visibleFrame
        let gap: CGFloat = 12
        var x: CGFloat
        if area.maxX + gap + size.width <= visible.maxX - 8 {
            x = area.maxX + gap
        } else if area.minX - gap - size.width >= visible.minX + 8 {
            x = area.minX - gap - size.width
        } else {
            x = area.maxX - size.width - gap
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let top = min(area.maxY, visible.maxY - 8)
        placementScreen = screen
        anchorTop = NSPoint(x: x, y: top)
        resizeToFit()
    }

    func present(behind: Bool) {
        resizeToFit()
        if behind {
            orderBack(nil)
            return
        }
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.18
            animator().alphaValue = 1
        }
    }

    private func resizeToFit() {
        stack.layoutSubtreeIfNeeded()
        let size = NSSize(width: Self.width, height: ceil(stack.fittingSize.height))
        let top = anchorTop ?? NSPoint(x: frame.minX, y: frame.maxY)
        var origin = NSPoint(x: top.x, y: top.y - size.height)
        if let visible = (placementScreen ?? screen ?? NSScreen.main)?.visibleFrame, origin.y < visible.minY + 8 {
            origin.y = visible.minY + 8
        }
        let target = NSRect(origin: origin, size: size)
        guard target != frame else { return }
        setFrame(target, display: true)
        invalidateShadow()
    }

    @objc private func primaryPressed() {
        state.phase == .ready ? onStart?() : onDone?()
    }

    @objc private func cancelPressed() { onCancel?() }
    @objc private func autoScrollPressed() { onAutoScroll?() }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A text link that takes the first click, since the panel is rarely key.
private final class LinkButton: NSButton {
    convenience init(title: String, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Design.Typography.labelEmphasis.nsFont, .foregroundColor: NSColor.linkColor,
        ])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// The stitched image so far, filling the card across the scrolling direction. Short captures sit
/// at the leading edge and grow; long ones keep their newest pixels in view, fade out at the leading
/// edge, and glide as each frame lands.
private final class StitchPreview: NSView {
    private static let verticalHeight: CGFloat = 176
    private static let horizontalHeight: CGFloat = 112
    private static let fade: CGFloat = 12
    private static let fadeStart: CGFloat = 0.4

    private let clip = CALayer()
    private let content = CALayer()
    private let fadeMask = CAGradientLayer()
    private let border = CALayer()
    private var heightConstraint: NSLayoutConstraint?
    private var axis = ScrollStitcher.Axis.vertical
    private var shownLength: CGFloat = 0
    private var shownOrigin = CGPoint.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: Self.verticalHeight)
        heightConstraint?.isActive = true
        // Concentric with the panel: its radius less the inset.
        layer?.cornerRadius = Design.Radius.lg - Design.Bar.inset
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        clip.masksToBounds = true
        content.contentsGravity = .resize
        content.minificationFilter = .trilinear
        content.anchorPoint = .zero
        clip.addSublayer(content)
        layer?.addSublayer(clip)
        border.cornerRadius = Design.Radius.lg - Design.Bar.inset
        border.cornerCurve = .continuous
        layer?.addSublayer(border)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Preview of the capture so far")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { false }

    func show(_ image: CGImage, axis: ScrollStitcher.Axis) {
        let changedAxis = axis != self.axis
        self.axis = axis
        heightConstraint?.constant = axis == .horizontal ? Self.horizontalHeight : Self.verticalHeight
        superview?.layoutSubtreeIfNeeded()
        let box = bounds.size
        guard box.width > 0, box.height > 0, image.width > 0, image.height > 0 else { return }

        let size: CGSize
        if axis == .horizontal {
            size = CGSize(width: CGFloat(image.width) * box.height / CGFloat(image.height), height: box.height)
        } else {
            size = CGSize(width: box.width, height: CGFloat(image.height) * box.width / CGFloat(image.width))
        }
        let length = axis == .horizontal ? size.width : size.height
        let room = axis == .horizontal ? box.width : box.height
        let overflow = max(0, length - room)
        // Newest pixels sit at the bottom (or the right) once the capture is longer than the card.
        let origin = axis == .horizontal
            ? CGPoint(x: -overflow, y: 0)
            : CGPoint(x: 0, y: overflow > 0 ? 0 : box.height - size.height)
        // Where the new image sits with the pixels already shown left exactly where they were.
        let start = axis == .horizontal
            ? CGPoint(x: shownOrigin.x, y: 0)
            : CGPoint(x: 0, y: shownOrigin.y + shownLength - length)
        let glides = overflow > 0 && shownLength > 0 && !changedAxis && length > shownLength && !Motion.reduced
        shownLength = length
        shownOrigin = origin

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.contents = image
        content.bounds = CGRect(origin: .zero, size: size)
        content.position = glides ? start : origin
        updateMask(overflowing: overflow > 0)
        CATransaction.commit()

        if content.position != origin {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.28)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1))
            content.position = origin
            CATransaction.commit()
        }
    }

    private func updateMask(overflowing: Bool) {
        guard overflowing else {
            clip.mask = nil
            return
        }
        fadeMask.frame = bounds
        let fraction = NSNumber(value: Double(Self.fade / (axis == .horizontal ? bounds.width : bounds.height)))
        fadeMask.colors = [NSColor.black.withAlphaComponent(Self.fadeStart).cgColor, NSColor.black.cgColor]
        fadeMask.locations = [0, fraction]
        if axis == .horizontal {
            fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        } else {
            fadeMask.startPoint = CGPoint(x: 0.5, y: 1)
            fadeMask.endPoint = CGPoint(x: 0.5, y: 0)
        }
        clip.mask = fadeMask
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = bounds
        border.frame = bounds
        fadeMask.frame = bounds
        CATransaction.commit()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.06 : 0.04).cgColor
        border.borderWidth = Design.Floating.hairlineWidth
        border.borderColor = Design.Floating.hairlineColor(for: effectiveAppearance).cgColor
    }
}

/// How close the capture is to its length limit. It only appears past half way, and turns amber near the end.
private final class LengthGauge: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private var fraction = 0.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 4).isActive = true
        for bar in [track, fill] {
            bar.cornerRadius = 2
            layer?.addSublayer(bar)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Length limit")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(fraction: Double) {
        self.fraction = min(1, max(0, fraction))
        setAccessibilityValue("\(Int((self.fraction * 100).rounded())) percent")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.reduced ? 0 : 0.25)
        track.frame = bounds
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            fill.backgroundColor = (fraction >= ScrollCaptureController.warningFraction ? NSColor.systemOrange : NSColor.controlAccentColor).cgColor
        }
        CATransaction.commit()
    }
}
