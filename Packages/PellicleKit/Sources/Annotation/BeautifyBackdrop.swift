import CoreGraphics
import Foundation
import ImageIO

public enum BeautifyBackdrop {
    private final class ImageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var images: [URL: CGImage] = [:]

        func image(for url: URL, load: () -> CGImage?) -> CGImage? {
            lock.lock()
            defer { lock.unlock() }
            if let image = images[url] { return image }
            guard let image = load() else { return nil }
            if images.count >= 8 { images.removeAll() }
            images[url] = image
            return image
        }
    }

    private static let cache = ImageCache()

    /// The colour along the image's edges: the first opaque pixel in from each side, median per channel.
    /// Transparent margins, like a window capture's shadow, are skipped. Nil when nothing is opaque.
    public static func edgeColor(of image: CGImage) -> RGBAColor? {
        let longest = max(image.width, image.height)
        guard longest > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let factor = min(1, 96 / CGFloat(longest))
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var samples: [(Double, Double, Double)] = []
        func sample(_ x: Int, _ y: Int) -> Bool {
            let index = (y * width + x) * 4
            let alpha = Double(pixels[index + 3])
            guard alpha >= 230 else { return false }
            samples.append((Double(pixels[index]) / alpha, Double(pixels[index + 1]) / alpha, Double(pixels[index + 2]) / alpha))
            return true
        }
        for y in 0..<height {
            for x in 0..<width where sample(x, y) { break }
            for x in stride(from: width - 1, through: 0, by: -1) where sample(x, y) { break }
        }
        for x in 0..<width {
            for y in 0..<height where sample(x, y) { break }
            for y in stride(from: height - 1, through: 0, by: -1) where sample(x, y) { break }
        }
        guard !samples.isEmpty else { return nil }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return min(1, sorted[sorted.count / 2])
        }
        return RGBAColor(red: median(samples.map(\.0)), green: median(samples.map(\.1)), blue: median(samples.map(\.2)))
    }

    /// A background picture from a file, upright and at most 4096 pixels on its longer side; cached by URL.
    public static func image(at url: URL) -> CGImage? {
        guard url.isFileURL else { return nil }
        return cache.image(for: url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// True when url names a file inside directory once links and `..` are resolved.
    public static func isPicture(_ url: URL, inside directory: URL) -> Bool {
        guard url.isFileURL, directory.isFileURL else { return false }
        let folder = directory.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let file = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return file.count > folder.count && Array(file.prefix(folder.count)) == folder
    }

    /// The rect a picture of size fills when it covers bounds, centred and cropped.
    public static func aspectFill(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let factor = max(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
}
