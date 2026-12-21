import AppKit
import Imaging

/// The pointer as it looked on screen at one moment, to draw into a screenshot taken from a frame without it.
struct CursorSnapshot {
    let image: CGImage
    /// Points, like `hotSpot`, which is measured from the top-left of the image.
    let size: CGSize
    let hotSpot: CGPoint
    /// Global points, top-left origin of the main display.
    let location: CGPoint

    /// The system's pointer now, whichever app set it, rendered for the sharpest display.
    static func current() -> CursorSnapshot? {
        guard let cursor = NSCursor.currentSystem else { return nil }
        let size = cursor.image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        var rect = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
        guard let image = cursor.image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return CursorSnapshot(image: image, size: size, hotSpot: cursor.hotSpot, location: Displays.globalPoint(fromAppKit: NSEvent.mouseLocation))
    }
}

extension Capture {
    /// The capture with the pointer drawn in where it was, when it was inside the captured area.
    /// Window captures stay as they are: the window is taken on its own, away from where the pointer was.
    func drawingPointer(_ pointer: CursorSnapshot?) -> Capture {
        guard let pointer, !isWindow, case .image(let image, let scale) = kind, let source = sourceRect else { return self }
        let point = CGPoint(x: pointer.location.x - source.minX, y: pointer.location.y - source.minY)
        guard let drawn = CursorOverlay.draw(pointer.image, size: pointer.size, hotSpot: pointer.hotSpot, at: point, onto: image, scale: scale) else { return self }
        var capture = self
        capture.kind = .image(drawn, scale: scale)
        return capture
    }
}
