import AppKit

/// 3-2-1 centred on the area about to be recorded or captured, with a ring that runs down over the whole countdown.
final class CountdownWindow: NSPanel {
    enum Kind {
        case recording
        /// The self-timer: Pellicle has handed focus back, so the hint offers a click instead of Esc.
        case screenshot
    }

    private static let dial: CGFloat = 112
    private static let hintHeight = Design.ControlHeight.mini

    private let label = NSTextField(labelWithString: "")
    private let ring = CAShapeLayer()
    private let dialView = NSVisualEffectView()
    private var started = false
    private let kind: Kind
    var onCancel: (() -> Void)?
    var onSkip: (() -> Void)?

    init(globalRect: CGRect, kind: Kind = .recording) {
        self.kind = kind
        let area = Displays.appKitRect(fromGlobal: globalRect)
        let width: CGFloat = 132
        let gap = Design.Space.md
        let height = Self.dial + gap + Self.hintHeight
        let frame = NSRect(x: (area.midX - width / 2).rounded(), y: (area.midY - Self.dial / 2 - gap - Self.hintHeight).rounded(), width: width, height: height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        dialView.frame = NSRect(x: (width - Self.dial) / 2, y: height - Self.dial, width: Self.dial, height: Self.dial)
        Design.Floating.style(dialView, cornerRadius: Self.dial / 2)
        root.addSubview(dialView)

        let track = CAShapeLayer()
        let ringRect = CGRect(x: 0, y: 0, width: Self.dial, height: Self.dial).insetBy(dx: 7, dy: 7)
        track.path = CGPath(ellipseIn: ringRect, transform: nil)
        track.fillColor = nil
        track.lineWidth = 3
        ring.path = Self.clockwiseCircle(in: ringRect)
        ring.fillColor = nil
        ring.lineWidth = 3
        ring.lineCap = .round
        dialView.layer?.addSublayer(track)
        dialView.layer?.addSublayer(ring)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
            ring.strokeColor = (kind == .recording ? NSColor.systemRed : NSColor.controlAccentColor).cgColor
        }

        // Rounded, with tabular digits so a 1 sits where the 3 did.
        let base = NSFont.monospacedDigitSystemFont(ofSize: 54, weight: .semibold)
        label.font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 54) } ?? base
        label.textColor = .labelColor
        label.alignment = .center
        label.wantsLayer = true
        let lineHeight = ceil(label.font!.ascender - label.font!.descender)
        label.frame = NSRect(x: 0, y: ((Self.dial - lineHeight) / 2).rounded() + 1, width: Self.dial, height: lineHeight)
        dialView.addSubview(label)

        let hint = NSVisualEffectView(frame: .zero)
        Design.Floating.style(hint, cornerRadius: Design.Radius.capsule(height: Self.hintHeight))
        let hintLabel = NSTextField(labelWithString: kind == .recording ? "Esc to cancel" : "Click to cancel")
        hintLabel.font = .systemFont(ofSize: Design.Typography.caption.size, weight: Design.Typography.caption.weight.appKit)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.sizeToFit()
        let hintPadding = Design.Space.md - 2
        let hintWidth = ceil(hintLabel.frame.width) + hintPadding * 2
        hint.frame = NSRect(x: ((width - hintWidth) / 2).rounded(), y: 0, width: hintWidth, height: Self.hintHeight)
        hintLabel.frame.origin = NSPoint(x: hintPadding, y: ((Self.hintHeight - hintLabel.frame.height) / 2).rounded())
        hint.addSubview(hintLabel)
        root.addSubview(hint)
        contentView = root
        setAccessibilityLabel(kind == .recording ? "Recording countdown" : "Self-timer")
    }

    private static func clockwiseCircle(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        return path
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76, 49: onSkip?()
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        onCancel?()
    }

    /// Shows one number; the first call also starts the ring running down over `total` seconds.
    func show(_ number: Int, of total: Int) {
        label.stringValue = String(number)
        label.setAccessibilityLabel(kind == .recording ? "Recording starts in \(number)" : "Screenshot in \(number)")
        NSAccessibility.post(element: label, notification: .valueChanged)
        if !started {
            started = true
            alphaValue = 0
            orderFrontRegardless()
            if NSApp.isActive { makeKey() }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.reduced ? 0 : 0.18
                animator().alphaValue = 1
            }
            let run = CABasicAnimation(keyPath: "strokeEnd")
            run.fromValue = CGFloat(number) / CGFloat(max(total, 1))
            run.toValue = 0
            run.duration = Double(number)
            run.fillMode = .forwards
            run.isRemovedOnCompletion = false
            ring.strokeEnd = 0
            ring.add(run, forKey: "run")
        }
        guard !Motion.reduced, let layer = label.layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: label.frame.midX, y: label.frame.midY)
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 1.08
        pop.toValue = 1
        pop.duration = 0.18
        pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(pop, forKey: "tick")
    }

    #if DEBUG
    func debugFreeze() {
        let now = ring.convertTime(CACurrentMediaTime(), from: nil)
        ring.speed = 0
        ring.timeOffset = now
    }
    #endif
}
