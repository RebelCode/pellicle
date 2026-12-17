import AppKit

/// Click-through window over the recorded area that draws a ring wherever the mouse goes down.
/// Unlike the dashed border it stays in the recording.
final class ClickHighlightWindow: NSWindow {
    private static let ringSize: CGFloat = 56
    private static let duration: CFTimeInterval = 0.4

    private var monitor: Any?

    init(globalRect: CGRect) {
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
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pulse(atScreen: NSEvent.mouseLocation) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        orderOut(nil)
    }

    func pulse(atScreen point: NSPoint) {
        guard let layer = contentView?.layer else { return }
        let local = convertPoint(fromScreen: point)
        guard layer.bounds.contains(local) else { return }

        let accent = NSColor.controlAccentColor
        let ring = CAShapeLayer()
        ring.bounds = CGRect(origin: .zero, size: CGSize(width: Self.ringSize, height: Self.ringSize))
        ring.position = local
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 2, dy: 2), transform: nil)
        ring.fillColor = accent.withAlphaComponent(0.25).cgColor
        ring.strokeColor = accent.withAlphaComponent(0.75).cgColor
        ring.lineWidth = 3
        ring.opacity = 0

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.3
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = Self.duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        layer.addSublayer(ring)
        ring.add(group, forKey: "pulse")
        CATransaction.commit()
    }
}
