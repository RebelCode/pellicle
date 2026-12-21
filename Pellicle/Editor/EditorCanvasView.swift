import Annotation
import AppKit
import Utilities

final class EditorCanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    private struct Geometry {
        var zoom: CGFloat
        /// Whole rendered canvas in view coordinates.
        var contentRect: CGRect
        /// Offset of the visible image area inside the rendered canvas, in points.
        var imageOffset: CGPoint
        /// Document point shown at the top-left of the visible image area.
        var visibleOrigin: CGPoint
    }

    private enum Handle: Equatable {
        case start
        case end
        /// The bend handle halfway along an arrow.
        case control
        /// Fractions of the bounding box: 0, 0.5 or 1 on each axis.
        case box(CGFloat, CGFloat)
    }

    private enum Drag {
        case create(UUID)
        /// originals are the items as they were when the drag began; duplicatedFrom holds the selection an Option-drag copied.
        case move(origin: CGPoint, originals: [AnnotationItem], moved: Bool, duplicatedFrom: Set<UUID>?)
        case resize(UUID, Handle, original: AnnotationItem)
        case crop(Handle?, origin: CGPoint, original: CGRect)
        case marquee(origin: CGPoint, current: CGPoint, base: Set<UUID>)
        case pan(origin: CGPoint, offset: CGPoint)
    }

    let model: EditorModel
    private var drag: Drag?
    private var cropDraft: CGRect?
    /// The highlighter stroke as drawn, before it is straightened.
    private var rawStroke: [CGPoint] = []
    private var cachedImage: (cg: CGImage, ns: NSImage)?
    private var textContainer: NSView?
    private var textView: NSTextView?
    private var editingIsNew = false
    private var hoveredID: UUID?
    private var isSpaceDown = false
    private var customZoom: CGFloat = 1
    private var panOffset: CGPoint = .zero
    private var zoomAnimation: (from: (zoom: CGFloat, offset: CGPoint), to: (zoom: CGFloat, offset: CGPoint), fit: Bool, start: CFTimeInterval)?
    private var displayLink: CADisplayLink?
    private let handleRadius = Design.Handle.diameter / 2
    /// The crop box's width over height while an aspect is chosen, set when it's picked so dragging never flips it.
    private var cropAspectValue: Double?
    /// The edges the crop box is snapped to while it's dragged, in document points, drawn as guides.
    private var cropSnap: (x: CGFloat?, y: CGFloat?) = (nil, nil)
    private let canvasMargin: CGFloat = 24
    /// A picture is being dragged over the canvas.
    private var isDropTarget = false

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        clipsToBounds = true
        model.onCanvasChange = { [weak self] in self?.needsDisplay = true }
        model.onToolChange = { [weak self] old in self?.toolChanged(from: old) }
        registerForDraggedTypes([.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var toolCursor: NSCursor {
        switch model.tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isSpaceDown ? .openHand : toolCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        repositionTextEditor()
    }

    // MARK: Geometry

    private var content: (size: CGSize, imageOffset: CGPoint, visibleOrigin: CGPoint) {
        let document = model.document
        if model.tool == .crop { return (document.canvasRect.size, .zero, document.canvasRect.origin) }
        let layout = AnnotationRenderer.layout(for: document)
        return (layout.canvasSize, layout.imageRect.origin, document.visibleRect.origin)
    }

    private var fitZoom: CGFloat {
        let available = bounds.insetBy(dx: canvasMargin, dy: canvasMargin).size
        return CanvasViewport.fitZoom(content: content.size, available: available)
    }

    private var geometry: Geometry {
        let content = content
        let zoom = model.zoomsToFit ? fitZoom : customZoom
        let offset = model.zoomsToFit ? .zero : CanvasViewport.clampedOffset(panOffset, content: content.size, zoom: zoom, view: bounds.size, margin: canvasMargin)
        let origin = CanvasViewport.origin(content: content.size, zoom: zoom, view: bounds, offset: offset)
        let size = CGSize(width: content.size.width * zoom, height: content.size.height * zoom)
        return Geometry(
            zoom: zoom, contentRect: CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size),
            imageOffset: content.imageOffset, visibleOrigin: content.visibleOrigin
        )
    }

    private func viewPoint(_ point: CGPoint, _ g: Geometry) -> CGPoint {
        CGPoint(
            x: g.contentRect.minX + (g.imageOffset.x + point.x - g.visibleOrigin.x) * g.zoom,
            y: g.contentRect.minY + (g.imageOffset.y + point.y - g.visibleOrigin.y) * g.zoom
        )
    }

    private func viewRect(_ rect: CGRect, _ g: Geometry) -> CGRect {
        let origin = viewPoint(rect.origin, g)
        return CGRect(x: origin.x, y: origin.y, width: rect.width * g.zoom, height: rect.height * g.zoom)
    }

    private func documentPoint(_ point: CGPoint, _ g: Geometry) -> CGPoint {
        CGPoint(
            x: (point.x - g.contentRect.minX) / g.zoom - g.imageOffset.x + g.visibleOrigin.x,
            y: (point.y - g.contentRect.minY) / g.zoom - g.imageOffset.y + g.visibleOrigin.y
        )
    }

    // MARK: Zoom and pan

    func perform(_ command: ZoomCommand) {
        let zoom = geometry.zoom
        switch command {
        case .zoomIn: setZoom(CanvasViewport.zoomIn(from: zoom), animated: true)
        case .zoomOut: setZoom(CanvasViewport.zoomOut(from: zoom), animated: true)
        case .actualSize: setZoom(1, animated: true)
        case .level(let level): setZoom(level, animated: true)
        case .fit:
            guard !model.zoomsToFit else { return }
            animate(to: (fitZoom, .zero), fit: true)
        }
    }

    private var currentOffset: CGPoint {
        model.zoomsToFit ? .zero : CanvasViewport.clampedOffset(panOffset, content: content.size, zoom: customZoom, view: bounds.size, margin: canvasMargin)
    }

    /// Zooms around anchor, a view point, keeping the content under it still; the view centre by default.
    private func setZoom(_ newZoom: CGFloat, anchor: CGPoint? = nil, animated: Bool) {
        let g = geometry
        let target = CanvasViewport.clamped(newZoom)
        let size = content.size
        let anchor = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        var offset = CanvasViewport.offset(keeping: anchor, from: g.zoom, to: target, offset: currentOffset, content: size, view: bounds)
        offset = CanvasViewport.clampedOffset(offset, content: size, zoom: target, view: bounds.size, margin: canvasMargin)
        if animated {
            animate(to: (target, offset), fit: false)
        } else {
            stopZoomAnimation()
            applyViewport(zoom: target, offset: offset, fit: false)
        }
    }

    private func applyViewport(zoom: CGFloat, offset: CGPoint, fit: Bool) {
        customZoom = zoom
        panOffset = offset
        if model.zoomsToFit != fit { model.zoomsToFit = fit }
        model.zoom = fit ? fitZoom : zoom
        viewportChanged()
    }

    private func viewportChanged() {
        needsDisplay = true
        if textView != nil { styleTextEditor() }
        window?.invalidateCursorRects(for: self)
    }

    private func animate(to target: (zoom: CGFloat, offset: CGPoint), fit: Bool) {
        let g = geometry
        let from = (zoom: g.zoom, offset: currentOffset)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil else {
            applyViewport(zoom: target.zoom, offset: target.offset, fit: fit)
            return
        }
        zoomAnimation = (from, target, fit, CACurrentMediaTime())
        if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(stepZoomAnimation(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func stepZoomAnimation(_ link: CADisplayLink) {
        guard let animation = zoomAnimation else { return stopZoomAnimation() }
        let duration = 0.22
        let t = min(1, (CACurrentMediaTime() - animation.start) / duration)
        let eased = 1 - pow(1 - t, 3)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
        if t >= 1 {
            stopZoomAnimation()
            applyViewport(zoom: animation.to.zoom, offset: animation.to.offset, fit: animation.fit)
            return
        }
        let zoom = exp(mix(log(animation.from.zoom), log(animation.to.zoom)))
        let offset = CGPoint(x: mix(animation.from.offset.x, animation.to.offset.x), y: mix(animation.from.offset.y, animation.to.offset.y))
        applyViewport(zoom: zoom, offset: offset, fit: false)
    }

    private func stopZoomAnimation() {
        zoomAnimation = nil
        displayLink?.invalidate()
        displayLink = nil
    }

    private func pan(by delta: CGPoint) {
        guard !model.zoomsToFit else { return }
        stopZoomAnimation()
        let offset = CanvasViewport.clampedOffset(
            CGPoint(x: currentOffset.x + delta.x, y: currentOffset.y + delta.y),
            content: content.size, zoom: customZoom, view: bounds.size, margin: canvasMargin
        )
        guard offset != panOffset else { return }
        applyViewport(zoom: customZoom, offset: offset, fit: false)
    }

    override func scrollWheel(with event: NSEvent) {
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if event.modifierFlags.contains(.command) {
            let factor = exp(event.scrollingDeltaY * scale * 0.01)
            setZoom(geometry.zoom * factor, anchor: convert(event.locationInWindow, from: nil), animated: false)
            return
        }
        pan(by: CGPoint(x: event.scrollingDeltaX * scale, y: event.scrollingDeltaY * scale))
    }

    override func magnify(with event: NSEvent) {
        setZoom(geometry.zoom * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil), animated: false)
    }

    override func smartMagnify(with event: NSEvent) {
        if model.zoomsToFit {
            let fit = fitZoom
            setZoom(fit < 0.99 ? 1 : 2, anchor: convert(event.locationInWindow, from: nil), animated: true)
        } else {
            perform(.fit)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let g = geometry
        if abs(model.zoom - g.zoom) > 0.001 {
            let zoom = g.zoom
            DispatchQueue.main.async { [model] in model.zoom = zoom }
        }
        NSColor.editorCanvasBackground.setFill()
        bounds.fill()

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 12
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        if !model.document.style.enabled || model.tool == .crop { shadow.set() }
        drawCheckerboard(in: g.contentRect)
        NSGraphicsContext.restoreGraphicsState()

        if let image = currentImage() {
            let interpolation: NSImageInterpolation = g.zoom * model.document.scale >= 3.9 ? .none : .high
            image.draw(in: g.contentRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: interpolation.rawValue])
        }

        if isDropTarget { drawDropTarget(g) }
        if model.tool == .crop {
            drawCropOverlay(g)
            return
        }
        if model.editingID == nil {
            if let hoveredID, !model.selectedIDs.contains(hoveredID), drag == nil,
               let item = model.document.items.first(where: { $0.id == hoveredID }) {
                drawOutline(of: item, g, alpha: 0.55)
            }
            let selected = model.selectedItems
            for item in selected { drawOutline(of: item, g, alpha: 1) }
            if selected.count == 1, let item = selected.first {
                for (handle, point) in handles(for: item) {
                    if handle == .control {
                        drawBendHandle(at: viewPoint(point, g))
                    } else {
                        drawHandle(at: viewPoint(point, g))
                    }
                }
            }
        }
        if case .marquee(let origin, let current, _) = drag {
            let rect = viewRect(CGRect(x: min(origin.x, current.x), y: min(origin.y, current.y), width: abs(current.x - origin.x), height: abs(current.y - origin.y)), g)
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            rect.fill()
            let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            NSColor.controlAccentColor.withAlphaComponent(0.8).setStroke()
            border.stroke()
        }
    }

    private func currentImage() -> NSImage? {
        guard let image = model.canvasImage() else { return nil }
        if let cachedImage, cachedImage.cg === image { return cachedImage.ns }
        let ns = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        cachedImage = (image, ns)
        return ns
    }

    private func drawCheckerboard(in rect: CGRect) {
        NSColor.editorCheckerLight.setFill()
        rect.fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        NSColor.editorCheckerDark.setFill()
        let size: CGFloat = 8
        var row = 0
        var y = rect.minY
        while y < rect.maxY {
            var x = rect.minX + (row.isMultiple(of: 2) ? 0 : size)
            while x < rect.maxX {
                CGRect(x: x, y: y, width: size, height: size).fill()
                x += size * 2
            }
            y += size
            row += 1
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawOutline(of item: AnnotationItem, _ g: Geometry, alpha: CGFloat) {
        let accent = NSColor.controlAccentColor.withAlphaComponent(alpha)
        if item.kind.isSegment {
            let path = NSBezierPath()
            let spine = ArrowGeometry.spine(item)
            path.move(to: viewPoint(spine[0], g))
            for point in spine.dropFirst() { path.line(to: viewPoint(point, g)) }
            path.lineWidth = 1
            path.lineJoinStyle = .round
            accent.setStroke()
            path.stroke()
            return
        }
        let rect = viewRect(AnnotationRenderer.bounds(of: item), g).insetBy(dx: -3, dy: -3)
        let outline = NSBezierPath(roundedRect: rect.integral.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
        outline.lineWidth = 1
        accent.setStroke()
        outline.stroke()
    }

    private func drawHandle(at point: CGPoint) {
        Design.Handle.draw(at: point)
    }

    /// Filled with the accent, so it reads as a different kind of handle from the ends.
    private func drawBendHandle(at point: CGPoint) {
        let rect = Design.Handle.rect(at: point)
        NSGraphicsContext.saveGraphicsState()
        Design.Handle.shadow.nsShadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1.75, dy: 1.75)).fill()
    }

    private func drawDropTarget(_ g: Geometry) {
        let rect = g.contentRect.insetBy(dx: -3, dy: -3)
        let path = NSBezierPath(roundedRect: rect, xRadius: Design.Radius.sm, yRadius: Design.Radius.sm)
        path.lineWidth = 3
        NSColor.controlAccentColor.setStroke()
        path.stroke()
        NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
        g.contentRect.fill(using: .sourceOver)
    }

    private func drawCropOverlay(_ g: Geometry) {
        let crop = cropDraft ?? model.document.canvasRect
        let rect = viewRect(crop, g)
        let dim = NSBezierPath(rect: g.contentRect)
        dim.append(NSBezierPath(rect: rect))
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        dim.fill()

        NSColor.white.withAlphaComponent(0.35).setStroke()
        for fraction in [1.0 / 3, 2.0 / 3] {
            let vertical = NSBezierPath()
            vertical.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
            vertical.line(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
            vertical.lineWidth = 1
            vertical.stroke()
            let horizontal = NSBezierPath()
            horizontal.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
            horizontal.line(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
            horizontal.lineWidth = 1
            horizontal.stroke()
        }
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.5
        NSColor.white.setStroke()
        border.stroke()
        drawCropGuides(g)
        for (_, point) in boxHandles(crop) {
            drawHandle(at: viewPoint(point, g))
        }

        let scale = model.document.scale
        let label = Dimensions.pixels(Int((crop.width * scale).rounded()), Int((crop.height * scale).rounded()))
        let attributes: [NSAttributedString.Key: Any] = [.font: Design.Typography.caption.nsFont, .foregroundColor: NSColor.white]
        let size = (label as NSString).size(withAttributes: attributes)
        let height = Design.ControlHeight.mini
        let width = ceil(size.width) + Design.Space.md * 2
        let y = max(g.contentRect.minY + Design.Space.xs, rect.minY - height - Design.Space.sm)
        let pill = CGRect(x: (rect.midX - width / 2).rounded(), y: y.rounded(), width: width, height: height)
        NSColor.black.withAlphaComponent(0.7).setFill()
        let radius = Design.Radius.capsule(height: height)
        NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius).fill()
        (label as NSString).draw(at: CGPoint(x: pill.minX + Design.Space.md, y: (pill.midY - size.height / 2).rounded()), withAttributes: attributes)
    }

    /// The edges the crop box has snapped to, as lines across the image.
    private func drawCropGuides(_ g: Geometry) {
        guard cropSnap.x != nil || cropSnap.y != nil else { return }
        let image = g.contentRect
        let guide = NSBezierPath()
        if let x = cropSnap.x {
            let viewX = viewPoint(CGPoint(x: x, y: 0), g).x.rounded() + 0.5
            guide.move(to: CGPoint(x: viewX, y: image.minY))
            guide.line(to: CGPoint(x: viewX, y: image.maxY))
        }
        if let y = cropSnap.y {
            let viewY = viewPoint(CGPoint(x: 0, y: y), g).y.rounded() + 0.5
            guide.move(to: CGPoint(x: image.minX, y: viewY))
            guide.line(to: CGPoint(x: image.maxX, y: viewY))
        }
        guide.lineWidth = 1
        NSColor.controlAccentColor.setStroke()
        guide.stroke()
    }

    // MARK: Handles and hit testing

    private func boxHandles(_ rect: CGRect) -> [(Handle, CGPoint)] {
        var result: [(Handle, CGPoint)] = []
        for fy in [0.0, 0.5, 1.0] {
            for fx in [0.0, 0.5, 1.0] where !(fx == 0.5 && fy == 0.5) {
                result.append((.box(fx, fy), CGPoint(x: rect.minX + rect.width * fx, y: rect.minY + rect.height * fy)))
            }
        }
        return result
    }

    private func handles(for item: AnnotationItem) -> [(Handle, CGPoint)] {
        switch item.kind {
        case .arrow:
            return [(.start, item.start), (.end, item.end), (.control, ArrowGeometry.curveMidpoint(item))]
        case .line:
            return [(.start, item.start), (.end, item.end)]
        case .rectangle, .ellipse, .pixelate, .blur, .spotlight, .blackout, .image:
            return boxHandles(item.rect)
        case .pen, .highlighter:
            return boxHandles(AnnotationRenderer.pointsBounds(item.points))
        case .text, .counter:
            return []
        }
    }

    private func handle(at viewLocation: CGPoint, in list: [(Handle, CGPoint)], _ g: Geometry) -> Handle? {
        list.first { hypot(viewPoint($0.1, g).x - viewLocation.x, viewPoint($0.1, g).y - viewLocation.y) <= handleRadius + 4 }?.0
    }

    private func item(at point: CGPoint, _ g: Geometry) -> AnnotationItem? {
        let tolerance = 5 / g.zoom
        return model.document.items.reversed().first { item in
            switch item.kind {
            case .arrow, .line:
                let reach = item.kind == .arrow ? max(item.lineWidth, 8) : item.lineWidth / 2
                let spine = ArrowGeometry.spine(item)
                return zip(spine, spine.dropFirst()).contains { distance(from: point, toSegment: $0, $1) <= reach + tolerance }
            case .pen, .highlighter:
                let width = item.kind == .highlighter ? AnnotationRenderer.highlighterWidth(item) : item.lineWidth
                let segments = zip(item.points, item.points.dropFirst())
                if item.points.count == 1 { return hypot(point.x - item.points[0].x, point.y - item.points[0].y) <= width / 2 + tolerance }
                return segments.contains { distance(from: point, toSegment: $0, $1) <= width / 2 + tolerance }
            default:
                return AnnotationRenderer.bounds(of: item).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
            }
        }
    }

    private func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil), modifiers: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredID != nil {
            hoveredID = nil
            needsDisplay = true
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard let window else { return }
        updateHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), modifiers: event.modifierFlags)
    }

    private func updateHover(at location: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let g = geometry
        let hit = model.tool == .select && drag == nil && textView == nil ? item(at: documentPoint(location, g), g) : nil
        if hit?.id != hoveredID {
            hoveredID = hit?.id
            needsDisplay = true
        }
        guard bounds.contains(location), drag == nil else { return }
        if isSpaceDown {
            NSCursor.openHand.set()
        } else if hit != nil, modifiers.contains(.option) {
            NSCursor.dragCopy.set()
        } else {
            toolCursor.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if textView != nil {
            endTextEditing()
            return
        }
        window?.makeFirstResponder(self)
        stopZoomAnimation()
        let g = geometry
        let location = convert(event.locationInWindow, from: nil)
        let point = documentPoint(location, g)

        if isSpaceDown {
            beginPan(at: location)
            return
        }

        if model.tool == .crop {
            let crop = cropDraft ?? model.document.canvasRect
            if let handle = handle(at: location, in: boxHandles(crop), g) {
                drag = .crop(handle, origin: point, original: crop)
            } else if crop.contains(point) {
                drag = .crop(nil, origin: point, original: crop)
            } else {
                let start = clamp(point, to: model.document.canvasRect)
                drag = .crop(nil, origin: start, original: .null)
            }
            return
        }

        if let selected = model.selectedItem, let handle = handle(at: location, in: handles(for: selected), g) {
            model.checkpoint()
            drag = .resize(selected.id, handle, original: selected)
            return
        }

        switch model.tool {
        case .select:
            selectMouseDown(event, point: point, g)
        case .text:
            if let hit = item(at: point, g), hit.kind == .text {
                beginTextEditing(hit.id, isNew: false)
                return
            }
            model.checkpoint()
            var item = model.makeItem(.text, at: point)
            let insets = AnnotationRenderer.textInsets(fontSize: item.fontSize)
            item.start = CGPoint(x: point.x - insets.width, y: point.y - item.fontSize * 0.75 - insets.height)
            model.document.items.append(item)
            beginTextEditing(item.id, isNew: true)
        case .counter:
            model.checkpoint()
            let item = model.makeItem(.counter, at: point)
            model.document.items.append(item)
            model.selectedID = item.id
            drag = .move(origin: point, originals: [item], moved: true, duplicatedFrom: nil)
        default:
            guard let kind = model.tool.kind else { return }
            model.checkpoint()
            let item = model.makeItem(kind, at: point)
            model.document.items.append(item)
            model.selectedID = item.id
            drag = .create(item.id)
        }
    }

    private func selectMouseDown(_ event: NSEvent, point: CGPoint, _ g: Geometry) {
        let flags = event.modifierFlags
        let extending = flags.contains(.shift) || flags.contains(.command)
        guard let hit = item(at: point, g) else {
            if !extending { model.selectedIDs = [] }
            drag = .marquee(origin: point, current: point, base: model.selectedIDs)
            return
        }
        if event.clickCount == 2, hit.kind == .text {
            beginTextEditing(hit.id, isNew: false)
            return
        }
        if extending {
            if model.selectedIDs.contains(hit.id) {
                model.selectedIDs.remove(hit.id)
                return
            }
            model.selectedIDs.insert(hit.id)
        } else if !model.selectedIDs.contains(hit.id) {
            model.selectedIDs = [hit.id]
        }
        if flags.contains(.option) {
            let original = model.selectedIDs
            model.checkpoint()
            model.duplicateSelectionInPlace()
            drag = .move(origin: point, originals: model.selectedItems, moved: true, duplicatedFrom: original)
            return
        }
        drag = .move(origin: point, originals: model.selectedItems, moved: false, duplicatedFrom: nil)
    }

    private func beginPan(at location: CGPoint) {
        drag = .pan(origin: location, offset: currentOffset)
        NSCursor.closedHand.set()
    }

    override func otherMouseDown(with event: NSEvent) {
        guard textView == nil else { return }
        stopZoomAnimation()
        beginPan(at: convert(event.locationInWindow, from: nil))
    }

    override func otherMouseDragged(with event: NSEvent) {
        mouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        mouseUp(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let g = geometry
        let location = convert(event.locationInWindow, from: nil)
        let point = documentPoint(location, g)
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .create(let id):
            model.updateItem(id) { item in
                switch item.kind {
                case .arrow, .line:
                    item.end = shift ? constrainAngle(from: item.start, to: point) : point
                    if item.kind == .arrow, model.curvedArrows {
                        item.control = ArrowGeometry.defaultControl(start: item.start, end: item.end)
                    }
                case .pen:
                    if let last = item.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 / g.zoom {
                        item.points.append(point)
                    }
                case .highlighter:
                    if rawStroke.isEmpty { rawStroke = item.points }
                    if shift {
                        item.points = [item.start, constrainAngle(from: item.start, to: point)]
                        item.bandHeight = nil
                        return
                    }
                    if let last = rawStroke.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 / g.zoom {
                        rawStroke.append(point)
                    }
                    var drawn = item
                    drawn.bandHeight = nil
                    let width = AnnotationRenderer.highlighterWidth(drawn)
                    let snapped = model.straightensHighlighter ? HighlighterSnap.straightened(rawStroke, width: width) : nil
                    if let snapped, model.fitsHighlighterToText, let lines = model.textLines,
                       let fit = TextLineFit.fit(snapped, width: width, lines: lines) {
                        item.points = fit.points
                        item.bandHeight = fit.height
                    } else {
                        item.points = snapped ?? rawStroke
                        item.bandHeight = nil
                    }
                default:
                    item.end = shift ? constrainSquare(from: item.start, to: point) : point
                }
            }
        case .move(let origin, let originals, let moved, let duplicatedFrom):
            var delta = CGVector(dx: point.x - origin.x, dy: point.y - origin.y)
            if shift {
                if abs(delta.dx) > abs(delta.dy) { delta.dy = 0 } else { delta.dx = 0 }
            }
            if !moved {
                guard hypot(delta.dx, delta.dy) * g.zoom >= 2 else { return }
                model.checkpoint()
            }
            var document = model.document
            for original in originals {
                guard let index = document.items.firstIndex(where: { $0.id == original.id }) else { continue }
                var item = original
                item.offset(by: delta)
                document.items[index] = item
            }
            model.document = document
            self.drag = .move(origin: origin, originals: originals, moved: true, duplicatedFrom: duplicatedFrom)
        case .resize(let id, let handle, let original):
            model.updateItem(id) { item in
                item = resized(original, handle: handle, to: point, shift: shift, snap: 6 / g.zoom)
            }
        case .crop(let handle, let origin, let original):
            let bounds = model.document.canvasRect
            // Command drags freely; otherwise edges pull onto the image's own edges and the annotations'.
            let guides = event.modifierFlags.contains(.command) ? (x: [], y: []) : cropGuides()
            let reach = 6 / g.zoom
            cropSnap = (nil, nil)
            func snapX(_ value: CGFloat) -> CGFloat {
                guard let guide = EdgeSnap.nearest(value, in: guides.x, within: reach) else { return value }
                cropSnap.x = guide
                return guide
            }
            func snapY(_ value: CGFloat) -> CGFloat {
                guard let guide = EdgeSnap.nearest(value, in: guides.y, within: reach) else { return value }
                cropSnap.y = guide
                return guide
            }
            var rect: CGRect
            if original.isNull {
                var corner = point
                if cropAspectValue == nil {
                    corner = CGPoint(x: snapX(point.x), y: snapY(point.y))
                } else if let guide = EdgeSnap.nearest(point.x, in: guides.x, within: reach) {
                    // A locked shape follows one edge; the other side comes from the aspect.
                    corner.x = guide
                    cropSnap.x = guide
                }
                rect = SelectionGeometry.drawn(from: origin, to: corner, aspect: cropAspectValue, fromCenter: false, within: bounds)
            } else if let handle, let aspect = cropAspectValue, case .box(let fx, let fy) = handle {
                var grabbed = point
                if fx != 0.5, let guide = EdgeSnap.nearest(point.x, in: guides.x, within: reach) {
                    grabbed.x = guide
                    cropSnap.x = guide
                } else if fy != 0.5, let guide = EdgeSnap.nearest(point.y, in: guides.y, within: reach) {
                    grabbed.y = guide
                    cropSnap.y = guide
                }
                let grip = ResizeHandle(x: fx == 0 ? .min : fx == 1 ? .max : nil, y: fy == 0 ? .min : fy == 1 ? .max : nil)
                rect = SelectionGeometry.resized(original, handle: grip, to: grabbed, aspect: aspect, fromCenter: false, within: bounds)
            } else if let handle, case .box(let fx, let fy) = handle {
                var grabbed = clamp(point, to: bounds)
                if fx != 0.5 { grabbed.x = snapX(grabbed.x) }
                if fy != 0.5 { grabbed.y = snapY(grabbed.y) }
                rect = resizedRect(original, handle: handle, to: grabbed)
            } else {
                rect = original.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
                if let shift = EdgeSnap.shift(low: rect.minX, high: rect.maxX, guides: guides.x, within: reach) {
                    rect.origin.x += shift.offset
                    cropSnap.x = shift.guide
                }
                if let shift = EdgeSnap.shift(low: rect.minY, high: rect.maxY, guides: guides.y, within: reach) {
                    rect.origin.y += shift.offset
                    cropSnap.y = shift.guide
                }
                rect.origin.x = min(max(rect.minX, bounds.minX), bounds.maxX - rect.width)
                rect.origin.y = min(max(rect.minY, bounds.minY), bounds.maxY - rect.height)
            }
            cropDraft = rect.intersection(bounds)
            needsDisplay = true
        case .marquee(let origin, _, let base):
            let rect = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y), width: abs(point.x - origin.x), height: abs(point.y - origin.y))
            model.selectedIDs = base.union(model.document.ids(intersecting: rect))
            self.drag = .marquee(origin: origin, current: point, base: base)
            needsDisplay = true
        case .pan(let origin, let offset):
            guard !model.zoomsToFit else { return }
            let target = CGPoint(x: offset.x + location.x - origin.x, y: offset.y + location.y - origin.y)
            panOffset = CanvasViewport.clampedOffset(target, content: content.size, zoom: customZoom, view: bounds.size, margin: canvasMargin)
            viewportChanged()
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            rawStroke = []
            updateHover(at: convert(event.locationInWindow, from: nil), modifiers: event.modifierFlags)
        }
        guard let drag else { return }
        switch drag {
        case .create(let id):
            guard let item = model.document.items.first(where: { $0.id == id }) else { return }
            let tooSmall: Bool = switch item.kind {
            case .pen, .highlighter: false
            case .arrow, .line: hypot(item.end.x - item.start.x, item.end.y - item.start.y) < 3
            default: item.rect.width < 3 || item.rect.height < 3
            }
            if tooSmall {
                model.document.items.removeAll { $0.id == id }
                model.discardCheckpointIfUnchanged()
            }
        case .resize:
            model.discardCheckpointIfUnchanged()
        case .crop:
            cropSnap = (nil, nil)
            needsDisplay = true
            if let draft = cropDraft, draft.width < 4 || draft.height < 4 {
                cropDraft = model.document.crop ?? model.document.canvasRect
                needsDisplay = true
            }
        case .move(_, let originals, _, let duplicatedFrom):
            if let duplicatedFrom, model.selectedItems == originals {
                model.document.remove(model.selectedIDs)
                model.selectedIDs = duplicatedFrom
                model.discardCheckpointIfUnchanged()
            }
        case .marquee:
            needsDisplay = true
        case .pan:
            break
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard model.tool != .crop, textView == nil else { return nil }
        let g = geometry
        if let hit = item(at: documentPoint(convert(event.locationInWindow, from: nil), g), g) {
            if model.tool != .select { model.tool = .select }
            if !model.selectedIDs.contains(hit.id) { model.selectedIDs = [hit.id] }
        }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            menu.addItem(item)
        }
        add("Cut", #selector(cut(_:)), "x")
        add("Copy", #selector(copy(_:)), "c")
        add("Paste", #selector(paste(_:)), "v")
        add("Duplicate", #selector(duplicate(_:)), "d")
        add("Delete", #selector(delete(_:)), "\u{8}", [])
        menu.addItem(.separator())
        add("Bring to Front", #selector(bringToFront(_:)), "]", [.command, .shift])
        add("Bring Forward", #selector(bringForward(_:)), "]")
        add("Send Backward", #selector(sendBackward(_:)), "[")
        add("Send to Back", #selector(sendToBack(_:)), "[", [.command, .shift])
        menu.addItem(.separator())
        add("Select All", #selector(selectAll(_:)), "a")
        menu.addItem(.separator())
        add("Rotate Left", #selector(rotateLeft(_:)), "l")
        add("Rotate Right", #selector(rotateRight(_:)), "r")
        add("Flip Horizontal", #selector(flipHorizontal(_:)))
        add("Flip Vertical", #selector(flipVertical(_:)))
        return menu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(paste(_:)): model.canPaste
        case #selector(selectAll(_:)): !model.document.items.isEmpty
        case #selector(bringToFront(_:)): model.canArrange(.front)
        case #selector(bringForward(_:)): model.canArrange(.forward)
        case #selector(sendBackward(_:)): model.canArrange(.backward)
        case #selector(sendToBack(_:)): model.canArrange(.back)
        case #selector(rotateLeft(_:)), #selector(rotateRight(_:)), #selector(flipHorizontal(_:)), #selector(flipVertical(_:)): true
        default: !model.selectedIDs.isEmpty
        }
    }

    @objc func cut(_ sender: Any?) { model.cutSelection() }
    @objc func copy(_ sender: Any?) { model.copySelection() }
    @objc func paste(_ sender: Any?) { model.paste() }
    @objc func duplicate(_ sender: Any?) { model.duplicateSelection() }
    @objc func delete(_ sender: Any?) { model.deleteSelected() }
    @objc override func selectAll(_ sender: Any?) { model.selectAll() }
    @objc func bringToFront(_ sender: Any?) { model.arrangeSelection(.front) }
    @objc func bringForward(_ sender: Any?) { model.arrangeSelection(.forward) }
    @objc func sendBackward(_ sender: Any?) { model.arrangeSelection(.backward) }
    @objc func sendToBack(_ sender: Any?) { model.arrangeSelection(.back) }
    @objc func rotateLeft(_ sender: Any?) { turn(.rotateLeft) }
    @objc func rotateRight(_ sender: Any?) { turn(.rotateRight) }
    @objc func flipHorizontal(_ sender: Any?) { turn(.flipHorizontal) }
    @objc func flipVertical(_ sender: Any?) { turn(.flipVertical) }

    /// Turns the whole picture; a crop being drawn is applied first, so the box turns with the image.
    func turn(_ turn: CanvasTurn) {
        endTextEditing()
        if model.tool == .crop { applyCrop() }
        model.turn(turn)
    }

    // MARK: Dropping pictures

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepts = textView == nil && LayerPictures.canRead(sender.draggingPasteboard)
        if accepts != isDropTarget {
            isDropTarget = accepts
            needsDisplay = true
        }
        return accepts ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
        needsDisplay = true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDropTarget = false
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        needsDisplay = true
        return insertImages(from: sender.draggingPasteboard, atWindowPoint: sender.draggingLocation)
    }

    /// Lays the pasteboard's pictures on the canvas where they were dropped, as image layers.
    @discardableResult
    func insertImages(from pasteboard: NSPasteboard, atWindowPoint location: NSPoint) -> Bool {
        guard LayerPictures.canRead(pasteboard) else { return false }
        if model.tool == .crop { applyCrop() }
        let point = documentPoint(convert(location, from: nil), geometry)
        LayerPictures.importImages(from: pasteboard) { [weak self] imported in
            guard let self else { return }
            guard !imported.isEmpty else {
                HUD.show("Couldn't add that picture", symbol: "exclamationmark.triangle")
                return
            }
            self.model.insertImageLayers(imported, at: point)
            self.window?.makeFirstResponder(self)
        }
        return true
    }

    /// snap is how close, in document points, the bend handle must come to the straight line to straighten the arrow.
    private func resized(_ original: AnnotationItem, handle: Handle, to point: CGPoint, shift: Bool, snap: CGFloat) -> AnnotationItem {
        var item = original
        switch handle {
        case .start:
            item.start = shift ? constrainAngle(from: original.end, to: point) : point
            item.control = original.control.map { ArrowGeometry.remap($0, from: (original.start, original.end), to: (item.start, item.end)) }
        case .end:
            item.end = shift ? constrainAngle(from: original.start, to: point) : point
            item.control = original.control.map { ArrowGeometry.remap($0, from: (original.start, original.end), to: (item.start, item.end)) }
        case .control:
            var target = point
            if shift {
                let dx = original.end.x - original.start.x, dy = original.end.y - original.start.y
                let lengthSquared = max(dx * dx + dy * dy, 0.0001)
                let across = ((point.x - original.start.x) * -dy + (point.y - original.start.y) * dx) / lengthSquared
                target = CGPoint(x: (original.start.x + original.end.x) / 2 - dy * across, y: (original.start.y + original.end.y) / 2 + dx * across)
            }
            let straight = distance(from: target, toSegment: original.start, original.end) <= snap
            item.control = straight ? nil : ArrowGeometry.control(through: target, start: original.start, end: original.end)
        case .box:
            if item.kind.isFreehand {
                let old = AnnotationRenderer.pointsBounds(original.points)
                let new = resizedRect(old, handle: handle, to: point)
                item.points = original.points.map { p in
                    CGPoint(
                        x: old.width > 0 ? new.minX + (p.x - old.minX) * new.width / old.width : p.x,
                        y: old.height > 0 ? new.minY + (p.y - old.minY) * new.height / old.height : p.y
                    )
                }
            } else {
                var rect = resizedRect(original.rect, handle: handle, to: point)
                if item.kind == .image, !shift, case .box(let fx, let fy) = handle, fx != 0.5, fy != 0.5 {
                    rect = keepingAspect(rect, of: original.rect, fx: fx, fy: fy)
                } else if item.kind != .image, shift, case .box(let fx, let fy) = handle, fx != 0.5, fy != 0.5 {
                    let side = max(rect.width, rect.height)
                    rect = CGRect(
                        x: fx == 0 ? rect.maxX - side : rect.minX, y: fy == 0 ? rect.maxY - side : rect.minY,
                        width: side, height: side
                    )
                }
                item.start = rect.origin
                item.end = CGPoint(x: rect.maxX, y: rect.maxY)
            }
        }
        return item
    }

    /// A picture dragged by a corner keeps its shape, growing from the opposite corner.
    private func keepingAspect(_ rect: CGRect, of original: CGRect, fx: CGFloat, fy: CGFloat) -> CGRect {
        guard original.width > 0, original.height > 0 else { return rect }
        let factor = max(rect.width / original.width, rect.height / original.height, 4 / min(original.width, original.height))
        let size = CGSize(width: original.width * factor, height: original.height * factor)
        let anchor = CGPoint(x: fx == 0 ? original.maxX : original.minX, y: fy == 0 ? original.maxY : original.minY)
        return CGRect(x: fx == 0 ? anchor.x - size.width : anchor.x, y: fy == 0 ? anchor.y - size.height : anchor.y, width: size.width, height: size.height)
    }

    private func resizedRect(_ rect: CGRect, handle: Handle, to point: CGPoint) -> CGRect {
        guard case .box(let fx, let fy) = handle else { return rect }
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if fx == 0 { minX = point.x } else if fx == 1 { maxX = point.x }
        if fy == 0 { minY = point.y } else if fy == 1 { maxY = point.y }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }

    private func constrainAngle(from start: CGPoint, to point: CGPoint) -> CGPoint {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        let length = hypot(dx, dy)
        return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
    }

    private func constrainSquare(from start: CGPoint, to point: CGPoint) -> CGPoint {
        let side = max(abs(point.x - start.x), abs(point.y - start.y))
        return CGPoint(x: start.x + (point.x < start.x ? -side : side), y: start.y + (point.y < start.y ? -side : side))
    }

    private func clamp(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, rect.minX), rect.maxX), y: min(max(point.y, rect.minY), rect.maxY))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 49:
            if !isSpaceDown {
                isSpaceDown = true
                window?.invalidateCursorRects(for: self)
                if drag == nil { NSCursor.openHand.set() }
            }
            return
        case 51, 117:
            model.deleteSelected()
            return
        case 36, 76:
            if model.tool == .crop {
                applyCrop()
            } else if let item = model.selectedItem, item.kind == .text {
                beginTextEditing(item.id, isNew: false)
            }
            return
        case 53:
            if model.tool == .crop {
                model.tool = .select
            } else {
                model.selectedIDs = []
            }
            return
        case 48:
            cycleSelection(backwards: event.modifierFlags.contains(.shift))
            return
        case 123, 124, 125, 126:
            nudge(event)
            return
        default:
            break
        }
        if modifiers.isEmpty, let character = event.charactersIgnoringModifiers?.lowercased().first,
           let tool = EditorTool.forShortcut(character) {
            model.tool = tool
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        guard event.keyCode == 49 else { return super.keyUp(with: event) }
        isSpaceDown = false
        window?.invalidateCursorRects(for: self)
        if drag == nil, let window { updateHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), modifiers: event.modifierFlags) }
    }

    private func nudge(_ event: NSEvent) {
        guard !model.selectedIDs.isEmpty else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta: CGVector = switch event.keyCode {
        case 123: CGVector(dx: -step, dy: 0)
        case 124: CGVector(dx: step, dy: 0)
        case 125: CGVector(dx: 0, dy: step)
        default: CGVector(dx: 0, dy: -step)
        }
        model.nudgeSelection(by: delta, continuing: event.isARepeat)
    }

    private func cycleSelection(backwards: Bool) {
        let items = model.document.items
        guard !items.isEmpty else { return }
        if model.tool != .select { model.tool = .select }
        let current = model.selectedID.flatMap { id in items.firstIndex { $0.id == id } }
        let next: Int = switch current {
        case nil: backwards ? items.count - 1 : 0
        case let index?: (index + (backwards ? items.count - 1 : 1)) % items.count
        }
        model.selectedID = items[next].id
    }

    // MARK: Crop

    private func toolChanged(from old: EditorTool) {
        if textView != nil { endTextEditing() }
        if model.tool == .crop {
            cropDraft = model.document.crop?.standardized ?? model.document.canvasRect
            model.cropAspect = .free
            cropAspectValue = nil
        } else if old == .crop {
            cropDraft = nil
        }
        hoveredID = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func applyCrop() {
        guard model.tool == .crop, let draft = cropDraft else { return }
        let rect = CGRect(x: draft.minX.rounded(), y: draft.minY.rounded(), width: draft.width.rounded(), height: draft.height.rounded())
            .intersection(model.document.canvasRect)
        let crop: CGRect? = rect == model.document.canvasRect || rect.width < 1 || rect.height < 1 ? nil : rect
        if crop != model.document.crop {
            model.checkpoint()
            model.document.crop = crop
        }
        model.tool = .select
    }

    func cancelCrop() {
        guard model.tool == .crop else { return }
        model.tool = .select
    }

    /// Reshapes the crop box to the aspect around its centre, as large as the image allows.
    func setCropAspect(_ aspect: CropAspect) {
        guard model.tool == .crop else { return }
        let bounds = model.document.canvasRect
        let draft = cropDraft ?? bounds
        model.cropAspect = aspect
        cropAspectValue = switch aspect {
        case .free: nil
        case .original: Double(bounds.width / max(bounds.height, 1))
        case .ratio(let ratio): ratio.value(matching: draft.size)
        }
        if let value = cropAspectValue {
            let fitted = SelectionGeometry.reshaped(bounds, aspect: value, within: bounds)
            let centered = fitted.offsetBy(dx: draft.midX - fitted.midX, dy: draft.midY - fitted.midY)
            cropDraft = SelectionGeometry.moved(centered, by: .zero, within: bounds)
        }
        needsDisplay = true
    }

    /// Where crop edges snap: the image's sides and middle, its own edges once they're found, and every annotation's sides.
    private func cropGuides() -> (x: [CGFloat], y: [CGFloat]) {
        let bounds = model.document.bounds
        let canvas = model.document.canvasRect
        var x: [CGFloat] = [0, bounds.midX, bounds.width, canvas.minX, canvas.maxX]
        var y: [CGFloat] = [0, bounds.midY, bounds.height, canvas.minY, canvas.maxY]
        if let edges = model.imageEdges {
            x += edges.vertical
            y += edges.horizontal
        }
        for item in model.document.items {
            let box = AnnotationRenderer.bounds(of: item)
            guard !box.isNull, box.width > 0 || box.height > 0 else { continue }
            x += [box.minX, box.maxX]
            y += [box.minY, box.maxY]
        }
        return (x, y)
    }

    #if DEBUG
    /// The crop draft and the guides it snapped to, for self-tests.
    var debugCrop: (draft: CGRect?, snapX: CGFloat?, snapY: CGFloat?) { (cropDraft, cropSnap.x, cropSnap.y) }

    func debugShowCropGuide(x: CGFloat?, y: CGFloat?) {
        cropSnap = (x, y)
        needsDisplay = true
    }

    /// Drags the crop box in document points, with Command held when free is set.
    func debugDragCrop(from start: CGPoint, to end: CGPoint, free: Bool = false) {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: debugWindowPoint(forDocument: point), modifierFlags: free ? [.command] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            )!
        }
        mouseDown(with: event(.leftMouseDown, start))
        for step in 1...6 {
            let t = CGFloat(step) / 6
            mouseDragged(with: event(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)))
        }
    }

    func debugEndCropDrag(at point: CGPoint) {
        mouseUp(with: NSEvent.mouseEvent(
            with: .leftMouseUp, location: debugWindowPoint(forDocument: point), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        )!)
    }
    #endif

    /// Debug hook so the crop overlay can be shown with a chosen rect.
    func setCropDraft(_ rect: CGRect) {
        cropDraft = rect
        needsDisplay = true
    }

    // MARK: Text editing

    func beginTextEditing(_ id: UUID, isNew: Bool) {
        guard let item = model.document.items.first(where: { $0.id == id }) else { return }
        if !isNew { model.checkpoint() }
        editingIsNew = isNew
        model.selectedID = id
        model.editingID = id

        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerCurve = .continuous
        let textView = NSTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = item.text
        textView.delegate = self
        container.addSubview(textView)
        addSubview(container)
        self.textContainer = container
        self.textView = textView
        styleTextEditor()
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    /// The canvas draws the text through the renderer as it's typed, so every style looks exactly as it exports.
    /// The text view on top supplies the caret, the selection and input, with its own glyphs left clear.
    private func styleTextEditor() {
        guard let container = textContainer, let textView, let id = model.editingID,
              let item = model.document.items.first(where: { $0.id == id }) else { return }
        let font = AnnotationRenderer.textFont(size: item.fontSize * geometry.zoom, weight: item.fontWeight) as NSFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch item.textAlignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.clear, .paragraphStyle: paragraph]
        textView.font = font
        textView.typingAttributes = attributes
        if let storage = textView.textStorage {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
        let caret = item.textStyle == .outlined ? AnnotationRenderer.contrastingColor(for: item.color) : AnnotationRenderer.textInkColor(of: item)
        textView.insertionPointColor = NSColor(cgColor: caret.withAlpha(1).cgColor)
        textView.selectedTextAttributes = [.backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.28)]
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.layer?.borderWidth = item.textStyle.hasPlate ? 0 : 1
        container.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        repositionTextEditor()
    }

    private func repositionTextEditor() {
        guard let container = textContainer, let textView, let id = model.editingID,
              var item = model.document.items.first(where: { $0.id == id }) else { return }
        let g = geometry
        item.text = textView.string
        let box = viewRect(AnnotationRenderer.textBounds(of: item), g)
        container.frame = box.insetBy(dx: 0, dy: 0)
        container.layer?.cornerRadius = item.textStyle.hasPlate ? AnnotationRenderer.plateRadius(of: item, box: AnnotationRenderer.textBounds(of: item)) * g.zoom : 3
        let insets = AnnotationRenderer.textInsets(fontSize: item.fontSize)
        textView.textContainerInset = NSSize(width: insets.width * g.zoom, height: insets.height * g.zoom)
        textView.frame = container.bounds
    }

    func textDidChange(_ notification: Notification) {
        if let id = model.editingID, let textView {
            let text = textView.string
            model.updateItem(id) { $0.text = text }
        }
        repositionTextEditor()
    }

    func textDidEndEditing(_ notification: Notification) {
        endTextEditing()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing()
            return true
        }
        return false
    }

    func endTextEditing() {
        guard let textView, let id = model.editingID else { return }
        let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : textView.string
        self.textView = nil
        textView.delegate = nil
        textContainer?.removeFromSuperview()
        textContainer = nil
        if text.isEmpty {
            model.document.items.removeAll { $0.id == id }
        } else {
            model.updateItem(id) { $0.text = text }
        }
        model.discardCheckpointIfUnchanged()
        model.editingID = nil
        window?.makeFirstResponder(self)
    }

    var isEditingText: Bool { textView != nil }

    #if DEBUG
    var debugTextView: NSTextView? { textView }

    func debugWindowPoint(forDocument point: CGPoint) -> NSPoint {
        convert(viewPoint(point, geometry), to: nil)
    }

    func debugSetViewport(zoom: CGFloat, offset: CGPoint) {
        applyViewport(zoom: zoom, offset: offset, fit: false)
    }

    func debugMarquee(from start: CGPoint, to end: CGPoint) {
        drag = .marquee(origin: start, current: end, base: [])
        model.selectedIDs = Set(model.document.ids(intersecting: CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))))
        needsDisplay = true
    }

    func debugHover(_ id: UUID?) {
        hoveredID = id
        needsDisplay = true
    }
    #endif
}

extension NSColor {
    static let editorCanvasBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.11, alpha: 1) : NSColor(white: 0.9, alpha: 1)
    }
    static let editorCheckerLight = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.24, alpha: 1) : NSColor(white: 1, alpha: 1)
    }
    static let editorCheckerDark = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.19, alpha: 1) : NSColor(white: 0.88, alpha: 1)
    }
}
