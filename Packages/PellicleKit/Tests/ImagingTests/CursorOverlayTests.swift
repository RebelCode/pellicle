import CoreGraphics
import Testing
@testable import Imaging

struct CursorOverlayTests {
    private func solid(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    @Test func theHotSpotLandsOnThePoint() throws {
        // A 100 x 60 point screenshot at 2x, and a 4 x 4 point red cursor whose hot spot is its top-left corner.
        let shot = try solid(width: 200, height: 120, red: 1, green: 1, blue: 1)
        let cursor = try solid(width: 8, height: 8, red: 1, green: 0, blue: 0)
        let drawn = try #require(CursorOverlay.draw(cursor, size: CGSize(width: 4, height: 4), hotSpot: .zero, at: CGPoint(x: 10, y: 20), onto: shot, scale: 2))
        #expect(drawn.width == 200 && drawn.height == 120)
        #expect(PixelSampler.color(in: drawn, x: 20, y: 40) == SampledColor(red: 255, green: 0, blue: 0))
        #expect(PixelSampler.color(in: drawn, x: 27, y: 47) == SampledColor(red: 255, green: 0, blue: 0))
        #expect(PixelSampler.color(in: drawn, x: 19, y: 40) == SampledColor(red: 255, green: 255, blue: 255))
        #expect(PixelSampler.color(in: drawn, x: 28, y: 40) == SampledColor(red: 255, green: 255, blue: 255))
        #expect(PixelSampler.color(in: drawn, x: 20, y: 48) == SampledColor(red: 255, green: 255, blue: 255))
    }

    @Test func aHotSpotInsideTheCursorShiftsIt() throws {
        let shot = try solid(width: 100, height: 100, red: 1, green: 1, blue: 1)
        let cursor = try solid(width: 10, height: 10, red: 0, green: 0, blue: 1)
        let drawn = try #require(CursorOverlay.draw(cursor, size: CGSize(width: 10, height: 10), hotSpot: CGPoint(x: 5, y: 5), at: CGPoint(x: 50, y: 50), onto: shot, scale: 1))
        #expect(PixelSampler.color(in: drawn, x: 45, y: 45) == SampledColor(red: 0, green: 0, blue: 255))
        #expect(PixelSampler.color(in: drawn, x: 44, y: 45) == SampledColor(red: 255, green: 255, blue: 255))
        #expect(PixelSampler.color(in: drawn, x: 54, y: 54) == SampledColor(red: 0, green: 0, blue: 255))
    }

    @Test func aCursorOffTheImageDrawsNothing() throws {
        let shot = try solid(width: 50, height: 50, red: 1, green: 1, blue: 1)
        let cursor = try solid(width: 10, height: 10, red: 1, green: 0, blue: 0)
        #expect(CursorOverlay.draw(cursor, size: CGSize(width: 10, height: 10), hotSpot: .zero, at: CGPoint(x: 60, y: 10), onto: shot, scale: 1) == nil)
        #expect(CursorOverlay.draw(cursor, size: CGSize(width: 10, height: 10), hotSpot: .zero, at: CGPoint(x: -11, y: 10), onto: shot, scale: 1) == nil)
        let edge = try #require(CursorOverlay.draw(cursor, size: CGSize(width: 10, height: 10), hotSpot: .zero, at: CGPoint(x: -5, y: 45), onto: shot, scale: 1))
        #expect(PixelSampler.color(in: edge, x: 0, y: 49) == SampledColor(red: 255, green: 0, blue: 0))
    }
}
