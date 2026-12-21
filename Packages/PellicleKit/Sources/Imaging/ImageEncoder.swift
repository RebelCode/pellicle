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
    /// JPEG output is flattened onto white, since JPEG has no alpha.
    public static func encode(_ image: CGImage, as format: ImageFormat, quality: Double = 0.9, scale: CGFloat = 1) throws -> Data {
        let dpi = dpi(for: scale)
        if format == .webp { return try withResolution(webp(image, quality: quality), dpi: dpi) }
        let source = format == .jpeg ? try flattened(image) : image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw ImageEncodingError.cannotCreateDestination
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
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
        let scale = (dpi / 72).rounded()
        return (image, scale.isFinite ? min(max(scale, 1), 16) : 1)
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

    /// 72 × scale, kept to 1...10,000 DPI; a scale that isn't a number writes 72.
    static func dpi(for scale: CGFloat) -> CGFloat {
        scale.isFinite ? clamped(dpi: 72 * scale) : 72
    }

    private static func clamped(dpi: CGFloat) -> CGFloat {
        dpi.isNaN ? 72 : min(max(dpi.rounded(), 1), 10_000)
    }

    /// libwebp writes no resolution, so the DPI goes in an EXIF chunk, which ImageIO reads back like a JPEG's.
    static func withResolution(_ webp: Data, dpi: CGFloat) throws -> Data {
        let exif = resolutionEXIF(dpi: UInt32(clamped(dpi: dpi)))
        return try webp.withUnsafeBytes { image in
            try exif.withUnsafeBytes { metadata in
                var bitstream = WebPData(bytes: image.bindMemory(to: UInt8.self).baseAddress, size: image.count)
                var chunk = WebPData(bytes: metadata.bindMemory(to: UInt8.self).baseAddress, size: metadata.count)
                guard let mux = WebPMuxCreate(&bitstream, 0) else { throw ImageEncodingError.cannotFinalize }
                defer { WebPMuxDelete(mux) }
                var output = WebPData()
                defer { WebPDataClear(&output) }
                guard WebPMuxSetChunk(mux, "EXIF", &chunk, 1) == WEBP_MUX_OK,
                      WebPMuxAssemble(mux, &output) == WEBP_MUX_OK, let bytes = output.bytes else {
                    throw ImageEncodingError.cannotFinalize
                }
                return Data(bytes: bytes, count: output.size)
            }
        }
    }

    /// A little-endian TIFF block with XResolution, YResolution and ResolutionUnit (inches).
    private static func resolutionEXIF(dpi: UInt32) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("II".utf8))
        append(UInt16(42))
        append(UInt32(8))
        append(UInt16(3))
        let rationals: UInt32 = 8 + 2 + 3 * 12 + 4
        for (tag, offset) in [(UInt16(0x011A), rationals), (UInt16(0x011B), rationals + 8)] {
            append(tag)
            append(UInt16(5))
            append(UInt32(1))
            append(offset)
        }
        append(UInt16(0x0128))
        append(UInt16(3))
        append(UInt32(1))
        append(UInt32(2))
        append(UInt32(0))
        for _ in 0..<2 {
            append(dpi)
            append(UInt32(1))
        }
        return data
    }

    /// The image redrawn in sRGB, so it looks the same in apps and browsers that ignore colour profiles. An image
    /// that's already sRGB, or has no colour space to convert from, comes back as it is.
    public static func convertedToSRGB(_ image: CGImage) -> CGImage {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB), let source = image.colorSpace,
              source.model == .rgb, source.name != CGColorSpace.sRGB else { return image }
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = true
        default: opaque = false
        }
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: alpha.rawValue
        ) else { return image }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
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
