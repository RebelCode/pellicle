import AVFoundation
import CoreGraphics
import Foundation
import GIF
import OSLog

enum GIFConverter {
    enum ConversionError: LocalizedError {
        case noFrames

        var errorDescription: String? { "The recording has no frames to convert." }
    }

    /// Samples the video at fps and writes a looping GIF. Progress runs from 0 to 1.
    @concurrent
    static func convert(video: URL, to gif: URL, fps: Int, maxWidth: Int, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        let times = GIFTiming.sampleTimes(duration: duration, fps: Double(fps))
        guard !times.isEmpty else { throw ConversionError.noFrames }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let tolerance = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        if maxWidth > 0 {
            generator.maximumSize = CGSize(width: maxWidth, height: 16_384)
        }

        let writer = try GIFWriter(url: gif, frameCount: times.count, options: GIFOptions(maxWidth: maxWidth > 0 ? maxWidth : nil))
        let delays = GIFTiming.centisecondDelays(count: times.count, fps: Double(fps))
        var filler = FrameGapFiller<CGImage>()
        var sampled = 0
        var written = 0
        for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            guard sampled < times.count else { break }
            let image: CGImage?
            switch result {
            case .success(_, let frame, _): image = frame
            case .failure: image = nil
            }
            for frame in filler.next(image) {
                try writer.add(frame, delay: Double(delays[written]) / 100)
                written += 1
            }
            sampled += 1
            progress(Double(sampled) / Double(times.count))
        }
        guard written == times.count else {
            try? FileManager.default.removeItem(at: gif)
            throw ConversionError.noFrames
        }
        try writer.finish()
        Logger.pellicle.info("GIF written \(gif.path, privacy: .public) frames=\(times.count)")
    }
}
