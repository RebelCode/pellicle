import AppKit
import MotionTrack
import Trimming

/// The lane under the filmstrip that holds the zooms. Click an empty stretch to add one, drag one to move it,
/// drag its ends to resize it, and right-click it to change how far it zooms in or to remove it.
final class ZoomLaneView: NSView {
    static let height: CGFloat = 24

    private enum Edge {
        case start, end
    }

    private enum Target: Equatable {
        case body(UUID)
        case edge(UUID, Edge)
        case empty(Double)
    }

    private struct Drag {
        var id: UUID
        var edge: Edge?
        var downTime: Double
        var original: ZoomSegment
        var moved = false
    }

    private let model: VideoEditorModel
    private let edgeReach: CGFloat = 6
    private var hovered: Target?
    private var drag: Drag?

    static let tint = NSColor.systemPurple

    init(model: VideoEditorModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Zooms")
        toolTip = "Click to add a zoom. Drag a zoom to move it or its ends to resize it; right-click to change its depth. Z adds one at the playhead."
        track()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func track() {
        withObservationTracking {
            _ = model.zooms
            _ = model.selectedZoomID
            _ = model.currentTime
            _ = model.trim
            _ = model.isExporting
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.needsDisplay = true
                self?.track()
            }
        }
    }

    // MARK: Geometry

    private var laneRect: NSRect {
        let inset = VideoTimelineView.handleWidth
        return NSRect(x: inset, y: 0, width: max(0, bounds.width - inset * 2), height: Self.height)
    }

    private var scale: TimelineScale {
        TimelineScale(minX: laneRect.minX, width: laneRect.width, duration: model.duration)
    }

    private func x(_ time: Double) -> CGFloat { CGFloat(scale.x(for: time)) }

    private func rect(of segment: ZoomSegment) -> NSRect {
        let lane = laneRect
        return NSRect(x: x(segment.start), y: lane.minY + 2, width: max(2, x(segment.end) - x(segment.start)), height: lane.height - 4)
    }

    private func target(at point: NSPoint) -> Target? {
        guard laneRect.insetBy(dx: -VideoTimelineView.handleWidth, dy: -2).contains(point) else { return nil }
        let time = scale.time(at: Double(point.x))
        // Ends win over bodies, and the nearer end wins when two segments touch.
        let edges = model.zooms.flatMap { segment -> [(Target, CGFloat)] in
            let frame = rect(of: segment)
            return [(.edge(segment.id, .start), abs(point.x - frame.minX)), (.edge(segment.id, .end), abs(point.x - frame.maxX))]
        }.filter { $0.1 <= edgeReach }
        if let nearest = edges.min(by: { $0.1 < $1.1 }) { return nearest.0 }
        if let segment = model.zooms.first(where: { rect(of: $0).contains(NSPoint(x: point.x, y: rect(of: $0).midY)) }) { return .body(segment.id) }
        return .empty(time)
    }

    /// Where a zoom would go if the lane were clicked at time.
    private func ghost(at time: Double) -> NSRect? {
        var copy = model.zooms
        guard let segment = ZoomEditing.insert(into: &copy, at: time, duration: model.duration, depth: model.autoZoomDepth) else { return nil }
        return rect(of: segment)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let lane = laneRect
        let tint = model.isExporting ? NSColor.tertiaryLabelColor : Self.tint
        context.saveGState()
        let lanePath = CGPath(roundedRect: lane, cornerWidth: 5, cornerHeight: 5, transform: nil)
        context.addPath(lanePath)
        context.clip()
        NSColor.quaternaryLabelColor.withAlphaComponent(0.55).setFill()
        context.fill(lane)

        if model.zooms.isEmpty && drag == nil {
            if case .empty(let time) = hovered, let ghost = ghost(at: time), !model.isExporting {
                drawGhost(ghost, in: context, tint: tint)
            } else {
                drawHint(in: lane)
            }
        } else if case .empty(let time) = hovered, drag == nil, let ghost = ghost(at: time), !model.isExporting {
            drawGhost(ghost, in: context, tint: tint)
        }
        for segment in model.zooms {
            draw(segment, in: context, tint: tint)
        }
        // The stretches the trim cuts away fade back, as on the filmstrip.
        let start = x(model.trim.start), end = x(model.trim.end)
        NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
        context.fill(NSRect(x: lane.minX, y: lane.minY, width: max(0, start - lane.minX), height: lane.height))
        context.fill(NSRect(x: end, y: lane.minY, width: max(0, lane.maxX - end), height: lane.height))
        context.restoreGState()

        context.addPath(CGPath(roundedRect: lane.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 5, cornerHeight: 5, transform: nil))
        NSColor.separatorColor.setStroke()
        context.setLineWidth(0.5)
        context.strokePath()

        if !model.isExporting {
            let playhead = NSRect(x: (x(model.currentTime) - 1).rounded(), y: lane.minY, width: 2, height: lane.height)
            context.saveGState()
            context.setShadow(offset: .zero, blur: 2, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: playhead, xRadius: 1, yRadius: 1).fill()
            context.restoreGState()
        }
    }

