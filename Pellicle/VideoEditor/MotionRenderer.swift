import AppKit
import AVFoundation
import CoreImage
import MotionTrack
import Synchronization

/// Draws the zooms and the editor's own cursor onto each frame of a recording. The same renderer feeds
/// playback, MP4 export, GIF export and the cursor that a finished recording gets drawn in.
nonisolated final class MotionRenderer: @unchecked Sendable {
    /// A cursor picture sized in points, with its hot spot measured from the top-left corner.
    struct Shape: @unchecked Sendable {
        var image: CIImage
        var size: CGSize
        var hotSpot: CGPoint
    }

    /// What a recording's track becomes once, ready to render with any style and zooms: both cursor paths,
    /// the path the camera follows, and the decoded cursor pictures.
    struct Scene: @unchecked Sendable {
        let sourceSize: CGSize
        let smooth: CursorPath?
        let raw: CursorPath?
        let camera: CursorPath?
        let clicks: [CursorClick]
        let shapes: [Shape?]
        let arrow: Shape
        let rippleColor: CIColor
        let pixelsPerPoint: CGFloat

        /// sourceSize is the video's size in pixels; the track's area in points sets how big a point is.
        init(track: CursorTrack?, sourceSize: CGSize, arrow: Shape, rippleColor: CIColor) {
            self.sourceSize = sourceSize
            self.arrow = arrow
            self.rippleColor = rippleColor
            if let track, !track.isEmpty {
                smooth = CursorPath(track: track, smoothTime: CursorStyle.smoothTime)
                raw = CursorPath(track: track, smoothTime: 0)
                camera = CursorPath(track: track, smoothTime: 0.45, clickPull: 0)
                clicks = track.clicks
                pixelsPerPoint = sourceSize.width / CGFloat(track.areaWidth)
                shapes = track.shapes.map(MotionRenderer.shape(from:))
            } else {
                smooth = nil
                raw = nil
                camera = nil
                clicks = []
                pixelsPerPoint = 2
                shapes = []
            }
        }
    }

    static let rippleDuration = 0.5

    let style: CursorStyle
    let zooms: [ZoomSegment]
    private let scene: Scene

    init(scene: Scene, style: CursorStyle, zooms: [ZoomSegment]) {
        self.scene = scene
        self.style = style
        self.zooms = zooms
    }

    private var path: CursorPath? { style.smoothing ? scene.smooth : scene.raw }
    private var camera: CursorPath? { scene.camera }
    private var clicks: [CursorClick] { scene.clicks }
    private var shapes: [Shape?] { scene.shapes }
    private var arrow: Shape { scene.arrow }
    private var sourceSize: CGSize { scene.sourceSize }
    private var pixelsPerPoint: CGFloat { scene.pixelsPerPoint }
    private var rippleColor: CIColor { scene.rippleColor }

    /// Nothing to draw: the frames go out as they came in.
    var isIdle: Bool { zooms.isEmpty && !drawsCursor }
    var drawsCursor: Bool { style.isVisible && path != nil }

    func zoom(at time: Double) -> ZoomState {
        ZoomTimeline.state(at: time, segments: zooms, follow: { camera?.position(at: $0) })
    }

    /// The frame at `time` seconds into the recording, scaled to fill renderSize.
    func render(_ source: CIImage, at time: Double, renderSize: CGSize) -> CIImage {
        let crop = zoom(at: time).cropRect
        let width = sourceSize.width, height = sourceSize.height
        let cropRect = CGRect(x: crop.minX * width, y: (1 - crop.maxY) * height, width: crop.width * width, height: crop.height * height)
        let scaleX = renderSize.width / cropRect.width, scaleY = renderSize.height / cropRect.height
        let output = CGRect(origin: .zero, size: renderSize)
        var image = source.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scaleY, kCIInputAspectRatioKey: scaleX / scaleY])
            .cropped(to: output)

        let toOutput: (CGPoint) -> CGPoint = { point in
            CGPoint(x: (point.x * width - cropRect.minX) * scaleX, y: ((1 - point.y) * height - cropRect.minY) * scaleY)
        }
        let pointSize = pixelsPerPoint * scaleY
        if style.clickRipple {
            for click in clicks where time >= click.time && time < click.time + Self.rippleDuration {
                let progress = (time - click.time) / Self.rippleDuration
                image = ripple(progress: progress, at: toOutput(CGPoint(x: click.x, y: click.y)), pointSize: pointSize).composited(over: image)
            }
        }
        if drawsCursor, let path, let point = path.position(at: time), time >= path.start - 0.05 {
            let index = path.shape(at: time)
            let shape = (index >= 0 && index < shapes.count ? shapes[index] : nil) ?? arrow
            image = cursor(shape, at: toOutput(point), pointSize: pointSize * style.size).composited(over: image)
        }
        return image.cropped(to: output)
    }

    private func cursor(_ shape: Shape, at point: CGPoint, pointSize: CGFloat) -> CIImage {
        let extent = shape.image.extent
        guard extent.width > 0, extent.height > 0 else { return CIImage.empty() }
        let scale = shape.size.width * pointSize / extent.width
        let hot = CGPoint(x: shape.hotSpot.x * pointSize, y: (shape.size.height - shape.hotSpot.y) * pointSize)
        let placed = shape.image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY).scaledBy(x: scale, y: scale), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: point.x - hot.x, y: point.y - hot.y))
        // A soft drop shadow, like the one the system draws under its own cursor.
        let blur = max(1, 1.6 * pointSize)
        let shadow = placed
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.35),
            ])
            .applyingGaussianBlur(sigma: Double(blur))
            .transformed(by: CGAffineTransform(translationX: 0, y: -0.8 * pointSize))
        return placed.composited(over: shadow)
    }

    /// A ring that grows and fades from the click, like the recording-time click highlight.
    private func ripple(progress: Double, at point: CGPoint, pointSize: CGFloat) -> CIImage {
        let eased = 1 - pow(1 - progress, 3)
        let radius = (6 + 22 * eased) * pointSize * style.size
        let line = 2.2 * pointSize * style.size
        let alpha = pow(1 - progress, 1.4)
        let center = CIVector(cgPoint: point)
        func disc(_ radius: CGFloat, _ color: CIColor) -> CIImage {
            let edge = max(0.75, pointSize * 0.5)
            return CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": center, "inputRadius0": max(0, radius - edge), "inputRadius1": radius + edge,
                "inputColor0": color, "inputColor1": CIColor.clear,
            ])?.outputImage?.cropped(to: CGRect(x: point.x - radius - edge, y: point.y - radius - edge, width: (radius + edge) * 2, height: (radius + edge) * 2))
                ?? CIImage.empty()
        }
        let stroke = CIColor(red: rippleColor.red, green: rippleColor.green, blue: rippleColor.blue, alpha: 0.85 * alpha)
        let fill = CIColor(red: rippleColor.red, green: rippleColor.green, blue: rippleColor.blue, alpha: 0.22 * alpha)
        let ring = disc(radius, stroke).applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: disc(radius - line, stroke)])
        return ring.composited(over: disc(radius - line, fill))
    }

    fileprivate static func shape(from recorded: CursorShape) -> Shape? {
        guard recorded.width > 0, recorded.height > 0, let image = CIImage(data: recorded.png) else { return nil }
        return Shape(image: image, size: CGSize(width: recorded.width, height: recorded.height), hotSpot: CGPoint(x: recorded.hotX, y: recorded.hotY))
    }
}

