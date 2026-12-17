import AppKit

/// Dashed outline around the area being recorded. It belongs to Pellicle, so the recording never contains it.
final class RecordingBorderWindow: NSWindow {
    private static let outset: CGFloat = 3

    init(globalRect: CGRect) {
        let rect = Displays.appKitRect(fromGlobal: globalRect).insetBy(dx: -Self.outset, dy: -Self.outset)
        super.init(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        let outline = CAShapeLayer()
        outline.frame = view.bounds
        outline.path = CGPath(rect: view.bounds.insetBy(dx: Self.outset - 0.5, dy: Self.outset - 0.5), transform: nil)
        outline.fillColor = nil
        outline.strokeColor = NSColor.systemRed.cgColor
        outline.lineWidth = 1.5
        outline.lineDashPattern = [7, 5]
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = 12
        march.duration = 0.6
        march.repeatCount = .infinity
        outline.add(march, forKey: "march")
        view.layer?.addSublayer(outline)
        contentView = view
    }

    func show() {
        orderFrontRegardless()
    }
}
