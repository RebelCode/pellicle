import AppKit
import AVFoundation
import Trimming

/// Filmstrip with in and out handles and a playhead. While a handle or the playhead is dragged, a time bubble
/// floats above the strip, outside the view's bounds, so the row reserves no space for it.
final class VideoTimelineView: NSView {
    static let stripLane: CGFloat = 52
    /// The trim handles' width, which insets the filmstrip on both sides; the zoom lane lines up with it.
    static let handleWidth: CGFloat = 14

    private enum Part {
        case start, end, playhead
    }

    private let model: VideoEditorModel
    private let handleWidth = VideoTimelineView.handleWidth
    private let border: CGFloat = 3
    private var thumbnails: [(time: Double, image: CGImage)] = []
    private var thumbnailCount = 0
    private var thumbnailTask: Task<Void, Never>?
    private var dragging: Part?
    private var dragOffset: CGFloat = 0
    private var wasPlaying = false
    private var hovered: Part?
    private var hoverX: CGFloat?
    private let bubble = CALayer()
    private let bubbleText = CATextLayer()

    init(model: VideoEditorModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = false
        bubble.isHidden = true
        bubbleText.alignmentMode = .center
        bubble.addSublayer(bubbleText)
        layer?.addSublayer(bubble)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Timeline")
        track()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Redraws whenever the playhead, the trim or the export state changes.
    private func track() {
        withObservationTracking {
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

    private var stripRect: NSRect {
        NSRect(x: handleWidth, y: border, width: max(0, bounds.width - handleWidth * 2), height: Self.stripLane - border * 2)
    }

    private var scale: TimelineScale {
        let strip = stripRect
        return TimelineScale(minX: strip.minX, width: strip.width, duration: model.duration)
    }

    private func x(_ time: Double) -> CGFloat { CGFloat(scale.x(for: time)) }

    private func handleRect(_ part: Part) -> NSRect {
        let strip = stripRect
        switch part {
        case .start: return NSRect(x: x(model.trim.start) - handleWidth, y: 0, width: handleWidth, height: Self.stripLane)
        case .end: return NSRect(x: x(model.trim.end), y: 0, width: handleWidth, height: Self.stripLane)
        case .playhead: return NSRect(x: x(model.currentTime) - 5, y: strip.minY, width: 10, height: strip.height)
        }
    }

    private func part(at point: NSPoint) -> Part? {
        guard point.y <= Self.stripLane else { return nil }
        let start = handleRect(.start).insetBy(dx: -4, dy: 0)
        let end = handleRect(.end).insetBy(dx: -4, dy: 0)
        // When the handles nearly touch, the closer one wins.
        if start.contains(point) && end.contains(point) {
            return abs(point.x - start.maxX) <= abs(point.x - end.minX) ? .start : .end
        }
        if start.contains(point) { return .start }
        if end.contains(point) { return .end }
        if stripRect.insetBy(dx: 0, dy: -border).contains(point) { return .playhead }
        return nil
    }

    // MARK: Thumbnails

    override func layout() {
        super.layout()
        let strip = stripRect
        guard strip.width > 0, model.pixelSize.height > 0 else { return }
        let thumbWidth = strip.height * model.pixelSize.width / model.pixelSize.height
        let count = scale.thumbnailCount(thumbnailWidth: Double(max(thumbWidth, 24)))
        guard count != thumbnailCount else { return }
        thumbnailCount = count
        loadThumbnails(count: count, size: CGSize(width: thumbWidth * 2, height: strip.height * 2))
    }

    private func loadThumbnails(count: Int, size: CGSize) {
        thumbnailTask?.cancel()
        let times = scale.thumbnailTimes(count: count)
        let asset = model.asset
        let tolerance = CMTime(seconds: model.duration / Double(count) / 2, preferredTimescale: 600)
        thumbnailTask = Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = size
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            var fresh: [(time: Double, image: CGImage)] = []
            for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
                guard !Task.isCancelled, let self else { return }
                guard case .success(let requested, let image, _) = result else { continue }
                fresh.append((requested.seconds, image))
                if fresh.count == 1 || fresh.count == times.count || fresh.count % 4 == 0 {
                    thumbnails = merged(fresh)
                    needsDisplay = true
                }
            }
        }
    }

    /// New frames replace old ones as they arrive; old ones fill the gaps so a resize never flashes empty slots.
    private func merged(_ fresh: [(time: Double, image: CGImage)]) -> [(time: Double, image: CGImage)] {
        guard let last = fresh.last?.time else { return thumbnails }
        return (fresh + thumbnails.filter { $0.time > last }).sorted { $0.time < $1.time }
    }

    private func thumbnail(near time: Double) -> CGImage? {
        thumbnails.min { abs($0.time - time) < abs($1.time - time) }?.image
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let strip = stripRect
        let stripPath = CGPath(roundedRect: strip, cornerWidth: 5, cornerHeight: 5, transform: nil)
        let start = x(model.trim.start)
        let end = x(model.trim.end)
        let accent = NSColor.controlAccentColor
        let handleColor = model.isExporting ? NSColor.tertiaryLabelColor : accent

        context.saveGState()
        context.addPath(stripPath)
        context.clip()
        NSColor.quaternaryLabelColor.setFill()
        context.fill(strip)
        if thumbnailCount > 0 {
            let slot = strip.width / CGFloat(thumbnailCount)
            let thumbWidth = strip.height * model.pixelSize.width / max(model.pixelSize.height, 1)
            for (index, time) in scale.thumbnailTimes(count: thumbnailCount).enumerated() {
                guard let image = thumbnail(near: time) else { continue }
                let cell = NSRect(x: strip.minX + slot * CGFloat(index), y: strip.minY, width: slot, height: strip.height)
                context.saveGState()
                context.clip(to: cell)
                context.interpolationQuality = .high
                context.draw(image, in: NSRect(x: cell.midX - thumbWidth / 2, y: cell.minY, width: thumbWidth, height: cell.height))
                context.restoreGState()
            }
        }
        NSColor.black.withAlphaComponent(0.55).setFill()
        context.fill(NSRect(x: strip.minX, y: strip.minY, width: max(0, start - strip.minX), height: strip.height))
        context.fill(NSRect(x: end, y: strip.minY, width: max(0, strip.maxX - end), height: strip.height))
        context.restoreGState()

        // A hairline keeps the strip's edge visible against similar-coloured frames.
        context.addPath(CGPath(roundedRect: strip.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 5, cornerHeight: 5, transform: nil))
        NSColor.separatorColor.setStroke()
        context.setLineWidth(0.5)
        context.strokePath()

        if let hoverX, dragging == nil, hoverX > start, hoverX < end {
            NSColor.white.withAlphaComponent(0.55).setFill()
            context.fill(NSRect(x: (hoverX - 0.5).rounded(), y: strip.minY, width: 1, height: strip.height))
        }

        // The selection frame: handles on both sides joined by a border above and below, with the kept part cut out.
        let outer = NSRect(x: start - handleWidth, y: 0, width: end - start + handleWidth * 2, height: Self.stripLane)
        let inner = NSRect(x: start, y: border, width: end - start, height: Self.stripLane - border * 2)
        let frame = CGMutablePath()
        frame.addPath(CGPath(roundedRect: outer, cornerWidth: 7, cornerHeight: 7, transform: nil))
        frame.addPath(CGPath(roundedRect: inner, cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 2, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        context.addPath(frame)
        handleColor.setFill()
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        for part in [Part.start, .end] {
            let rect = handleRect(part)
            let active = dragging == part || (dragging == nil && hovered == part)
            if active {
                let highlight = CGMutablePath()
                highlight.addPath(CGPath(roundedRect: outer, cornerWidth: 7, cornerHeight: 7, transform: nil))
                context.saveGState()
                context.addPath(highlight)
                context.clip()
                NSColor.white.withAlphaComponent(0.22).setFill()
                context.fill(rect)
                context.restoreGState()
            }
            let grip = NSRect(x: rect.midX - 1.25, y: rect.midY - 8, width: 2.5, height: 16)
            NSColor.white.withAlphaComponent(active ? 1 : 0.9).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1.25, yRadius: 1.25).fill()
        }

        if !model.isExporting {
            // Kept clear of the grips, so at an in or out point it reads as the playhead, not a third handle.
            let clearance: CGFloat = 4
            let low = start + clearance, high = end - clearance
            let playhead = low <= high ? min(max(x(model.currentTime), low), high) : (start + end) / 2
            drawPlayhead(in: context, at: playhead)
        }
        updateBubble(start: start, end: end)
    }

    private func drawPlayhead(in context: CGContext, at x: CGFloat) {
        let rect = NSRect(x: (x - 1.5).rounded(), y: 0.5, width: 3, height: Self.stripLane - 1)
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), xRadius: 2, yRadius: 2)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 2.5, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        NSColor.black.withAlphaComponent(0.35).setFill()
        outline.fill()
        context.restoreGState()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }

