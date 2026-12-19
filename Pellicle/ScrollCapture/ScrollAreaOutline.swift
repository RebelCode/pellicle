import AppKit

/// Marks the scrolling area, drawn like the recording frame: before capturing it dims the rest of
/// the screen behind a fine white edge; while capturing it is a solid outline just outside the area,
/// amber when something needs attention. It ignores the mouse, so scrolling passes straight through,
/// and it belongs to Pellicle, so it is never in the captured frames.
final class ScrollAreaOutline: NSPanel {
    enum Style {
        case ready
        case capturing
        case warning
    }

    private let dim = CAShapeLayer()
    private let halo = CAShapeLayer()
    private let edge = CAShapeLayer()
    private var area: NSRect = .zero
    private(set) var style = Style.ready

    init(around globalArea: CGRect) {
        let appKitArea = Displays.appKitRect(fromGlobal: globalArea)
        let screen = Displays.screen(mostlyContaining: appKitArea) ?? NSScreen.main ?? NSScreen.screens[0]
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        for layer in [dim, halo, edge] {
            layer.frame = view.bounds
            layer.contentsScale = screen.backingScaleFactor
            view.layer?.addSublayer(layer)
        }
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.3).cgColor
        halo.fillColor = nil
        halo.strokeColor = NSColor.black.withAlphaComponent(0.22).cgColor
        halo.lineWidth = 1
        edge.fillColor = nil
        contentView = view
        area = convertFromScreen(appKitArea).integral
        apply(.ready, animated: false)
    }

    override var canBecomeKey: Bool { false }

    func apply(_ style: Style, animated: Bool = true) {
        guard style != self.style || edge.path == nil else { return }
        self.style = style
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.reduced)
        CATransaction.setAnimationDuration(0.25)
        dim.opacity = style == .ready ? 1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            edge.strokeColor = switch style {
            case .ready: NSColor.white.withAlphaComponent(0.9).cgColor
            case .capturing: NSColor.controlAccentColor.cgColor
            case .warning: NSColor.systemOrange.cgColor
            }
        }
        updatePaths()
        CATransaction.commit()
    }

    /// The edge sits fully outside the area so it can't bleed into the edge pixels of the frames.
    private func updatePaths() {
        guard let bounds = contentView?.bounds else { return }
        let width: CGFloat = style == .ready ? 1 : 1.5
        edge.lineWidth = width
        edge.path = CGPath(rect: area.insetBy(dx: -width / 2, dy: -width / 2), transform: nil)
        halo.path = CGPath(rect: area.insetBy(dx: -width - 0.5, dy: -width - 0.5), transform: nil)
        let hole = CGMutablePath()
        hole.addRect(bounds)
        hole.addRect(area)
        dim.path = hole
    }
}