extension MotionRenderer {
    /// The standard arrow, for tracks that don't say which cursor was showing.
    @MainActor static var systemArrow: Shape {
        let cursor = NSCursor.arrow
        let size = cursor.image.size
        var rect = NSRect(origin: .zero, size: size)
        let image = cursor.image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: NSAffineTransform(transform: .init(scale: 2))]).map { CIImage(cgImage: $0) }
        return Shape(image: image ?? CIImage.empty(), size: size, hotSpot: cursor.hotSpot)
    }

    @MainActor static var accentColor: CIColor {
        CIColor(color: NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue) ?? CIColor(red: 0, green: 0.48, blue: 1)
    }

    /// A Core Image composition that sends every frame of `asset` through whichever renderer `box` holds
    /// at that moment, so playback picks up edits without rebuilding it. timeOffset maps composition time
    /// back onto the recording, for a composition that starts at the trim's in point.
    nonisolated static func videoComposition(for asset: AVAsset, box: Box, renderSize: CGSize, frameRate: Double, timeOffset: Double = 0) async throws -> AVMutableVideoComposition {
        let applier: @Sendable (AVAsynchronousCIImageFilteringRequest) -> Void = { request in
            let time = request.compositionTime.seconds + timeOffset
            guard let renderer = box.renderer, !renderer.isIdle || request.renderSize != request.sourceImage.extent.size else {
                request.finish(with: request.sourceImage, context: nil)
                return
            }
            request.finish(with: renderer.render(request.sourceImage, at: time, renderSize: request.renderSize), context: nil)
        }
        nonisolated(unsafe) let asset = asset
        nonisolated(unsafe) var made: AVMutableVideoComposition?
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            AVMutableVideoComposition.videoComposition(with: asset, applyingCIFiltersWithHandler: applier) { composition, error in
                made = composition
                if composition != nil {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? VideoExporter.ExportError.noVideo)
                }
            }
        }
        guard let composition = made else { throw VideoExporter.ExportError.noVideo }
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate.rounded())))
        return composition
    }

    /// Holds the renderer playback draws with; edits swap it out from the main actor while frames render elsewhere.
    nonisolated final class Box: Sendable {
        private let current = Mutex<MotionRenderer?>(nil)

        init(_ renderer: MotionRenderer? = nil) {
            current.withLock { $0 = renderer }
        }

        var renderer: MotionRenderer? {
            get { current.withLock { $0 } }
            set { current.withLock { $0 = newValue } }
        }
    }
}
