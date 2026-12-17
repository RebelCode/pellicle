import AppKit

extension CGImage {
    func thumbnail(maxPixelSize: Int) -> CGImage {
        let longest = max(width, height)
        guard longest > maxPixelSize else { return self }
        let factor = Double(maxPixelSize) / Double(longest)
        let size = (width: max(1, Int(Double(width) * factor)), height: max(1, Int(Double(height) * factor)))
        guard let context = CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return self }
        context.interpolationQuality = .high
        context.draw(self, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage() ?? self
    }

    func nsImage(scale: CGFloat) -> NSImage {
        NSImage(cgImage: self, size: NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }
}
