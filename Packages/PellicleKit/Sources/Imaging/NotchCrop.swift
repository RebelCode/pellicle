import CoreGraphics

/// On a display with a camera notch, a full-screen app draws below it and the band beside the notch stays black.
/// A capture of that display is cropped to the app; with the menu bar on show the band isn't black and stays.
public enum NotchCrop {
    /// Darkest a pixel can be and still count as the black band, per channel out of 255.
    static let blackLevel: UInt8 = 12
    /// Share of band pixels that must be black. The rest allows for the camera and microphone dots by the notch.
    static let blackShare = 0.995

    /// `image` without its top `bandRows` rows when they are all black, or nil when there's nothing to take off.
    public static func cropped(_ image: CGImage, bandRows: Int) -> CGImage? {
        guard bandRows > 0, bandRows < image.height, isBlack(image, rows: bandRows) else { return nil }
        return image.cropping(to: CGRect(x: 0, y: bandRows, width: image.width, height: image.height - bandRows))
    }

    /// Whether the top `rows` rows of `image` are black, read in sRGB.
    public static func isBlack(_ image: CGImage, rows: Int) -> Bool {
        let rows = min(rows, image.height)
        guard rows > 0, let band = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: rows)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let width = band.width, height = band.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(band, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        var black = 0
        for pixel in stride(from: 0, to: bytes.count, by: 4)
            where bytes[pixel] <= blackLevel && bytes[pixel + 1] <= blackLevel && bytes[pixel + 2] <= blackLevel {
            black += 1
        }
        return Double(black) >= Double(width * height) * blackShare
    }
}
