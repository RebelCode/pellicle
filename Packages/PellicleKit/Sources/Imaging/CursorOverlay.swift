import CoreGraphics

/// Draws the pointer into a screenshot, the way it looked on screen.
public enum CursorOverlay {
    /// `image` with `cursor` drawn so its hot spot lands on `point`. `point`, `hotSpot` and `size` are in points,
    /// measured from the top-left of the image and of the cursor; `scale` is the image's pixels per point.
    /// nil when the cursor would fall entirely outside the image.
    public static func draw(_ cursor: CGImage, size: CGSize, hotSpot: CGPoint, at point: CGPoint, onto image: CGImage, scale: CGFloat) -> CGImage? {
        let width = image.width, height = image.height
        let top = (point.y - hotSpot.y) * scale
        let frame = CGRect(x: (point.x - hotSpot.x) * scale, y: CGFloat(height) - top - size.height * scale, width: size.width * scale, height: size.height * scale)
        guard size.width > 0, size.height > 0, frame.intersects(CGRect(x: 0, y: 0, width: width, height: height)) else { return nil }
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: bounds)
        context.interpolationQuality = .high
        context.draw(cursor, in: frame)
        return context.makeImage()
    }
}
