import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Imaging

struct ImageEncoderTests {
    @Test func pngRoundTripKeepsPixels() throws {
        let image = try solidImage(width: 8, height: 4, red: 255, green: 0, blue: 0, alpha: 255)
        let data = try ImageEncoder.encode(image, as: .png)
        let decoded = try #require(decode(data))
        #expect(decoded.width == 8)
        #expect(decoded.height == 4)
        let pixel = try rgba(of: decoded, x: 3, y: 2)
        #expect(pixel == [255, 0, 0, 255])
    }

    @Test func pngKeepsTransparency() throws {
        let image = try solidImage(width: 2, height: 2, red: 0, green: 0, blue: 0, alpha: 0)
        let decoded = try #require(decode(try ImageEncoder.encode(image, as: .png)))
        #expect(try rgba(of: decoded, x: 0, y: 0)[3] == 0)
    }

    @Test func jpegFlattensTransparencyOntoWhite() throws {
        let image = try solidImage(width: 16, height: 16, red: 0, green: 0, blue: 0, alpha: 0)
        let decoded = try #require(decode(try ImageEncoder.encode(image, as: .jpeg, quality: 1)))
        let pixel = try rgba(of: decoded, x: 8, y: 8)
        #expect(pixel[0] > 245 && pixel[1] > 245 && pixel[2] > 245)
    }

    @Test func jpegQualityChangesSize() throws {
        let image = try noiseImage(width: 64, height: 64)
        let low = try ImageEncoder.encode(image, as: .jpeg, quality: 0.1)
        let high = try ImageEncoder.encode(image, as: .jpeg, quality: 1)
        #expect(low.count < high.count)
    }