    /// The time at the dragged handle or playhead, inverted against the window so it reads as a callout in both appearances.
    private func updateBubble(start: CGFloat, end: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let dragging else {
            bubble.isHidden = true
            return
        }
        let time = dragging == .start ? model.trim.start : dragging == .end ? model.trim.end : model.currentTime
        let anchor = dragging == .start ? start - handleWidth / 2 : dragging == .end ? end + handleWidth / 2 : x(model.currentTime)
        let text = Timecode.string(time)
        let font = NSFont.monospacedDigitSystemFont(ofSize: Design.Typography.caption.size, weight: .semibold)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let height = Design.ControlHeight.mini - Design.Space.xxs
        let width = ceil(textSize.width) + Design.Space.md
        let originX = min(max(anchor - width / 2, 0), bounds.width - width).rounded()
        bubble.frame = CGRect(x: originX, y: Self.stripLane + Design.Space.xxs, width: width, height: height)
        bubble.cornerRadius = Design.Radius.capsule(height: height)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bubble.backgroundColor = NSColor.labelColor.withAlphaComponent(0.92).cgColor
            bubbleText.foregroundColor = NSColor.windowBackgroundColor.cgColor
        }
        bubbleText.string = text
        bubbleText.font = font
        bubbleText.fontSize = font.pointSize
        bubbleText.contentsScale = window?.backingScaleFactor ?? 2
        bubbleText.frame = CGRect(x: 0, y: ((height - ceil(textSize.height)) / 2).rounded(), width: width, height: ceil(textSize.height))
        bubble.isHidden = false
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(at point: NSPoint) {
        switch dragging ?? part(at: point) {
        case .start, .end: NSCursor.resizeLeftRight.set()
        default: NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let part = part(at: point)
        let newHover = part == .playhead ? point.x : nil
        if part != hovered || newHover != hoverX {
            hovered = part
            hoverX = newHover
            needsDisplay = true
        }
        updateCursor(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        hoverX = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !model.isExporting else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let part = part(at: point) else { return }
        dragging = part
        if part != .playhead { model.beginEdit() }
        wasPlaying = model.isPlaying
        model.pause()
        model.isScrubbing = true
        switch part {
        case .start: dragOffset = x(model.trim.start) - point.x
        case .end: dragOffset = x(model.trim.end) - point.x
        case .playhead:
            dragOffset = 0
            scrub(to: point.x)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        let time = scale.time(at: Double(point.x + dragOffset))
        switch dragging {
        case .start: model.setTrimStart(time)
        case .end: model.setTrimEnd(time)
        case .playhead: scrub(to: point.x)
        }
        updateCursor(at: point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let part = dragging else { return }
        if part != .playhead { model.endEdit() }
        dragging = nil
        model.isScrubbing = false
        if wasPlaying { model.play(rate: 1) }
        needsDisplay = true
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func scrub(to x: CGFloat) {
        model.seek(to: model.trim.clamp(scale.time(at: Double(x))))
    }

    override func accessibilityPerformIncrement() -> Bool {
        model.step(frames: 1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        model.step(frames: -1)
        return true
    }

    override func accessibilityValue() -> Any? {
        "\(Timecode.string(model.currentTime)), kept from \(Timecode.string(model.trim.start)) to \(Timecode.string(model.trim.end))"
    }

    #if DEBUG
    func debugShowDrag(_ name: String) {
        dragging = switch name {
        case "start": .start
        case "end": .end
        case "playhead": .playhead
        default: nil
        }
        hovered = dragging
        model.isScrubbing = dragging != nil
        needsDisplay = true
    }
    #endif
}
