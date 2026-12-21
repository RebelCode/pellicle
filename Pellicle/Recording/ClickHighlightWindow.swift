import AppKit
import Recording

/// Click-through window over the recorded area that marks wherever the mouse goes down, in the style picked in
/// Settings. Unlike the dashed border it stays in the recording.
final class ClickHighlightWindow: NSWindow {
    private let style: ClickHighlightStyle
    private var monitor: Any?
    /// Still clicks waiting for their button to come up, newest last.
    private var held: [ClickHighlightMark.Held] = []

    init(globalRect: CGRect, style: ClickHighlightStyle = SettingsStore.shared.recordingClickStyle) {
        self.style = style
        super.init(contentRect: Displays.appKitRect(fromGlobal: globalRect), styleMask: .borderless, backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        contentView = view
    }

    func start() {
        orderFrontRegardless()
        let events: NSEvent.EventTypeMask = style.animated ? [.leftMouseDown, .rightMouseDown] : [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            let isDown = event.type == .leftMouseDown || event.type == .rightMouseDown
            MainActor.assumeIsolated {
                if isDown { self?.pulse(atScreen: NSEvent.mouseLocation) } else { self?.releaseHeld() }
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        held.forEach { $0.mark.removeFromSuperlayer() }
        held = []
        orderOut(nil)
    }

    /// Marks a click at a screen point. A still click stays until releaseHeld, or holdFor seconds when given.
    func pulse(atScreen point: NSPoint, holdFor seconds: Double? = nil) {
        guard let layer = contentView?.layer else { return }
        let local = convertPoint(fromScreen: point)
        guard layer.bounds.contains(local) else { return }
        guard let mark = ClickHighlightMark.add(to: layer, at: local, style: style) else { return }
        if let seconds {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                ClickHighlightMark.release(mark)
            }
        } else {
            held.append(mark)
        }
        // A held mark whose button-up never arrives (the monitor misses events outside the area) can't linger.
        if held.count > 4 { ClickHighlightMark.release(held.removeFirst()) }
    }

    private func releaseHeld() {
        let marks = held
        held = []
        marks.forEach(ClickHighlightMark.release)
    }
}

/// Draws one click: the recording window and the Settings preview share it, so the preview shows what gets recorded.
enum ClickHighlightMark {
    struct Held {
        let mark: CAShapeLayer
        let shownAt: CFTimeInterval
    }

    static func color(for style: ClickHighlightStyle) -> NSColor {
        guard let rgb = style.tint.rgb else { return .controlAccentColor }
        return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    /// Adds the mark centred on point. Animated marks grow, fade and remove themselves and return nil; a still mark
    /// is returned so its caller can release it when the button comes up.
    @discardableResult
    static func add(to layer: CALayer, at point: CGPoint, style: ClickHighlightStyle) -> Held? {
        let color = resolved(color(for: style), in: layer)
        let diameter = style.diameter
        let mark = CAShapeLayer()
        mark.bounds = CGRect(origin: .zero, size: CGSize(width: diameter, height: diameter))
        mark.position = point
        let inset = max(style.lineWidth / 2, 0.5)
        mark.path = CGPath(ellipseIn: mark.bounds.insetBy(dx: inset, dy: inset), transform: nil)
        mark.fillColor = color.withAlphaComponent(style.fillOpacity).cgColor
        mark.strokeColor = style.strokeOpacity > 0 ? color.withAlphaComponent(style.strokeOpacity).cgColor : nil
        mark.lineWidth = style.lineWidth
        mark.contentsScale = layer.contentsScale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard style.animated else {
            layer.addSublayer(mark)
            CATransaction.commit()
            return Held(mark: mark, shownAt: CACurrentMediaTime())
        }
        mark.opacity = 0
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = style.startScale
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = ClickHighlightStyle.pulseDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.setCompletionBlock { mark.removeFromSuperlayer() }
        layer.addSublayer(mark)
        mark.add(group, forKey: "pulse")
        CATransaction.commit()
        return nil
    }

    /// Fades a still mark out, after it has shown for the minimum hold.
    static func release(_ held: Held) {
        let shown = CACurrentMediaTime() - held.shownAt
        let wait = max(0, ClickHighlightStyle.minimumHold - shown)
        Task { @MainActor in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            CATransaction.begin()
            CATransaction.setAnimationDuration(ClickHighlightStyle.releaseDuration)
            CATransaction.setCompletionBlock { held.mark.removeFromSuperlayer() }
            held.mark.opacity = 0
            CATransaction.commit()
        }
    }

    /// The accent colour is dynamic: resolve it in the layer's appearance before taking a CGColor.
    private static func resolved(_ color: NSColor, in layer: CALayer) -> NSColor {
        var result = color
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB) ?? color
        }
        return result
    }
}
