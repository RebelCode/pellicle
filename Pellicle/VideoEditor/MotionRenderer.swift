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
        /// When the pointer rests, for hiding an idle cursor.
        let idle: CursorIdle?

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
                idle = CursorIdle(track: track)
            } else {
                smooth = nil
                raw = nil
                camera = nil
                clicks = []
                pixelsPerPoint = 2
                shapes = []
                idle = nil
            }
        }
    }

    static let rippleDuration = 0.5

    let style: CursorStyle
    let zooms: [ZoomSegment]
    let blur: MotionBlur
    let frameRate: Double
    private let scene: Scene

    init(scene: Scene, style: CursorStyle, zooms: [ZoomSegment], frameRate: Double = 30, blur: MotionBlur = MotionBlur()) {
        self.scene = scene
        self.style = style
        self.zooms = zooms
        self.frameRate = frameRate
        self.blur = blur
    }

    private var path: CursorPath? { style.smoothing ? scene.smooth : scene.raw }
    private var camera: CursorPath? { scene.camera }
    private var clicks: [CursorClick] { scene.clicks }
    private var shapes: [Shape?] { scene.shapes }
    private var arrow: Shape { scene.arrow }
    private var sourceSize: CGSize { scene.sourceSize }
    private var pixelsPerPoint: CGFloat { scene.pixelsPerPoint }
    private var rippleColor: CIColor {
        guard let color = style.color else { return scene.rippleColor }
        return CIColor(red: color.red, green: color.green, blue: color.blue)
    }

    /// Nothing to draw: the frames go out as they came in.
    var isIdle: Bool { zooms.isEmpty && !drawsCursor && !drawsRipples }
    var drawsCursor: Bool { style.isVisible && path != nil }
    private var drawsRipples: Bool { style.clickRipple && !clicks.isEmpty }

    func zoom(at time: Double) -> ZoomState {
        ZoomTimeline.state(at: time, segments: zooms, follow: { camera?.position(at: $0) })
    }

    /// The part of the source that fills the picture at time, in source pixels with Core Image's bottom-left origin.
    private func cropRect(at time: Double) -> CGRect {
        let crop = zoom(at: time).cropRect
        let width = sourceSize.width, height = sourceSize.height
        return CGRect(x: crop.minX * width, y: (1 - crop.maxY) * height, width: crop.width * width, height: crop.height * height)
    }

    /// How opaque the cursor is at time: faded while it rests, when the style hides an idle cursor.
    func cursorOpacity(at time: Double) -> Double {
        guard style.hidesWhenIdle, let idle = scene.idle else { return 1 }
        return idle.opacity(at: time)
    }

    /// The frame at time seconds into the recording, scaled to fill renderSize.
    func render(_ source: CIImage, at time: Double, renderSize: CGSize) -> CIImage {
        let output = CGRect(origin: .zero, size: renderSize)
        let shutter = blur.shutter(frameRate: frameRate)
        let samples = shutter > 0 ? MotionBlur.sampleTimes(at: time, shutter: shutter) : [time]
        let crop = cropRect(at: time)
        var image: CIImage
        if samples.count > 1, !zooms.isEmpty, let first = samples.first, let last = samples.last,
           MotionBlur.cropTravel(from: normalized(cropRect(at: first)), to: normalized(cropRect(at: last)), outputSize: renderSize) > MotionBlur.threshold {
            image = Self.average(samples.map { place(source, crop: cropRect(at: $0), renderSize: renderSize, sharp: false) })
        } else {
            image = place(source, crop: crop, renderSize: renderSize, sharp: true)
        }

        let pointSize = pixelsPerPoint * renderSize.height / crop.height
        if style.clickRipple {
            let toOutput = mapping(crop: crop, renderSize: renderSize)
            for click in clicks where time >= click.time && time < click.time + Self.rippleDuration {
                let progress = (time - click.time) / Self.rippleDuration
                image = ripple(progress: progress, at: toOutput(CGPoint(x: click.x, y: click.y)), pointSize: pointSize).composited(over: image)
            }
        }
        let opacity = cursorOpacity(at: time)
        if drawsCursor, opacity > 0, let path, path.position(at: time) != nil, time >= path.start - 0.05 {
            let index = path.shape(at: time)
            let recorded = (index >= 0 && index < shapes.count ? shapes[index] : nil) ?? arrow
            let places = samples.compactMap { sample -> CGPoint? in
                path.position(at: sample).map { mapping(crop: cropRect(at: sample), renderSize: renderSize)($0) }
            }
            var layer: CIImage
            if places.count > 1, MotionBlur.travel(places) > MotionBlur.threshold {
                layer = Self.average(places.map { cursor(recorded, at: $0, pointSize: pointSize * style.size) })
            } else {
                let point = mapping(crop: crop, renderSize: renderSize)(path.position(at: time)!)
                layer = cursor(recorded, at: point, pointSize: pointSize * style.size)
            }
            if opacity < 1 { layer = Self.faded(layer, by: opacity) }
            image = layer.composited(over: image)
        }
        return image.cropped(to: output)
    }

    private func normalized(_ crop: CGRect) -> CGRect {
        CGRect(x: crop.minX / sourceSize.width, y: crop.minY / sourceSize.height, width: crop.width / sourceSize.width, height: crop.height / sourceSize.height)
    }

    /// The source cropped and scaled to fill renderSize: Lanczos for the frame itself, a plain resample for the
    /// sub-frames a blur averages, which the averaging softens anyway.
    private func place(_ source: CIImage, crop: CGRect, renderSize: CGSize, sharp: Bool) -> CIImage {
        let scaleX = renderSize.width / crop.width, scaleY = renderSize.height / crop.height
        let output = CGRect(origin: .zero, size: renderSize)
        let moved = source.clampedToExtent().transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        if sharp {
            return moved.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scaleY, kCIInputAspectRatioKey: scaleX / scaleY]).cropped(to: output)
        }
        return moved.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY)).cropped(to: output)
    }

    /// Track points (fractions of the area from the top-left) to output pixels for a crop.
    private func mapping(crop: CGRect, renderSize: CGSize) -> (CGPoint) -> CGPoint {
        let width = sourceSize.width, height = sourceSize.height
        let scaleX = renderSize.width / crop.width, scaleY = renderSize.height / crop.height
        return { point in CGPoint(x: (point.x * width - crop.minX) * scaleX, y: ((1 - point.y) * height - crop.minY) * scaleY) }
    }

    /// The mean of the images, weighted evenly, in Core Image's linear working space.
    static func average(_ images: [CIImage]) -> CIImage {
        guard images.count > 1 else { return images.first ?? CIImage.empty() }
        let weight = CGFloat(1) / CGFloat(images.count)
        return images.map { faded($0, by: weight) }.reduce(nil as CIImage?) { sum, next in
            guard let sum else { return next }
            return next.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: sum])
        } ?? CIImage.empty()
    }

    /// Scales every channel, which for premultiplied pixels fades the picture evenly.
    static func faded(_ image: CIImage, by amount: Double) -> CIImage {
        let value = CGFloat(min(max(amount, 0), 1))
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: value, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: value, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: value, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: value),
        ])
    }

    /// The cursor in the style's shape with its hot spot at point.
    private func cursor(_ recorded: Shape, at point: CGPoint, pointSize: CGFloat) -> CIImage {
        switch style.shape {
        case .recorded: return picture(recorded, at: point, pointSize: pointSize)
        case .arrow: return picture(arrow, at: point, pointSize: pointSize)
        case .dot: return dot(at: point, pointSize: pointSize)
        case .highlight:
            let radius = 20 * pointSize
            let color = rippleColor
            let halo = disc(radius: radius, at: point, edge: max(1, 3 * pointSize), color: CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0.38))
            return picture(recorded, at: point, pointSize: pointSize).composited(over: halo)
        }
    }

    private func picture(_ shape: Shape, at point: CGPoint, pointSize: CGFloat) -> CIImage {
        let extent = shape.image.extent
        guard extent.width > 0, extent.height > 0 else { return CIImage.empty() }
        let scale = shape.size.width * pointSize / extent.width
        let hot = CGPoint(x: shape.hotSpot.x * pointSize, y: (shape.size.height - shape.hotSpot.y) * pointSize)
        let placed = shape.image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY).scaledBy(x: scale, y: scale), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: point.x - hot.x, y: point.y - hot.y))
        return placed.composited(over: shadow(of: placed, pointSize: pointSize))
    }

    /// A soft drop shadow, like the one the system draws under its own cursor.
    private func shadow(of image: CIImage, pointSize: CGFloat) -> CIImage {
        image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.35),
            ])
            .applyingGaussianBlur(sigma: Double(max(1, 1.6 * pointSize)))
            .transformed(by: CGAffineTransform(translationX: 0, y: -0.8 * pointSize))
    }

    /// A dark dot with a white rim, centred on the pointer.
    private func dot(at point: CGPoint, pointSize: CGFloat) -> CIImage {
        let radius = 8 * pointSize
        let rim = disc(radius: radius, at: point, edge: max(0.75, pointSize * 0.5), color: CIColor(red: 1, green: 1, blue: 1))
        let core = disc(radius: radius - 2 * pointSize, at: point, edge: max(0.75, pointSize * 0.5), color: CIColor(red: 0.1, green: 0.1, blue: 0.12))
        let face = core.composited(over: rim)
        return face.composited(over: shadow(of: face, pointSize: pointSize))
    }

    private func disc(radius: CGFloat, at point: CGPoint, edge: CGFloat, color: CIColor) -> CIImage {
        CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: point), "inputRadius0": max(0, radius - edge), "inputRadius1": radius + edge,
            "inputColor0": color, "inputColor1": CIColor.clear,
        ])?.outputImage?.cropped(to: CGRect(x: point.x - radius - edge, y: point.y - radius - edge, width: (radius + edge) * 2, height: (radius + edge) * 2))
            ?? CIImage.empty()
    }

    /// A ring that grows and fades from the click, like the recording-time click highlight.
    private func ripple(progress: Double, at point: CGPoint, pointSize: CGFloat) -> CIImage {
        let eased = 1 - pow(1 - progress, 3)
        let radius = (6 + 22 * eased) * pointSize * style.size
        let line = 2.2 * pointSize * style.size
        let alpha = pow(1 - progress, 1.4)
        let edge = max(0.75, pointSize * 0.5)
        let color = rippleColor
        let stroke = CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0.85 * alpha)
        let fill = CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0.22 * alpha)
        let ring = disc(radius: radius, at: point, edge: edge, color: stroke)
            .applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: disc(radius: radius - line, at: point, edge: edge, color: stroke)])
        return ring.composited(over: disc(radius: radius - line, at: point, edge: edge, color: fill))
    }

    fileprivate static func shape(from recorded: CursorShape) -> Shape? {
        guard recorded.width > 0, recorded.height > 0, let image = CIImage(data: recorded.png),
              image.extent.width <= 4 * recorded.width + 1, image.extent.height <= 4 * recorded.height + 1 else { return nil }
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