    private func draw(_ segment: ZoomSegment, in context: CGContext, tint: NSColor) {
        let frame = rect(of: segment)
        let selected = segment.id == model.selectedZoomID
        let path = CGPath(roundedRect: frame, cornerWidth: 4, cornerHeight: 4, transform: nil)
        context.saveGState()
        context.addPath(path)
        context.clip()
        // Paler ends show where the zoom eases in and out.
        let ramp = CGFloat(min(ZoomTimeline.ramp, segment.length / 2) / max(model.duration, 0.001)) * laneRect.width
        let body = tint.withAlphaComponent(selected ? 1 : 0.82)
        let faint = tint.withAlphaComponent(selected ? 0.55 : 0.4)
        if let gradient = NSGradient(colors: [faint, body, body, faint], atLocations: [0, ramp / frame.width, 1 - ramp / frame.width, 1], colorSpace: .sRGB),
           ramp * 2 < frame.width {
            gradient.draw(in: frame, angle: 0)
        } else {
            body.setFill()
            context.fill(frame)
        }
        context.restoreGState()
        if selected {
            // A ring in the accent colour outside the segment, so the selection reads on a light lane as well as a dark one.
            context.addPath(CGPath(roundedRect: frame.insetBy(dx: -1.5, dy: -1.5), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
            NSColor.controlAccentColor.setStroke()
            context.setLineWidth(2)
            context.strokePath()
        }
        drawLabel(for: segment, in: frame)
        for edge in [Edge.start, .end] where hovered == .edge(segment.id, edge) || (drag?.id == segment.id && drag?.edge == edge) {
            let grip = NSRect(x: (edge == .start ? frame.minX + 3 : frame.maxX - 5).rounded(), y: frame.midY - 5, width: 2, height: 10)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1, yRadius: 1).fill()
        }
    }

    private func drawLabel(for segment: ZoomSegment, in frame: NSRect) {
        let font = NSFont.systemFont(ofSize: Design.Typography.caption.size, weight: .semibold)
        let text = Self.depthLabel(segment.depth) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let textSize = text.size(withAttributes: attributes)
        let symbol = NSImage(systemSymbolName: segment.isAuto ? "sparkle.magnifyingglass" : "plus.magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [.white])))
        let symbolSize = symbol?.size ?? .zero
        let full = symbolSize.width + 3 + textSize.width
        if frame.width >= full + 12 {
            let originX = frame.midX - full / 2
            symbol?.draw(in: NSRect(x: originX, y: frame.midY - symbolSize.height / 2, width: symbolSize.width, height: symbolSize.height))
            text.draw(at: NSPoint(x: originX + symbolSize.width + 3, y: frame.midY - textSize.height / 2), withAttributes: attributes)
        } else if frame.width >= symbolSize.width + 8 {
            symbol?.draw(in: NSRect(x: frame.midX - symbolSize.width / 2, y: frame.midY - symbolSize.height / 2, width: symbolSize.width, height: symbolSize.height))
        }
    }

    private func drawGhost(_ frame: NSRect, in context: CGContext, tint: NSColor) {
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        tint.withAlphaComponent(0.14).setFill()
        path.fill()
        path.setLineDash([3, 2], count: 2, phase: 0)
        path.lineWidth = 1
        tint.withAlphaComponent(0.7).setStroke()
        path.stroke()
        let plus = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [tint])))
        if let plus, frame.width > plus.size.width + 6 {
            plus.draw(in: NSRect(x: frame.midX - plus.size.width / 2, y: frame.midY - plus.size.height / 2, width: plus.size.width, height: plus.size.height))
        }
    }

    private func drawHint(in lane: NSRect) {
        let text = "Click to add a zoom" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Design.Typography.caption.size, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        let size = text.size(withAttributes: attributes)
        guard size.width + 16 < lane.width else { return }
        text.draw(at: NSPoint(x: lane.midX - size.width / 2, y: lane.midY - size.height / 2), withAttributes: attributes)
    }

    static func depthLabel(_ depth: Double) -> String {
        let rounded = (depth * 100).rounded() / 100
        return rounded == rounded.rounded() ? "\(Int(rounded))×" : String(format: rounded * 10 == (rounded * 10).rounded() ? "%.1f×" : "%.2f×", rounded)
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(for: target(at: convert(event.locationInWindow, from: nil)))
    }

    private func updateCursor(for target: Target?) {
        if let drag {
            (drag.edge == nil ? NSCursor.closedHand : NSCursor.resizeLeftRight).set()
            return
        }
        switch target {
        case .edge: NSCursor.resizeLeftRight.set()
        case .body: NSCursor.openHand.set()
        default: NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let target = model.isExporting ? nil : target(at: convert(event.locationInWindow, from: nil))
        if target != hovered {
            hovered = target
            needsDisplay = true
        }
        updateCursor(for: target)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !model.isExporting else { return }
        let point = convert(event.locationInWindow, from: nil)
        let time = scale.time(at: Double(point.x))
        model.pause()
        switch target(at: point) {
        case .body(let id):
            begin(id: id, edge: nil, at: time)
        case .edge(let id, let edge):
            begin(id: id, edge: edge, at: time)
        case .empty(let time):
            if model.addZoom(at: time) == nil {
                NSSound.beep()
            } else {
                hovered = nil
            }
        case nil:
            model.selectedZoomID = nil
        }
        needsDisplay = true
    }

    private func begin(id: UUID, edge: Edge?, at time: Double) {
        guard let segment = model.zooms.first(where: { $0.id == id }) else { return }
        model.selectedZoomID = id
        model.beginEdit()
        drag = Drag(id: id, edge: edge, downTime: time, original: segment)
        updateCursor(for: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let delta = scale.time(at: Double(point.x)) - drag.downTime
        guard drag.moved || abs(delta) * Double(laneRect.width) / max(model.duration, 0.001) >= 2 else { return }
        drag.moved = true
        self.drag = drag
        switch drag.edge {
        case nil: model.moveZoom(drag.id, toStart: drag.original.start + delta)
        case .start?: model.setZoomStart(drag.id, to: drag.original.start + delta)
        case .end?: model.setZoomEnd(drag.id, to: drag.original.end + delta)
        }
        // The playhead follows the end being dragged, or the fully zoomed-in point of a zoom being moved.
        if let segment = model.zooms.first(where: { $0.id == drag.id }) {
            let time = switch drag.edge {
            case .start?: segment.start
            case .end?: segment.end
            case nil: segment.start + min(ZoomTimeline.ramp, segment.length / 2)
            }
            model.seek(to: model.trim.clamp(time))
        }
        updateCursor(for: nil)
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        self.drag = nil
        model.endEdit()
        // A click without a drag previews the zoom: the playhead goes to where it's fully in.
        if !drag.moved, let segment = model.zooms.first(where: { $0.id == drag.id }) {
            model.seek(to: model.trim.clamp(segment.start + min(ZoomTimeline.ramp, segment.length / 2)))
        }
        hovered = target(at: convert(event.locationInWindow, from: nil))
        updateCursor(for: hovered)
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !model.isExporting, case .body(let id)? = target(at: convert(event.locationInWindow, from: nil)),
              let segment = model.zooms.first(where: { $0.id == id }) else { return nil }
        model.selectedZoomID = id
        let menu = NSMenu()
        let header = NSMenuItem(title: "Zoom Depth", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for depth in [1.25, 1.5, 2, 2.5, 3, 4] {
            let item = NSMenuItem(title: Self.depthLabel(depth), action: #selector(chooseDepth(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = depth
            item.state = abs(segment.depth - depth) < 0.01 ? .on : .off
            item.indentationLevel = 1
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let remove = NSMenuItem(title: "Remove Zoom", action: #selector(removeSelected), keyEquivalent: "")
        remove.target = self
        menu.addItem(remove)
        return menu
    }

    @objc private func chooseDepth(_ item: NSMenuItem) {
        guard let id = model.selectedZoomID, let depth = item.representedObject as? Double else { return }
        model.setZoomDepth(id, to: depth)
    }

    @objc private func removeSelected() {
        guard let id = model.selectedZoomID else { return }
        model.removeZoom(id)
    }

    #if DEBUG
    /// Poses the lane as if the pointer were over `time` (a fraction of the recording), for screenshots.
    func debugHover(_ fraction: Double) {
        hovered = target(at: NSPoint(x: x(fraction * model.duration), y: laneRect.midY))
        needsDisplay = true
    }

    /// The point in the lane's own coordinates over `time` seconds, for tests that click it.
    func debugPoint(at time: Double) -> NSPoint {
        NSPoint(x: x(time), y: laneRect.midY)
    }
    #endif
}
