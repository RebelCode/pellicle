import AppKit

/// The menu bar mark: the app icon's selection brackets around its tilted card, drawn on the point grid so
/// it stays crisp at menu bar size. While recording, the card becomes a red stop square, or orange pause
/// bars while paused, and the brackets take the menu bar's text colour.
enum StatusIcon {
    enum State {
        case idle, recording, paused
    }

    static let size = NSSize(width: 18, height: 18)

    private static let stroke: CGFloat = 1.5
    /// Bracket centre lines sit a quarter point off the grid so a 1.5pt stroke fills whole pixels at 2x.
    private static let edge: CGFloat = 1.75
    private static let arm: CGFloat = 4.25
    private static let bend: CGFloat = 2.5

    static func image(_ state: State) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            draw(state, in: rect)
            return true
        }
        image.isTemplate = state == .idle
        image.accessibilityDescription = switch state {
        case .idle: "Pellicle"
        case .recording: "Stop Recording"
        case .paused: "Recording paused"
        }
        return image
    }

    private static func draw(_ state: State, in rect: NSRect) {
        (state == .idle ? NSColor.black : NSColor.labelColor).setStroke()
        brackets(in: rect).stroke()
        let centre = NSPoint(x: rect.midX, y: rect.midY)
        switch state {
        case .idle:
            NSColor.black.setFill()
            card(centredAt: centre).fill()
        case .recording:
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: NSRect(x: centre.x - 3, y: centre.y - 3, width: 6, height: 6), xRadius: 1.5, yRadius: 1.5).fill()
        case .paused:
            NSColor.systemOrange.setFill()
            for x in [centre.x - 3, centre.x + 1] {
                NSBezierPath(roundedRect: NSRect(x: x, y: centre.y - 3, width: 2, height: 6), xRadius: 0.75, yRadius: 0.75).fill()
            }
        }
    }

    private static func brackets(in rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = stroke
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let near = edge
        let far = rect.width - edge
        let corners: [(NSPoint, CGFloat, CGFloat)] = [
            (NSPoint(x: near, y: near), 1, 1),
            (NSPoint(x: far, y: near), -1, 1),
            (NSPoint(x: far, y: far), -1, -1),
            (NSPoint(x: near, y: far), 1, -1),
        ]
        for (corner, dx, dy) in corners {
            path.move(to: NSPoint(x: corner.x, y: corner.y + dy * arm))
            path.line(to: NSPoint(x: corner.x, y: corner.y + dy * bend))
            path.curve(
                to: NSPoint(x: corner.x + dx * bend, y: corner.y),
                controlPoint1: NSPoint(x: corner.x, y: corner.y + dy * bend * 0.45),
                controlPoint2: NSPoint(x: corner.x + dx * bend * 0.45, y: corner.y)
            )
            path.line(to: NSPoint(x: corner.x + dx * arm, y: corner.y))
        }
        return path
    }

    /// The app icon's film card, tilted the same 14 degrees.
    private static func card(centredAt centre: NSPoint) -> NSBezierPath {
        let path = NSBezierPath(roundedRect: NSRect(x: -3.75, y: -3.25, width: 7.5, height: 6.5), xRadius: 1.5, yRadius: 1.5)
        var transform = AffineTransform(translationByX: centre.x, byY: centre.y)
        transform.rotate(byDegrees: -14)
        path.transform(using: transform)
        return path
    }

    #if DEBUG
    /// Renders every state at 1x and 2x on a light and a dark menu bar, the way the status item shows them.
    static func debugRender(to url: URL) {
        let scales: [CGFloat] = [1, 2]
        let states: [State] = [.idle, .recording, .paused]
        let cell: CGFloat = 24
        let pixelScale: CGFloat = 2
        let width = cell * CGFloat(states.count * scales.count)
        let height = cell * 2
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(width * pixelScale), pixelsHigh: Int(height * pixelScale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: pixelScale, y: pixelScale)
        for (row, appearanceName) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            guard let appearance = NSAppearance(named: appearanceName) else { continue }
            appearance.performAsCurrentDrawingAppearance {
                let y = height - cell * CGFloat(row + 1)
                (row == 0 ? NSColor(white: 0.94, alpha: 1) : NSColor(white: 0.13, alpha: 1)).setFill()
                NSRect(x: 0, y: y, width: width, height: cell).fill()
                for (column, (state, scale)) in states.flatMap({ state in scales.map { (state, $0) } }).enumerated() {
                    let origin = NSPoint(x: CGFloat(column) * cell + (cell - size.width) / 2, y: y + (cell - size.height) / 2)
                    drawPixelated(image(state), at: origin, scale: scale / pixelScale)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Draws the icon rasterised at the given scale, tinting templates like the menu bar does.
    private static func drawPixelated(_ image: NSImage, at origin: NSPoint, scale: CGFloat) {
        let pixels = Int(size.width * scale * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let canvas = NSGraphicsContext.current else { return }
        rep.size = size
        guard let tileContext = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.current = tileContext
        let rect = NSRect(origin: .zero, size: size)
        image.draw(in: rect)
        if image.isTemplate {
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
        }
        tileContext.flushGraphics()
        NSGraphicsContext.current = canvas
        guard let cg = rep.cgImage else { return }
        canvas.cgContext.saveGState()
        canvas.cgContext.interpolationQuality = .none
        canvas.cgContext.draw(cg, in: CGRect(origin: origin, size: size))
        canvas.cgContext.restoreGState()
    }
    #endif
}
