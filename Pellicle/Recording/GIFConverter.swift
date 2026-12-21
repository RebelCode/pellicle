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

    /// Samples the video at fps and writes a looping GIF, from the whole clip or only the seconds in range, with
    /// motion's zooms and cursor drawn in when there are any. Progress runs from 0 to 1. Cancelling the task stops it
    /// and removes the partial file.
    @concurrent
    static func convert(
        video: URL, to gif: URL, fps: Int, maxWidth: Int, range: ClosedRange<Double>? = nil, motion: MotionRenderer? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        let start = max(0, range?.lowerBound ?? 0)
        let end = min(duration, range?.upperBound ?? duration)
        let times = GIFTiming.sampleTimes(from: start, to: end, fps: Double(fps))
        guard !times.isEmpty else { throw ConversionError.noFrames }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let tolerance = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        if maxWidth > 0 {
            generator.maximumSize = CGSize(width: maxWidth, height: 16_384)
        }
        if let motion, !motion.isIdle, let track = try await asset.loadTracks(withMediaType: .video).first {
            let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
            let upright = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            generator.videoComposition = try await MotionRenderer.videoComposition(
                for: asset, box: MotionRenderer.Box(motion), renderSize: upright, frameRate: Double(fps)
            )
        }

        let writer = try GIFWriter(url: gif, frameCount: times.count, options: GIFOptions(maxWidth: maxWidth > 0 ? maxWidth : nil))
        let delays = GIFTiming.centisecondDelays(count: times.count, fps: Double(fps))
        var filler = FrameGapFiller<CGImage>()
        var sampled = 0
        var written = 0
        do {
            for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
                try Task.checkCancellation()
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
            try Task.checkCancellation()
            guard written == times.count else { throw ConversionError.noFrames }
            try writer.finish()
        } catch {
            try? FileManager.default.removeItem(at: gif)
            throw error
        }
        Logger.pellicle.info("GIF written \(gif.path, privacy: .private) frames=\(times.count)")
    }
}