    @Test func scaleIsWrittenAsDPIAndReadBack() throws {
        let image = try solidImage(width: 4, height: 4, red: 0, green: 128, blue: 0, alpha: 255)
        let data = try ImageEncoder.encode(image, as: .png, scale: 2)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue == 144)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        let loaded = try #require(ImageEncoder.load(contentsOf: url))
        #expect(loaded.scale == 2)
        #expect(loaded.image.width == 4)
    }

    @Test(arguments: ImageFormat.allCases, [0.8, 1.0])
    func everyFormatReopensAtTheScaleItWasSavedAt(format: ImageFormat, quality: Double) throws {
        let image = try solidImage(width: 8, height: 6, red: 40, green: 90, blue: 200, alpha: 255)
        for scale: CGFloat in [1, 2, 3] {
            let data = try ImageEncoder.encode(image, as: format, quality: quality, scale: scale)
            let loaded = try #require(ImageEncoder.load(data: data))
            #expect(loaded.scale == scale, "\(format.title) at \(scale)x")
            #expect(loaded.image.width == 8 && loaded.image.height == 6)
        }
    }

    @Test(arguments: ImageFormat.allCases)
    func scalesThatAreNotNumbersOrOutOfRangeStillEncode(format: ImageFormat) throws {
        let image = try solidImage(width: 4, height: 4, red: 10, green: 20, blue: 30, alpha: 255)
        let cases: [(scale: CGFloat, reopens: CGFloat)] = [(.nan, 1), (0, 1), (-2, 1), (.infinity, 1), (1e12, 16), (CGFloat.greatestFiniteMagnitude, 16)]
        for (scale, reopens) in cases {
            let loaded = try #require(ImageEncoder.load(data: try ImageEncoder.encode(image, as: format, scale: scale)))
            #expect(loaded.scale == reopens, "\(format.title) at \(scale)")
        }
    }

    @Test func dpiStaysInRange() {
        #expect(ImageEncoder.dpi(for: 2) == 144)
        #expect(ImageEncoder.dpi(for: .nan) == 72)
        #expect(ImageEncoder.dpi(for: -.infinity) == 72)
        #expect(ImageEncoder.dpi(for: 0) == 1)
        #expect(ImageEncoder.dpi(for: 1e9) == 10_000)
    }

    @Test func webpWithAlphaKeepsScaleAndTransparency() throws {
        let image = try solidImage(width: 4, height: 4, red: 0, green: 0, blue: 0, alpha: 0)
        for quality in [0.8, 1.0] {
            let loaded = try #require(ImageEncoder.load(data: try ImageEncoder.encode(image, as: .webp, quality: quality, scale: 2)))
            #expect(loaded.scale == 2)
            #expect(try rgba(of: loaded.image, x: 1, y: 1)[3] == 0)
        }
    }

    @Test func loadingFromDataKeepsScaleAndRejectsJunk() throws {
        let image = try solidImage(width: 6, height: 2, red: 0, green: 0, blue: 255, alpha: 255)
        let loaded = try #require(ImageEncoder.load(data: try ImageEncoder.encode(image, as: .png, scale: 2)))
        #expect(loaded.scale == 2)
        #expect(loaded.image.width == 6 && loaded.image.height == 2)
        #expect(ImageEncoder.load(data: Data("not an image".utf8)) == nil)
        #expect(ImageEncoder.load(data: Data()) == nil)
    }

    @Test func formatFromExtension() {
        #expect(ImageFormat(fileExtension: "PNG") == .png)
        #expect(ImageFormat(fileExtension: "jpeg") == .jpeg)
        #expect(ImageFormat(fileExtension: "jpg") == .jpeg)
        #expect(ImageFormat(fileExtension: "gif") == nil)
        #expect(ImageFormat.jpeg.fileExtension == "jpg")
        #expect(ImageFormat(fileExtension: "WEBP") == .webp)
        #expect(ImageFormat(fileExtension: "heif") == .heic)
        #expect(ImageFormat.heic.fileExtension == "heic")
        #expect(ImageFormat.allCases.filter(\.isLossy) == [.jpeg, .webp, .heic])
    }

    @Test func webpLosslessKeepsPixelsAndTransparency() throws {
        let image = try solidImage(width: 8, height: 6, red: 255, green: 64, blue: 0, alpha: 255)
        let data = try ImageEncoder.encode(image, as: .webp, quality: 1)
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: data[8..<12], as: UTF8.self) == "WEBP")
        let decoded = try #require(decode(data))
        #expect(decoded.width == 8 && decoded.height == 6)
        #expect(try rgba(of: decoded, x: 4, y: 3) == [255, 64, 0, 255])

        let clear = try solidImage(width: 4, height: 4, red: 0, green: 0, blue: 255, alpha: 0)
        let clearDecoded = try #require(decode(try ImageEncoder.encode(clear, as: .webp, quality: 0.8)))
        #expect(try rgba(of: clearDecoded, x: 1, y: 1)[3] == 0)
    }

    @Test func webpStraightensHalfTransparentColour() throws {
        let image = try solidImage(width: 4, height: 4, red: 200, green: 100, blue: 50, alpha: 128)
        let decoded = try #require(decode(try ImageEncoder.encode(image, as: .webp, quality: 1)))
        let pixel = try rgba(of: decoded, x: 2, y: 2)
        #expect(pixel[3] == 128)
        // Read back premultiplied, so the colour lands near its premultiplied value, not doubled or halved again.
        #expect(abs(Int(pixel[0]) - 100) <= 2 && abs(Int(pixel[1]) - 50) <= 2)
    }

    @Test func webpQualityChangesSize() throws {
        let image = try noiseImage(width: 64, height: 64)
        let low = try ImageEncoder.encode(image, as: .webp, quality: 0.1)
        let high = try ImageEncoder.encode(image, as: .webp, quality: 0.95)
        #expect(low.count < high.count)
    }

    @Test func heicRoundTripKeepsSizeAndScale() throws {
        let image = try solidImage(width: 64, height: 32, red: 0, green: 0, blue: 255, alpha: 255)
        let data = try ImageEncoder.encode(image, as: .heic, quality: 0.9, scale: 2)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.heic")
        let decoded = try #require(decode(data))
        #expect(decoded.width == 64 && decoded.height == 32)
        let pixel = try rgba(of: decoded, x: 32, y: 16)
        #expect(pixel[2] > 240 && pixel[0] < 15)
    }

    private func solidImage(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) throws -> CGImage {
        var bytes = [UInt8]()
        for _ in 0..<(width * height) {
            let a = Double(alpha) / 255
            bytes += [UInt8(Double(red) * a), UInt8(Double(green) * a), UInt8(Double(blue) * a), alpha]
        }
        return try makeImage(bytes, width: width, height: height)
    }

    @Test func absurdDimensionsAreRefusedBeforeDecoding() throws {
        #expect(ImageEncoder.load(data: try blankPNG(width: 64, height: 64)) != nil)
        let bomb = try blankPNG(width: 40_000, height: 14_000)
        #expect(bomb.count < 1 << 20)
        #expect(ImageEncoder.load(data: bomb) == nil)
    }

    /// A one-bit grey PNG of zeros: a few kilobytes on disk, however many pixels it claims.
    private func blankPNG(width: Int, height: Int) throws -> Data {
        let raw = height * (1 + (width + 7) / 8)
        let deflated = try (Data(count: raw) as NSData).compressed(using: .zlib) as Data
        let adler = UInt32(raw % 65521) << 16 | 1
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func bigEndian(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8((value >> (24 - 8 * UInt32($0))) & 0xFF) } }
        func chunk(_ type: String, _ body: [UInt8]) {
            let typed = Array(type.utf8) + body
            png.append(contentsOf: bigEndian(UInt32(body.count)) + typed + bigEndian(crc32(typed)))
        }
        chunk("IHDR", bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + [1, 0, 0, 0, 0])
        chunk("IDAT", [0x78, 0x9C] + [UInt8](deflated) + bigEndian(adler))
        chunk("IEND", [])
        return png
    }

    private func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    private func noiseImage(width: Int, height: Int) throws -> CGImage {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8]()
        for _ in 0..<(width * height) {
            bytes += [UInt8.random(in: 0...255, using: &generator), UInt8.random(in: 0...255, using: &generator), UInt8.random(in: 0...255, using: &generator), 255]
        }
        return try makeImage(bytes, width: width, height: height)
    }

    private func makeImage(_ bytes: [UInt8], width: Int, height: Int) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func rgba(of image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel
    }
}
