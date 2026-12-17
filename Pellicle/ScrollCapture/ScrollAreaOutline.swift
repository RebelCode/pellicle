import AppKit

/// A thin outline drawn just outside the scrolling area. It ignores the mouse, so scrolling
/// passes straight through to the content, and it is never in the captured frames.
final class ScrollAreaOutline: NSPanel {
    private static let margin: CGFloat = 4

    init(around area: NSRect) {
        let frame = area.insetBy(dx: -Self.margin, dy: -Self.margin)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(frame, display: false)
        contentView = OutlineView(frame: NSRect(origin: .zero, size: frame.size), margin: Self.margin)
    }

    override var canBecomeKey: Bool { false }
}

private final class OutlineView: NSView {
    private let margin: CGFloat

    init(frame: NSRect, margin: CGFloat) {
        self.margin = margin
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        let ring = bounds.insetBy(dx: margin / 2, dy: margin / 2)
        let halo = NSBezierPath(roundedRect: ring, xRadius: 4, yRadius: 4)
        halo.lineWidth = 3.5
        NSColor(white: 0, alpha: 0.28).setStroke()
        halo.stroke()
        let line = NSBezierPath(roundedRect: ring, xRadius: 4, yRadius: 4)
        line.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        line.stroke()
    }
}
