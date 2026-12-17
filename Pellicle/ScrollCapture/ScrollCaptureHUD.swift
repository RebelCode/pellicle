import AppKit

/// The floating controls shown next to the scrolling area. A non-activating panel that never
/// becomes key, so the app being captured keeps focus while the person scrolls it.
final class ScrollCaptureHUD: NSPanel {
    enum Phase {
        case ready
        case capturing
        case autoScrolling
        case finishing
    }

    static let contentWidth: CGFloat = 224
    private static let inset: CGFloat = 14

    var onStart: (() -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    var onAutoScroll: (() -> Void)?

    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let counterLabel = NSTextField(labelWithString: "")
    private let preview = StitchPreviewView()
    private let helpStack = NSStackView()
    private let autoButton = HUDButton(title: "Auto-scroll", symbol: "arrow.down.to.line")
    private let cancelButton = HUDButton(title: "Cancel", symbol: nil)
    private let primaryButton = ProminentButton(title: "Start")
    private let stack = NSStackView()
    private var anchorTop: NSPoint?
    private var phase = Phase.ready
    private var placementScreen: NSScreen?

    var previewPixelWidth: Int { Int(Self.contentWidth * (screen?.backingScaleFactor ?? 2)) }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth + Self.inset * 2, height: 200),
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
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func build() {
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow
        background.maskImage = Self.roundedMask(radius: 14)
        contentView = background

        let icon = NSImageView(image: NSImage(systemSymbolName: "scroll", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
        icon.contentTintColor = .controlAccentColor
        let title = NSTextField(labelWithString: "Scrolling Capture")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let header = NSStackView(views: [icon, title])
        header.spacing = 7

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = Self.contentWidth

        counterLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        counterLabel.textColor = .secondaryLabelColor

        let helpText = NSTextField(wrappingLabelWithString:
            "Auto-scroll needs Accessibility access so Pellicle can scroll the content for you. Turn on Pellicle in System Settings › Privacy & Security › Accessibility.")
        helpText.font = .systemFont(ofSize: 11)
        helpText.textColor = .secondaryLabelColor
        helpText.preferredMaxLayoutWidth = Self.contentWidth
        let openSettings = NSButton(title: "Open Accessibility Settings", target: self, action: #selector(openAccessibilitySettings))
        openSettings.isBordered = false
        openSettings.contentTintColor = .linkColor
        openSettings.attributedTitle = NSAttributedString(string: "Open Accessibility Settings", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.linkColor,
        ])
        helpStack.orientation = .vertical
        helpStack.alignment = .leading
        helpStack.spacing = 4
        helpStack.addArrangedSubview(helpText)
        helpStack.addArrangedSubview(openSettings)
        helpStack.isHidden = true

        autoButton.target = self
        autoButton.action = #selector(autoScrollPressed)
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        primaryButton.target = self
        primaryButton.action = #selector(primaryPressed)

        let actions = NSStackView(views: [cancelButton, primaryButton])
        actions.distribution = .fillEqually
        actions.spacing = 8
        primaryButton.heightAnchor.constraint(equalTo: cancelButton.heightAnchor).isActive = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [header, statusLabel, preview, counterLabel, helpStack, autoButton, actions] as [NSView] {
            stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(6, after: header)
        stack.setCustomSpacing(6, after: preview)
        for view in [statusLabel, preview, helpStack, autoButton, actions] as [NSView] {
            view.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        }
        preview.heightAnchor.constraint(equalToConstant: 168).isActive = true

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
    }

    func update(phase: Phase, status: String, frames: Int, height: Int, preview image: CGImage?, autoScrollAvailable: Bool) {
        self.phase = phase
        statusLabel.stringValue = status
        let hasFrames = frames > 0
        preview.image = image
        preview.isHidden = !hasFrames
        counterLabel.isHidden = !hasFrames
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let pixels = formatter.string(from: NSNumber(value: height)) ?? "\(height)"
        counterLabel.stringValue = "\(frames) \(frames == 1 ? "frame" : "frames") · \(pixels) px"

        switch phase {
        case .ready:
            primaryButton.title = "Start"
            primaryButton.isEnabled = true
            autoButton.isHidden = false
            autoButton.isEnabled = true
        case .capturing:
            primaryButton.title = "Done"
            primaryButton.isEnabled = hasFrames
            autoButton.isHidden = false
            autoButton.isEnabled = true
        case .autoScrolling:
            primaryButton.title = "Done"
            primaryButton.isEnabled = hasFrames
            autoButton.isHidden = true
        case .finishing:
            primaryButton.title = "Done"
            primaryButton.isEnabled = false
            cancelButton.isEnabled = false
            autoButton.isHidden = true
        }
        autoButton.toolTip = autoScrollAvailable
            ? "Scroll the content automatically until it stops changing"
            : "Needs Accessibility access"
        if phase != .ready && phase != .capturing { helpStack.isHidden = true }
        resizeToFit()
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

    private func resizeToFit() {
        stack.layoutSubtreeIfNeeded()
        let size = stack.fittingSize
        let top = anchorTop ?? NSPoint(x: frame.minX, y: frame.maxY)
        var origin = NSPoint(x: top.x, y: top.y - size.height)
        if let visible = (placementScreen ?? screen ?? NSScreen.main)?.visibleFrame, origin.y < visible.minY + 8 {
            origin.y = visible.minY + 8
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        invalidateShadow()
    }

    @objc private func primaryPressed() {
        phase == .ready ? onStart?() : onDone?()
    }

    @objc private func cancelPressed() { onCancel?() }
    @objc private func autoScrollPressed() { onAutoScroll?() }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A push button that reacts to the first click, since the panel never becomes key.
private final class HUDButton: NSButton {
    init(title: String, symbol: String?) {
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        controlSize = .regular
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            self.image = image.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            imagePosition = .imageLeading
            imageHugsTitle = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The accent-filled main action. A regular default button loses its tint in a panel that is
/// never key, so this one draws its own fill.
private final class ProminentButton: NSButton {
    init(title: String) {
        super.init(frame: .zero)
        setButtonType(.momentaryPushIn)
        isBordered = false
        wantsLayer = true
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var title: String {
        didSet { updateTitle() }
    }

    override var isEnabled: Bool {
        didSet {
            updateTitle()
            needsDisplay = true
        }
    }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override var wantsUpdateLayer: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            var fill = NSColor.controlAccentColor
            if isHighlighted { fill = fill.blended(withFraction: 0.2, of: .black) ?? fill }
            if !isEnabled { fill = fill.withAlphaComponent(0.45) }
            layer?.backgroundColor = fill.cgColor
        }
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
    }

    private func updateTitle() {
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.7),
        ])
    }
}

/// Shows the stitched result so far, scaled to the panel width and pinned to its newest rows.
private final class StitchPreviewView: NSView {
    var image: CGImage? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.12).setFill()
        shape.fill()

        if let image, image.width > 0, let context = NSGraphicsContext.current?.cgContext {
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            let inner = bounds.insetBy(dx: 6, dy: 6)
            let scale = inner.width / CGFloat(image.width)
            let height = CGFloat(image.height) * scale
            let fits = height <= inner.height
            let drawRect = NSRect(x: inner.minX, y: fits ? inner.maxY - height : inner.minY, width: inner.width, height: height)
            context.interpolationQuality = .high
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.draw(image, in: drawRect)
            if !fits {
                context.setBlendMode(.destinationOut)
                let fade = NSGradient(starting: .black, ending: .clear)
                fade?.draw(in: NSRect(x: bounds.minX, y: bounds.maxY - 32, width: bounds.width, height: 32), angle: -90)
            }
            context.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
        }

        NSColor.separatorColor.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }
}
