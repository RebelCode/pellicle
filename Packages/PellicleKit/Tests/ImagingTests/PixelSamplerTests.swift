import CoreGraphics
import Testing
@testable import Imaging

struct PixelSamplerTests {
    private func image() throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        // CoreGraphics is y-up, so y 1 here is the top row of the image.
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 3, y: 1, width: 1, height: 1))
        return try #require(context.makeImage())
    }

    @Test func readsTopLeftOriginPixels() throws {
        let image = try image()
        let corner = try #require(PixelSampler.color(in: image, x: 3, y: 0))
        #expect(corner.red == 255 && corner.blue == 0)
        #expect(abs(Int(corner.green) - 128) <= 1)
        #expect(PixelSampler.color(in: image, x: 3, y: 1) == SampledColor(red: 0, green: 0, blue: 255))
    }

    @Test func outsideTheImageIsNil() throws {
        let image = try image()
        #expect(PixelSampler.color(in: image, x: 4, y: 0) == nil)
        #expect(PixelSampler.color(in: image, x: 0, y: -1) == nil)
    }

    @Test func hexIsUppercaseWithHash() {
        #expect(SampledColor(red: 30, green: 42, blue: 255).hex == "#1E2AFF")
    }
}
