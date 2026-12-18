import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GIFError: Error, Equatable {
    case cannotCreateDestination
    case tooManyFrames
    case wrongFrameCount(expected: Int, added: Int)
    case cannotFinalize
}

public struct GIFOptions: Sendable {
    /// Frames wider than this many pixels are scaled down, keeping the aspect ratio. Nil keeps the original size.
    public var maxWidth: Int?
    /// 0 loops forever.
    public var loopCount: Int

    public init(maxWidth: Int? = nil, loopCount: Int = 0) {
        self.maxWidth = maxWidth
        self.loopCount = loopCount
    }
}

public enum GIFTiming {
    /// Centisecond frame delays that add up to the real duration: GIF can't store 1/15 s, so the
    /// rounding error is carried into the next frame instead of making the whole clip run slow.
    public static func centisecondDelays(count: Int, fps: Double) -> [Int] {
        guard count > 0, fps > 0 else { return [] }
        let ideal = 100 / fps
        var carried = 0.0
        return (0..<count).map { _ in
            let wanted = ideal + carried
            let delay = max(2, Int(wanted.rounded()))
            carried = wanted - Double(delay)
            return delay
        }
    }

    /// Timestamps in seconds at which to sample a clip of the given duration.
    public static func sampleTimes(duration: Double, fps: Double) -> [Double] {
        guard duration > 0, fps > 0 else { return [] }
        let count = max(1, Int((duration * fps).rounded(.down)))
        return (0..<count).map { Double($0) / fps }
    }

    /// Sample times for the part of a clip between start and end, in the clip's own timeline.
    public static func sampleTimes(from start: Double, to end: Double, fps: Double) -> [Double] {
        sampleTimes(duration: end - start, fps: fps).map { start + $0 }
    }

    public static func scaledSize(width: Int, height: Int, maxWidth: Int?) -> (width: Int, height: Int) {
        guard let maxWidth, maxWidth > 0, width > maxWidth else { return (width, height) }
        let scaledHeight = max(1, Int((Double(height) * Double(maxWidth) / Double(width)).rounded()))
        return (maxWidth, scaledHeight)
    }
}

/// Writes frames to a GIF file one at a time. The frame count must be known up front because ImageIO needs it.
public final class GIFWriter {
    private let destination: CGImageDestination
    private let frameCount: Int
    private let options: GIFOptions
    private var added = 0

    public init(url: URL, frameCount: Int, options: GIFOptions = GIFOptions()) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else {
            throw GIFError.cannotCreateDestination
        }
        self.destination = destination
        self.frameCount = frameCount
        self.options = options
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: options.loopCount,
                kCGImagePropertyGIFHasGlobalColorMap: true,
            ],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
    }

    public func add(_ image: CGImage, delay: TimeInterval) throws {
        guard added < frameCount else { throw GIFError.tooManyFrames }
        let frame = Self.resized(image, maxWidth: options.maxWidth)
        let properties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay,
            ],
        ]
        CGImageDestinationAddImage(destination, frame, properties as CFDictionary)
        added += 1
    }

    public func finish() throws {
        guard added == frameCount else { throw GIFError.wrongFrameCount(expected: frameCount, added: added) }
        guard CGImageDestinationFinalize(destination) else { throw GIFError.cannotFinalize }
    }

    static func resized(_ image: CGImage, maxWidth: Int?) -> CGImage {
        let target = GIFTiming.scaledSize(width: image.width, height: image.height, maxWidth: maxWidth)
        guard target.width != image.width || target.height != image.height,
              let context = CGContext(
                  data: nil, width: target.width, height: target.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        return context.makeImage() ?? image
    }
}

public enum GIFEncoder {
    /// Encodes frames that all share the same fps.
    public static func write(frames: [CGImage], fps: Double, to url: URL, options: GIFOptions = GIFOptions()) throws {
        let writer = try GIFWriter(url: url, frameCount: frames.count, options: options)
        let delays = GIFTiming.centisecondDelays(count: frames.count, fps: fps)
        for (frame, delay) in zip(frames, delays) {
            try writer.add(frame, delay: Double(delay) / 100)
        }
        try writer.finish()
    }
}
