import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFormat: String, Sendable, CaseIterable, Codable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        }
    }

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        default: return nil
        }
    }
}

public enum ImageEncodingError: Error {
    case cannotCreateDestination
    case cannotFinalize
    case cannotFlatten
}

public enum ImageEncoder {
    /// Encodes the image, writing DPI metadata of 72 × scale so a 2x capture opens at its point size.
    /// JPEG output is flattened onto white, since JPEG has no alpha.
    public static func encode(_ image: CGImage, as format: ImageFormat, quality: Double = 0.9, scale: CGFloat = 1) throws -> Data {
        let source = format == .jpeg ? try flattened(image) : image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw ImageEncodingError.cannotCreateDestination
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if format == .jpeg {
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

    private static func load(from source: CGImageSource) -> (image: CGImage, scale: CGFloat)? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        return (image, max(1, (dpi / 72).rounded()))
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
