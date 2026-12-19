import CoreGraphics
import Foundation
import ImageIO
import libwebp
import UniformTypeIdentifiers

public enum ImageFormat: String, Sendable, CaseIterable, Codable {
    case png
    case jpeg
    case webp
    case heic

    public var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .webp: "WebP"
        case .heic: "HEIC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .webp: "webp"
        case .heic: "heic"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webp: .webP
        case .heic: .heic
        }
    }

    /// Formats that take a quality setting. WebP at full quality is written lossless.
    public var isLossy: Bool {
        self != .png
    }

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "webp": self = .webp
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

public enum ImageEncodingError: Error {
    case cannotCreateDestination
    case cannotFinalize
    case cannotFlatten
    case cannotReadPixels
}

public enum ImageEncoder {
    /// Encodes the image, writing DPI metadata of 72 × scale so a 2x capture opens at its point size.
    /// JPEG output is flattened onto white, since JPEG has no alpha. WebP carries no DPI.
    public static func encode(_ image: CGImage, as format: ImageFormat, quality: Double = 0.9, scale: CGFloat = 1) throws -> Data {
        if format == .webp { return try webp(image, quality: quality) }
        let source = format == .jpeg ? try flattened(image) : image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw ImageEncodingError.cannotCreateDestination
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
        }
        CGImageDestinationAddImage(destination, source, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageEncodingError.cannotFinalize }
        return data as Data
    }

    /// Loads the first image in the file and derives its scale from the DPI metadata (144 DPI = 2x).
    public static func load(contentsOf url: URL) -> (image: CGImage, scale: CGFloat)? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(load(from:))
    }

    public static func load(data: Data) -> (image: CGImage, scale: CGFloat)? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(load(from:))
    }

    /// The most pixels an image may have to be loaded. A small file can claim far more than it holds, so the size
    /// in its header is checked before anything is decoded.
    public static let maxPixels = 1 << 29

    private static func load(from source: CGImageSource) -> (image: CGImage, scale: CGFloat)? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= maxPixels / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        return (image, max(1, (dpi / 72).rounded()))
    }

    /// ImageIO reads WebP but can't write it, so this goes through libwebp. Quality 1 is lossless.
    static func webp(_ image: CGImage, quality: Double) throws -> Data {
        let width = image.width, height = image.height, stride = width * 4
        var pixels = [UInt8](repeating: 0, count: stride * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw ImageEncodingError.cannotReadPixels }
        // libwebp takes straight alpha; CoreGraphics only draws premultiplied.
        for index in Swift.stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[index + 3])
            guard alpha > 0, alpha < 255 else { continue }
            for channel in 0..<3 {
                pixels[index + channel] = UInt8(min(255, (Int(pixels[index + channel]) * 255 + alpha / 2) / alpha))
            }
        }
        var output: UnsafeMutablePointer<UInt8>?
        let size = pixels.withUnsafeBufferPointer { buffer in
            let base = buffer.baseAddress!
            return quality >= 1
                ? WebPEncodeLosslessRGBA(base, Int32(width), Int32(height), Int32(stride), &output)
                : WebPEncodeRGBA(base, Int32(width), Int32(height), Int32(stride), Float(min(max(quality, 0), 1) * 100), &output)
        }
        defer { WebPFree(output) }
        guard size > 0, let output else { throw ImageEncodingError.cannotFinalize }
        return Data(bytes: output, count: size)
    }

    static func flattened(_ image: CGImage) throws -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw ImageEncodingError.cannotFlatten }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw ImageEncodingError.cannotFlatten }
        return result
    }
}
