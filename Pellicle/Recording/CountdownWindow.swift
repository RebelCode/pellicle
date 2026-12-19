import AppKit
import KeyboardShortcuts

/// 3-2-1 centred on the area about to be recorded or captured, with an accent arc that runs down over the whole
/// countdown. One dial for recordings and the self-timer: Esc or a click cancels either, and a recording's arc turns
/// red for its last second.
final class CountdownWindow: NSPanel {
    enum Kind {
        case recording
        case screenshot
    }

    private static let dial: CGFloat = 100
    private static let ringInset: CGFloat = 6
    private static let hintHeight = Design.ControlHeight.mini

    private let label = NSTextField(labelWithString: "")
    private let ring = CAShapeLayer()
    private let dialView = NSVisualEffectView()
    private var started = false
    private let kind: Kind
    /// Esc held as a hotkey while the dial shows, since the self-timer hands focus back to the app being captured.
    private var escape: Task<Void, Never>?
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
        let ringRect = CGRect(x: 0, y: 0, width: Self.dial, height: Self.dial).insetBy(dx: Self.ringInset, dy: Self.ringInset)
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
            ring.strokeColor = NSColor.controlAccentColor.cgColor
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
        let hintLabel = NSTextField(labelWithString: "Esc or click to cancel")
        hintLabel.font = Design.Typography.caption.nsFont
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

    override func orderOut(_ sender: Any?) {
        escape?.cancel()
        escape = nil
        super.orderOut(sender)
    }

    private func holdEscape() {
        guard !QuietMode.isOn, escape == nil else { return }
        escape = Task { [weak self] in
            for await _ in KeyboardShortcuts.events(.keyDown, for: KeyboardShortcuts.Shortcut(.escape)) {
                self?.onCancel?()
            }
        }
    }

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
        if kind == .recording && number == 1 {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                ring.strokeColor = NSColor.systemRed.cgColor
            }
        }
        label.setAccessibilityLabel(kind == .recording ? "Recording starts in \(number)" : "Screenshot in \(number)")
        NSAccessibility.post(element: label, notification: .valueChanged)
        if !started {
            started = true
            alphaValue = 0
            orderFrontRegardless()
            if NSApp.isActive { makeKey() }
            holdEscape()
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
