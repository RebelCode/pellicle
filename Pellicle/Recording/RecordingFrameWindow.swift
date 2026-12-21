import AppKit

/// Marks the area being recorded. Before recording it dims the rest of the screen, and again while paused
/// unless that's turned off; while recording it draws a thin outline just outside the area. It belongs to Pellicle, so the recording never contains it.
final class RecordingFrameWindow: NSWindow {
    enum Style {
        case setup
        case recording
        case paused
    }

    private let dim = CAShapeLayer()
    private let halo = CAShapeLayer()
    private let outline = CAShapeLayer()
    private var areaRect: NSRect = .zero
    private(set) var style: Style = .setup

    init(globalRect: CGRect) {
        let area = Displays.appKitRect(fromGlobal: globalRect)
        let screen = Displays.screen(mostlyContaining: area) ?? NSScreen.main ?? NSScreen.screens[0]
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        for layer in [dim, halo, outline] {
            layer.frame = view.bounds
            layer.contentsScale = screen.backingScaleFactor
            view.layer?.addSublayer(layer)
        }
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.3).cgColor
        halo.fillColor = nil
        halo.strokeColor = NSColor.black.withAlphaComponent(0.22).cgColor
        halo.lineWidth = 1
        outline.fillColor = nil
        contentView = view
        setArea(globalRect)
        apply(.setup, animated: false)
    }

    func setArea(_ globalRect: CGRect) {
        areaRect = convertFromScreen(Displays.appKitRect(fromGlobal: globalRect)).integral
        updatePaths()
    }

    func show() {
        orderFrontRegardless()
    }

    func apply(_ style: Style, animated: Bool = true) {
        self.style = style
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.reduced)
        CATransaction.setAnimationDuration(0.25)
        dim.opacity = Self.dims(style) ? 1 : 0
        switch style {
        case .setup:
            outline.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
            outline.lineDashPattern = nil
        case .recording:
            outline.strokeColor = NSColor.systemRed.cgColor
            outline.lineDashPattern = nil
        case .paused:
            outline.strokeColor = NSColor.systemOrange.cgColor
            outline.lineDashPattern = [6, 4]
        }
        outline.lineWidth = Self.lineWidth(style)
        updatePaths()
        CATransaction.commit()
    }

    /// The outline sits fully outside the area so it can't bleed into the edge pixels of the recording.
    private func updatePaths() {
        guard let bounds = contentView?.bounds else { return }
        let width = Self.lineWidth(style)
        let stroke = areaRect.insetBy(dx: -width / 2, dy: -width / 2)
        outline.path = CGPath(rect: stroke, transform: nil)
        halo.path = CGPath(rect: areaRect.insetBy(dx: -width - 0.5, dy: -width - 0.5), transform: nil)
        let hole = CGMutablePath()
        hole.addRect(bounds)
        hole.addRect(areaRect)
        dim.path = hole
    }

    static func dims(_ style: Style) -> Bool {
        switch style {
        case .setup: true
        case .recording: false
        case .paused: SettingsStore.shared.recordingDimWhilePaused
        }
    }

    #if DEBUG
    var debugDimOpacity: Float { dim.opacity }
    #endif

    /// A fine white edge while choosing; a firmer coloured frame once recording, still thin enough to read as a frame.
    private static func lineWidth(_ style: Style) -> CGFloat {
        style == .setup ? 1 : 1.5
    }
}
