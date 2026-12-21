import Annotation
import AVFoundation
import CoreImage
import Synchronization

/// What happens to each frame of a recording on its way to the preview or an export. Stages run in order, each on the
/// picture the one before it made: zoom and cursor on the recording's own picture, then the crop to another shape,
/// then the keystrokes and camera, which stay put whatever the zoom does, then the backdrop, which wraps the result.
nonisolated struct VideoFramePipeline: Sendable {
    /// A crop of the picture to another shape: the rect in the picture's pixels from its top-left corner, and the
    /// size it's scaled to.
    struct Fill: Sendable, Equatable {
        var crop: CGRect
        var size: CGSize
    }

    /// The crop playback draws with; dragging the focus swaps it while frames render elsewhere.
    final class FillBox: Sendable {
        private let current = Mutex<Fill?>(nil)

        init(_ fill: Fill? = nil) {
            current.withLock { $0 = fill }
        }

        var value: Fill? {
            get { current.withLock { $0 } }
            set { current.withLock { $0 = newValue } }
        }
    }

    /// Pixel size of every frame the pipeline hands back.
    var outputSize: CGSize
    /// The cursor and zooms, read on every frame so playback picks up edits as they're made.
    var motion: MotionRenderer.Box?
    /// The keystrokes and camera, read on every frame for the same reason.
    var overlays: OverlayRenderer.Box?
    var fill: FillBox?
    var backdrop: FramedVideo?

    /// seconds is the time in the recording, whatever the composition being rendered starts at.
    func render(_ frame: CIImage, at seconds: Double) -> CIImage {
        let renderer = motion?.renderer.flatMap { $0.isIdle ? nil : $0 }
        let overlay = overlays?.renderer.flatMap { $0.isIdle ? nil : $0 }
        let fill = fill?.value
        if overlay == nil && fill == nil {
            guard let backdrop else {
                // With nothing to wrap it, the zoom draws straight at the output size, so the picture is resampled once.
                if let renderer { return renderer.render(frame, at: seconds, renderSize: outputSize) }
                return Self.scale(frame, to: outputSize)
            }
            return backdrop.compose(renderer?.render(frame, at: seconds, renderSize: frame.extent.size) ?? frame)
        }
        var content = renderer?.render(frame, at: seconds, renderSize: frame.extent.size) ?? Self.scale(frame, to: frame.extent.size)
        if let fill { content = Self.crop(content, to: fill) }
        if let overlay { content = overlay.render(content, at: seconds) }
        if let backdrop { return backdrop.compose(content) }
        return Self.scale(content, to: outputSize)
    }

    private static func scale(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, extent.size != size || extent.origin != .zero else { return image }
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height))
        return image.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func crop(_ image: CIImage, to fill: Fill) -> CIImage {
        let extent = image.extent
        guard fill.crop.width > 0, fill.crop.height > 0 else { return image }
        // Core Image counts from the bottom.
        let rect = CGRect(x: extent.minX + fill.crop.minX, y: extent.maxY - fill.crop.maxY, width: fill.crop.width, height: fill.crop.height)
        let transform = CGAffineTransform(translationX: -rect.minX, y: -rect.minY)
            .concatenating(CGAffineTransform(scaleX: fill.size.width / rect.width, y: fill.size.height / rect.height))
        return image.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: fill.size))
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
        // Recordings are Rec. 709; saying so keeps Core Image from reading the frames in one space and writing them in another,
        // which lifts the shadows of every frame that goes through the pipeline.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.renderSize = outputSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate.rounded())))
        return composition
    }
}
