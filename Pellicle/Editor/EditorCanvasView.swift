import Annotation
import AppKit

final class EditorCanvasView: NSView, NSTextViewDelegate {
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
        /// Fractions of the bounding box: 0, 0.5 or 1 on each axis.
        case box(CGFloat, CGFloat)
    }

    private enum Drag {
        case create(UUID)
        case move(UUID, last: CGPoint, moved: Bool)
        case resize(UUID, Handle, original: AnnotationItem)
        case crop(Handle?, origin: CGPoint, original: CGRect)
    }

    let model: EditorModel
    private var drag: Drag?
    private var cropDraft: CGRect?
    private var cachedImage: (cg: CGImage, ns: NSImage)?
    private var textContainer: NSView?
    private var textView: NSTextView?
    private var editingIsNew = false
    private let handleRadius: CGFloat = 5
    private let canvasMargin: CGFloat = 28

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        model.onCanvasChange = { [weak self] in self?.needsDisplay = true }
        model.onToolChange = { [weak self] old in self?.toolChanged(from: old) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let cursor: NSCursor = switch model.tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        repositionTextEditor()
    }

    // MARK: Geometry

    private var geometry: Geometry {
        let document = model.document
        let contentSize: CGSize
        let imageOffset: CGPoint
        let visibleOrigin: CGPoint
        if model.tool == .crop {
            contentSize = document.size
            imageOffset = .zero
            visibleOrigin = .zero
        } else {
            let layout = AnnotationRenderer.layout(for: document)
            contentSize = layout.canvasSize
            imageOffset = layout.imageRect.origin
            visibleOrigin = document.visibleRect.origin
        }
        let available = bounds.insetBy(dx: canvasMargin, dy: canvasMargin)
        var zoom: CGFloat = 1
        if contentSize.width > 0, contentSize.height > 0, available.width > 0, available.height > 0 {
            zoom = min(1, available.width / contentSize.width, available.height / contentSize.height)
        }
        let size = CGSize(width: contentSize.width * zoom, height: contentSize.height * zoom)
        let origin = CGPoint(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded())
        return Geometry(zoom: zoom, contentRect: CGRect(origin: origin, size: size), imageOffset: imageOffset, visibleOrigin: visibleOrigin)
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
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        if !model.document.style.enabled || model.tool == .crop { shadow.set() }
        drawCheckerboard(in: g.contentRect)
        NSGraphicsContext.restoreGraphicsState()

        if let image = currentImage() {
            image.draw(in: g.contentRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }

        if model.tool == .crop {
            drawCropOverlay(g)
        } else if let item = model.selectedItem, model.editingID == nil {
            drawSelection(item, g)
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

    private func drawSelection(_ item: AnnotationItem, _ g: Geometry) {
        let accent = NSColor.controlAccentColor
        if !item.kind.isSegment {
            let outline = NSBezierPath(rect: viewRect(AnnotationRenderer.bounds(of: item), g).insetBy(dx: -3, dy: -3))
            outline.lineWidth = 1
            outline.setLineDash([4, 3], count: 2, phase: 0)
            accent.withAlphaComponent(0.9).setStroke()
            outline.stroke()
        }
        for (_, point) in handles(for: item) {
            drawHandle(at: viewPoint(point, g))
        }
    }

    private func drawHandle(at point: CGPoint) {
        let rect = CGRect(x: point.x - handleRadius, y: point.y - handleRadius, width: handleRadius * 2, height: handleRadius * 2)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 2
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSGraphicsContext.restoreGraphicsState()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
        ring.lineWidth = 1.5
        NSColor.controlAccentColor.setStroke()
        ring.stroke()
    }

    private func drawCropOverlay(_ g: Geometry) {
        let crop = cropDraft ?? model.document.bounds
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
        for (_, point) in boxHandles(crop) {
            drawHandle(at: viewPoint(point, g))
        }

        let scale = model.document.scale
        let label = "\(Int((crop.width * scale).rounded())) × \(Int((crop.height * scale).rounded()))  ·  Return to apply"
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (label as NSString).size(withAttributes: attributes)
        let pill = CGRect(x: rect.midX - size.width / 2 - 8, y: max(g.contentRect.minY + 6, rect.minY - size.height - 14), width: size.width + 16, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        (label as NSString).draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 3), withAttributes: attributes)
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
        case .arrow, .line:
            return [(.start, item.start), (.end, item.end)]
        case .rectangle, .ellipse, .pixelate, .blur, .spotlight:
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
                return distance(from: point, toSegment: item.start, item.end) <= reach + tolerance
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

    override func mouseDown(with event: NSEvent) {
        if textView != nil {
            endTextEditing()
            return
        }
        window?.makeFirstResponder(self)
        let g = geometry
        let location = convert(event.locationInWindow, from: nil)
        let point = documentPoint(location, g)

        if model.tool == .crop {
            let crop = cropDraft ?? model.document.bounds
            if let handle = handle(at: location, in: boxHandles(crop), g) {
                drag = .crop(handle, origin: point, original: crop)
            } else if crop.contains(point) {
                drag = .crop(nil, origin: point, original: crop)
            } else {
                let start = clamp(point, to: model.document.bounds)
                drag = .crop(.box(1, 1), origin: start, original: CGRect(origin: start, size: .zero))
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
            if let hit = item(at: point, g) {
                model.selectedID = hit.id
                if event.clickCount == 2, hit.kind == .text {
                    beginTextEditing(hit.id, isNew: false)
                    return
                }
                drag = .move(hit.id, last: point, moved: false)
            } else {
                model.selectedID = nil
            }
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
            drag = .move(item.id, last: point, moved: true)
        default:
            guard let kind = model.tool.kind else { return }
            model.checkpoint()
            let item = model.makeItem(kind, at: point)
            model.document.items.append(item)
            model.selectedID = item.id
            drag = .create(item.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let g = geometry
        let point = documentPoint(convert(event.locationInWindow, from: nil), g)
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .create(let id):
            model.updateItem(id) { item in
                switch item.kind {
                case .arrow, .line:
                    item.end = shift ? constrainAngle(from: item.start, to: point) : point
                case .pen:
                    if let last = item.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 / g.zoom {
                        item.points.append(point)
                    }
                case .highlighter:
                    if shift {
                        item.points = [item.start, constrainAngle(from: item.start, to: point)]
                    } else if let last = item.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 / g.zoom {
                        item.points.append(point)
                    }
                default:
                    item.end = shift ? constrainSquare(from: item.start, to: point) : point
                }
            }
        case .move(let id, let last, let moved):
            if !moved { model.checkpoint() }
            model.updateItem(id) { $0.offset(by: CGVector(dx: point.x - last.x, dy: point.y - last.y)) }
            self.drag = .move(id, last: point, moved: true)
        case .resize(let id, let handle, let original):
            model.updateItem(id) { item in
                item = resized(original, handle: handle, to: point, shift: shift)
            }
        case .crop(let handle, let origin, let original):
            let bounds = model.document.bounds
            var rect: CGRect
            if let handle {
                rect = resizedRect(original, handle: handle, to: clamp(point, to: bounds))
            } else {
                rect = original.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
                rect.origin.x = min(max(rect.minX, 0), bounds.width - rect.width)
                rect.origin.y = min(max(rect.minY, 0), bounds.height - rect.height)
            }
            cropDraft = rect.intersection(bounds)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil }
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
            if let draft = cropDraft, draft.width < 4 || draft.height < 4 {
                cropDraft = model.document.crop ?? model.document.bounds
                needsDisplay = true
            }
        case .move:
            break
        }
    }

    private func resized(_ original: AnnotationItem, handle: Handle, to point: CGPoint, shift: Bool) -> AnnotationItem {
        var item = original
        switch handle {
        case .start:
            item.start = shift ? constrainAngle(from: original.end, to: point) : point
        case .end:
            item.end = shift ? constrainAngle(from: original.start, to: point) : point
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
                if shift, case .box(let fx, let fy) = handle, fx != 0.5, fy != 0.5 {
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
        case 51, 117:
            model.deleteSelected()
            return
        case 36, 76:
            if model.tool == .crop { applyCrop() }
            return
        case 53:
            if model.tool == .crop {
                model.tool = .select
            } else {
                model.selectedID = nil
            }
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

    private func nudge(_ event: NSEvent) {
        guard let id = model.selectedID else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta: CGVector = switch event.keyCode {
        case 123: CGVector(dx: -step, dy: 0)
        case 124: CGVector(dx: step, dy: 0)
        case 125: CGVector(dx: 0, dy: step)
        default: CGVector(dx: 0, dy: -step)
        }
        model.checkpoint()
        model.updateItem(id) { $0.offset(by: delta) }
    }

    // MARK: Crop

    private func toolChanged(from old: EditorTool) {
        if textView != nil { endTextEditing() }
        if model.tool == .crop {
            cropDraft = model.document.crop?.standardized ?? model.document.bounds
        } else if old == .crop {
            cropDraft = nil
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func applyCrop() {
        guard model.tool == .crop, let draft = cropDraft else { return }
        let rect = CGRect(x: draft.minX.rounded(), y: draft.minY.rounded(), width: draft.width.rounded(), height: draft.height.rounded())
            .intersection(model.document.bounds)
        let crop: CGRect? = rect == model.document.bounds || rect.width < 1 || rect.height < 1 ? nil : rect
        if crop != model.document.crop {
            model.checkpoint()
            model.document.crop = crop
        }
        model.tool = .select
    }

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

    private func styleTextEditor() {
        guard let container = textContainer, let textView, let id = model.editingID,
              let item = model.document.items.first(where: { $0.id == id }) else { return }
        let zoom = geometry.zoom
        let textColor = item.textBackground ? AnnotationRenderer.contrastingColor(for: item.color) : item.color
        textView.font = NSFont.systemFont(ofSize: item.fontSize * zoom, weight: .bold)
        textView.textColor = NSColor(cgColor: textColor.cgColor)
        textView.insertionPointColor = NSColor(cgColor: textColor.cgColor)
        if item.textBackground {
            container.layer?.backgroundColor = item.color.cgColor
            container.layer?.borderWidth = 0
        } else {
            container.layer?.backgroundColor = NSColor.clear.cgColor
            container.layer?.borderWidth = 1
            container.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        }
        repositionTextEditor()
    }

    private func repositionTextEditor() {
        guard let container = textContainer, let textView, let id = model.editingID,
              var item = model.document.items.first(where: { $0.id == id }) else { return }
        let g = geometry
        item.text = textView.string
        let box = viewRect(AnnotationRenderer.textBounds(of: item), g)
        container.frame = box.insetBy(dx: 0, dy: 0)
        container.layer?.cornerRadius = item.textBackground ? min(box.height / 2, item.fontSize * 0.5 * g.zoom) : 3
        let insets = AnnotationRenderer.textInsets(fontSize: item.fontSize)
        textView.textContainerInset = NSSize(width: insets.width * g.zoom, height: insets.height * g.zoom)
        textView.frame = container.bounds
    }

    func textDidChange(_ notification: Notification) {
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
