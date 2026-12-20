import Annotation
import AVFoundation
import CoreImage

/// What happens to each frame of a recording on its way to the preview or an export. Stages run in order, each on the
/// picture the one before it made: effects on the recording's own picture first, then the backdrop, which wraps the result.
nonisolated struct VideoFramePipeline: Sendable {
    /// Pixel size of every frame the pipeline hands back.
    var outputSize: CGSize
    var backdrop: FramedVideo?

    /// seconds is the time in the recording, whatever the composition being rendered starts at.
    func render(_ frame: CIImage, at seconds: Double) -> CIImage {
        if let backdrop { return backdrop.compose(frame) }
        return Self.scale(frame, to: outputSize)
    }

    private static func scale(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, extent.size != size else { return image }
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
        return image.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// A video composition that runs every frame of asset through the pipeline. timeOffset is where asset starts in the
    /// recording, for a trimmed copy.
    func composition(for asset: AVAsset, frameRate: Double, timeOffset: Double = 0) async throws -> AVMutableVideoComposition {
        let pipeline = self
        // The builder only reads the asset's tracks, and nothing edits an asset once it's handed here.
        nonisolated(unsafe) let source = asset
        let composition = try await AVMutableVideoComposition.videoComposition(with: source) { request in
            let image = pipeline.render(request.sourceImage, at: request.compositionTime.seconds + timeOffset)
            request.finish(with: image, context: nil)
        }
        composition.renderSize = outputSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate.rounded())))
        return composition
    }
}
