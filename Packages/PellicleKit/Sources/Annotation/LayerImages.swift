import CoreGraphics
import Foundation
import ImageIO

/// The pictures image layers show, read whole once and kept by URL. Layer files are named by their contents, so one
/// URL always stands for the same pixels.
public enum LayerImages {
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var images: [URL: CGImage] = [:]

        func image(for url: URL, load: () -> CGImage?) -> CGImage? {
            lock.lock()
            defer { lock.unlock() }
            if let image = images[url] { return image }
            guard let image = load() else { return nil }
            if images.count >= 16 { images.removeAll() }
            images[url] = image
            return image
        }
    }

    private static let cache = Cache()
    /// The most pixels a layer may have, so a file claiming more than it holds can't make the editor allocate it.
    public static let maxPixels = 1 << 26

    public static func image(at url: URL) -> CGImage? {
        guard url.isFileURL else { return nil }
        return cache.image(for: url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  width > 0, height > 0, width <= maxPixels / height else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }

    /// The rect a picture of pixelSize lands in when dropped at point: at its own size in points, shrunk to fit
    /// within most of area, centred on point and moved back inside area where it would hang over an edge.
    public static func placement(pixelSize: CGSize, scale: CGFloat, at point: CGPoint, within area: CGRect) -> CGRect {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        var size = CGSize(width: max(1, pixelSize.width / scale), height: max(1, pixelSize.height / scale))
        let room = CGSize(width: max(1, area.width * 0.8), height: max(1, area.height * 0.8))
        let shrink = min(1, room.width / size.width, room.height / size.height)
        size = CGSize(width: (size.width * shrink).rounded(), height: (size.height * shrink).rounded())
        var rect = CGRect(x: (point.x - size.width / 2).rounded(), y: (point.y - size.height / 2).rounded(), width: max(1, size.width), height: max(1, size.height))
        rect.origin.x = min(max(rect.minX, area.minX), area.maxX - rect.width)
        rect.origin.y = min(max(rect.minY, area.minY), area.maxY - rect.height)
        return rect
    }
}
