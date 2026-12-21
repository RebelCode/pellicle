import CoreGraphics
import Testing
@testable import Imaging

struct NotchCropTests {
    /// A 400 x 30 image: a band of `band` rows at the top in `bandColor`, grey below, with optional bright dots in the band.
    private func screen(band: Int, bandColor: CGFloat = 0, dots: Int = 0) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 400, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.5, green: 0.6, blue: 0.7, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 30))
        context.setFillColor(red: bandColor, green: bandColor, blue: bandColor, alpha: 1)
        context.fill(CGRect(x: 0, y: 30 - band, width: 400, height: band))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        for dot in 0..<dots { context.fill(CGRect(x: dot, y: 29, width: 1, height: 1)) }
        return try #require(context.makeImage())
    }

    @Test func aBlackBandIsCroppedOff() throws {
        let cropped = try #require(NotchCrop.cropped(try screen(band: 4), bandRows: 4))
        #expect(cropped.width == 400 && cropped.height == 26)
        #expect(PixelSampler.color(in: cropped, x: 0, y: 0) == SampledColor(red: 128, green: 153, blue: 179))
    }

    @Test func theMenuBarIsKept() throws {
        #expect(NotchCrop.cropped(try screen(band: 4, bandColor: 0.92), bandRows: 4) == nil)
        #expect(NotchCrop.cropped(try screen(band: 0), bandRows: 4) == nil, "grey content up to the top edge")
    }

    @Test func aCameraDotDoesntStopTheCrop() throws {
        // The band holds 1,600 pixels: 4 lit ones are a quarter of a percent, 16 are a whole percent.
        #expect(NotchCrop.cropped(try screen(band: 4, dots: 4), bandRows: 4)?.height == 26)
        #expect(NotchCrop.cropped(try screen(band: 4, dots: 16), bandRows: 4) == nil)
    }

    @Test func noBandMeansNoCrop() throws {
        let image = try screen(band: 4)
        #expect(NotchCrop.cropped(image, bandRows: 0) == nil)
        #expect(NotchCrop.cropped(image, bandRows: 30) == nil)
    }
}
