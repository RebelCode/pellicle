import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import GIF

private func solidImage(width: Int, height: Int, red: CGFloat) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: red, green: 0.2, blue: 0.6, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-gif-\(UUID().uuidString).gif")
}

private func delays(of source: CGImageSource) -> [Double] {
    (0..<CGImageSourceGetCount(source)).map { index in
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0
    }
}

@Suite struct GIFTrimTimingTests {
    @Test func samplesStartAtTheTrimmedStart() {
        #expect(GIFTiming.sampleTimes(from: 2, to: 2.5, fps: 4) == [2, 2.25])
        #expect(GIFTiming.sampleTimes(from: 3, to: 3, fps: 10).isEmpty)
    }
}

@Suite struct GIFEncoderTests {
    @Test func writesEveryFrameWithItsSize() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = (0..<6).map { solidImage(width: 64, height: 40, red: CGFloat($0) / 6) }
        try GIFEncoder.write(frames: frames, fps: 10, to: url)

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 6)
        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(first.width == 64 && first.height == 40)
    }

    @Test func storesPerFrameDelays() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFWriter(url: url, frameCount: 3)
        for delay in [0.05, 0.1, 0.2] {
            try writer.add(solidImage(width: 16, height: 16, red: 0.5), delay: delay)
        }
        try writer.finish()

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let read = delays(of: source)
        #expect(read.count == 3)
        for (actual, expected) in zip(read, [0.05, 0.1, 0.2]) {
            #expect(abs(actual - expected) < 0.001)
        }
    }

    @Test func loopsForeverByDefault() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try GIFEncoder.write(frames: [solidImage(width: 8, height: 8, red: 0), solidImage(width: 8, height: 8, red: 1)], fps: 10, to: url)

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        #expect(gif?[kCGImagePropertyGIFLoopCount] as? Int == 0)
    }

    @Test func scalesWideFramesDownKeepingAspect() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try GIFEncoder.write(frames: [solidImage(width: 400, height: 200, red: 0.3)], fps: 15, to: url, options: GIFOptions(maxWidth: 100))

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 100 && image.height == 50)
    }

    @Test func keepsNarrowFramesAsTheyAre() {
        #expect(GIFTiming.scaledSize(width: 300, height: 200, maxWidth: 800) == (300, 200))
        #expect(GIFTiming.scaledSize(width: 300, height: 200, maxWidth: nil) == (300, 200))
    }

    @Test func rejectsAMismatchedFrameCount() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFWriter(url: url, frameCount: 2)
        try writer.add(solidImage(width: 8, height: 8, red: 0), delay: 0.1)
        #expect(throws: GIFError.wrongFrameCount(expected: 2, added: 1)) { try writer.finish() }
        try writer.add(solidImage(width: 8, height: 8, red: 0), delay: 0.1)
        #expect(throws: GIFError.tooManyFrames) { try writer.add(solidImage(width: 8, height: 8, red: 0), delay: 0.1) }
    }
}

@Suite struct GIFTimingTests {
    @Test func carriedRoundingKeepsTheTotalDuration() {
        let delays = GIFTiming.centisecondDelays(count: 15, fps: 15)
        #expect(delays.reduce(0, +) == 100)
        #expect(Set(delays) == [6, 7])
    }

    @Test func exactRatesGetUniformDelays() {
        #expect(GIFTiming.centisecondDelays(count: 4, fps: 10) == [10, 10, 10, 10])
    }

    @Test func samplesStartAtZeroAndStepByFrame() {
        let times = GIFTiming.sampleTimes(duration: 2, fps: 15)
        #expect(times.count == 30)
        #expect(times.first == 0)
        #expect(abs(times[1] - 1.0 / 15) < 1e-9)
    }

    @Test func veryShortClipsStillYieldOneFrame() {
        #expect(GIFTiming.sampleTimes(duration: 0.01, fps: 15) == [0])
        #expect(GIFTiming.sampleTimes(duration: 0, fps: 15).isEmpty)
    }
}
