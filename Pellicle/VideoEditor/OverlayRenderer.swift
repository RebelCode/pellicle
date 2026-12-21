import AppKit
import AVFoundation
import CoreImage
import CoreText
import Recording
import Synchronization

/// A camera movie a recording kept beside it, opened once so every renderer can read frames from it.
nonisolated struct CameraClip: @unchecked Sendable {
    let asset: AVURLAsset
    let track: AVAssetTrack

    static func load(_ url: URL) async -> CameraClip? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        return CameraClip(asset: asset, track: track)
    }
}

/// Hands out the camera frame showing at a moment. Frames are decoded in order, so playback and export read the
/// movie once; a jump back, or far ahead, starts reading again just before the moment asked for.
nonisolated final class CameraFrameSource: @unchecked Sendable {
    private struct Frame {
        var time: Double
        var image: CIImage
    }

    private let clip: CameraClip
    private let lock = NSLock()
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var current: Frame?
    private var next: Frame?

    init(clip: CameraClip) {
        self.clip = clip
    }

    deinit {
        reader?.cancelReading()
    }

    /// The frame at time seconds into the camera movie; nil before its first frame or when it can't be read.
    func image(at time: Double) -> CIImage? {
        guard time.isFinite else { return nil }
        return lock.withLock {
            let ahead = next?.time ?? current?.time ?? -.infinity
            if reader == nil || time < (current?.time ?? .infinity) - 0.001 || time > ahead + 1 {
                restart(at: time)
            }
            while let upcoming = next, upcoming.time <= time + 0.0005 {
                current = upcoming
                next = read()
            }
            guard let current, time >= current.time - 0.05 else { return nil }
            return current.image
        }
    }

    private func restart(at time: Double) {
        reader?.cancelReading()
        current = nil
        next = nil
        guard let reader = try? AVAssetReader(asset: clip.asset) else { return }
        let output = AVAssetReaderTrackOutput(track: clip.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, time - 0.25), preferredTimescale: 600), duration: .positiveInfinity)
        guard reader.startReading() else { return }
        self.reader = reader
        self.output = output
        current = read()
        next = read()
    }

    private func read() -> Frame? {
        guard let output, reader?.status == .reading else { return nil }
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = sample.imageBuffer else { continue }
            return Frame(time: sample.presentationTimeStamp.seconds, image: CIImage(cvPixelBuffer: buffer))
        }
        return nil
    }
}

/// Draws the keystrokes and the camera a recording kept beside it onto each frame, where and how the editor says,
/// over the recording's picture and under the backdrop. The same renderer feeds playback, export and the copy of
/// the recording that gets them drawn in when it finishes.
nonisolated final class OverlayRenderer: @unchecked Sendable {
    let keystrokes: KeystrokeTrack?
    let keystrokeLook: KeystrokeLook
    let camera: CameraTrack?
    let cameraLayout: CameraLayout
    /// The bubble sits where it sat while recording, moving when it moved, until the editor moves or reshapes it.
    let followsRecording: Bool
    /// The recording's own size in pixels, which scales the overlays to whatever frame they're drawn on.
    let sourceSize: CGSize
    private let clip: CameraClip?
    private let frames: CameraFrameSource?
    private let pills = Mutex<[String: CGImage]>([:])

    init(
        keystrokes: KeystrokeTrack?, keystrokeLook: KeystrokeLook, camera: (track: CameraTrack, clip: CameraClip)?, cameraLayout: CameraLayout,
        followsRecording: Bool = true, sourceSize: CGSize
    ) {
        self.keystrokes = keystrokes
        self.keystrokeLook = keystrokeLook
        self.camera = camera?.track
        self.cameraLayout = cameraLayout
        self.followsRecording = followsRecording
        self.sourceSize = sourceSize
        clip = camera?.clip
        frames = camera.map { CameraFrameSource(clip: $0.clip) }
    }

    /// A renderer with the same tracks and camera movie, drawn another way. Playback keeps reading the camera where
    /// it is; an export, which runs beside playback, gets a reader of its own.
    func with(keystrokeLook: KeystrokeLook, cameraLayout: CameraLayout, followsRecording: Bool, ownCameraReader: Bool = false) -> OverlayRenderer {
        OverlayRenderer(self, keystrokeLook: keystrokeLook, cameraLayout: cameraLayout, followsRecording: followsRecording, ownCameraReader: ownCameraReader)
    }

    private init(_ other: OverlayRenderer, keystrokeLook: KeystrokeLook, cameraLayout: CameraLayout, followsRecording: Bool, ownCameraReader: Bool) {
        keystrokes = other.keystrokes
        self.keystrokeLook = keystrokeLook
        camera = other.camera
        self.cameraLayout = cameraLayout
        self.followsRecording = followsRecording
        sourceSize = other.sourceSize
        clip = other.clip
        frames = ownCameraReader ? other.clip.map { CameraFrameSource(clip: $0) } : other.frames
    }

    var drawsKeystrokes: Bool { keystrokeLook.isVisible && !(keystrokes?.isEmpty ?? true) }
    var drawsCamera: Bool { cameraLayout.isVisible && camera != nil && frames != nil }
    var isIdle: Bool { !drawsKeystrokes && !drawsCamera }

    func render(_ frame: CIImage, at time: Double) -> CIImage {
        let extent = frame.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return frame }
        var image = frame
        var bubble: CGRect?
        if drawsCamera, let (camera, rect) = cameraImage(at: time, in: extent) {
            image = camera.composited(over: image)
            bubble = rect
        }
        if drawsKeystrokes, let keys = keystrokeImage(at: time, in: extent, avoiding: bubble) {
            image = keys.composited(over: image)
        }
        return image.cropped(to: extent)
    }

    /// Pixels a recorded point takes up on a frame of this size: the recording's own density, scaled with the frame.
    private func pixelsPerPoint(in extent: CGRect, areaWidth: Double, areaHeight: Double) -> CGFloat {
        let source = sourceSize.width / CGFloat(max(areaWidth, 1))
        let scale = min(extent.width, extent.height) / max(min(sourceSize.width, sourceSize.height), 1)
        return max(0.25, source * scale)
    }

    // MARK: Camera

    private func cameraImage(at time: Double, in extent: CGRect) -> (CIImage, CGRect)? {
        guard let camera, let frames, let placement = camera.placement(at: time), !placement.hidden,
              let picture = frames.image(at: time - camera.start), picture.extent.width > 0, picture.extent.height > 0 else { return nil }
        let size = extent.size
        var topLeft: CGRect
        var radius: CGFloat
        if placement.fullFrame {
            topLeft = CGRect(origin: .zero, size: size)
            radius = 0
        } else if followsRecording && cameraLayout.shape == camera.shape {
            // Fractions of the recorded area, which is the whole frame.
            let frame = placement.frame
            topLeft = CGRect(x: frame.minX * size.width, y: frame.minY * size.height, width: frame.width * size.width, height: frame.height * size.height)
            radius = cameraLayout.cornerRadius(height: topLeft.height)
        } else {
            topLeft = cameraLayout.frame(in: size)
            radius = cameraLayout.cornerRadius(height: topLeft.height)
        }
        guard topLeft.width >= 2, topLeft.height >= 2 else { return nil }
        let rect = CGRect(x: extent.minX + topLeft.minX, y: extent.maxY - topLeft.maxY, width: topLeft.width, height: topLeft.height)
        var source = picture.transformed(by: CGAffineTransform(translationX: -picture.extent.minX, y: -picture.extent.minY))
        if cameraLayout.mirrored {
            source = source.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -source.extent.width, y: 0))
        }
        let fill = max(rect.width / source.extent.width, rect.height / source.extent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: fill, y: fill), highQualityDownsample: true)
        let placed = scaled
            .transformed(by: CGAffineTransform(translationX: rect.midX - scaled.extent.width / 2, y: rect.midY - scaled.extent.height / 2))
            .cropped(to: rect)
        guard let mask = roundedRect(rect, radius: radius, color: .white) else { return (placed, rect) }
        let clipped = placed.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
        guard !placement.fullFrame else { return (clipped, rect) }
        let ppp = rect.height / 184
        var composed = clipped
        if let rim = rimStroke(rect, radius: radius, width: max(1, ppp)) { composed = rim.composited(over: composed) }
        if let shade = roundedRect(rect, radius: radius, color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.32)) {
            let shadow = shade.applyingGaussianBlur(sigma: Double(max(2, 9 * ppp))).transformed(by: CGAffineTransform(translationX: 0, y: -3 * ppp))
            composed = composed.composited(over: shadow)
        }
        return (composed, rect)
    }

    private func roundedRect(_ rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage? {
        CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect), "inputRadius": radius, "inputColor": color,
        ])?.outputImage?.cropped(to: rect)
    }

    private func rimStroke(_ rect: CGRect, radius: CGFloat, width: CGFloat) -> CIImage? {
        CIFilter(name: "CIRoundedRectangleStrokeGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect.insetBy(dx: width / 2, dy: width / 2)), "inputRadius": max(0, radius - width / 2),
            "inputColor": CIColor(red: 1, green: 1, blue: 1, alpha: 0.22), "inputWidth": width,
        ])?.outputImage
    }

    // MARK: Keystrokes

    private func keystrokeImage(at time: Double, in extent: CGRect, avoiding bubble: CGRect?) -> CIImage? {
        guard let keystrokes, let state = keystrokes.state(at: time), state.opacity > 0 else { return nil }
        let ppp = pixelsPerPoint(in: extent, areaWidth: keystrokes.areaWidth, areaHeight: keystrokes.areaHeight)
        let look = keystrokeLook
        let scale = KeystrokeLayout.scale(areaWidth: extent.width / ppp, size: look.size)
        let unit = scale * ppp
        guard let pill = pill(for: state.display, unit: unit, style: look.style) else { return nil }
        let size = CGSize(width: pill.width, height: pill.height)
        let area = CGRect(origin: .zero, size: extent.size)
        let band = KeystrokeLayout.band(in: area, scale: unit, position: look.position)
        let inset = (16 * unit).rounded()
        var origin = KeystrokeLayout.origin(pill: size, in: band, position: look.position, edge: (26 * unit).rounded(), inset: inset)
        if let bubble {
            let local = bubble.offsetBy(dx: -extent.minX, dy: -extent.minY)
            origin = BubblePlacement.avoiding(CGRect(origin: origin, size: size), obstacle: local, within: band.insetBy(dx: inset, dy: 0)).origin
        }
        let rise = (look.position.isTop ? 6 : -6) * unit * CGFloat(1 - state.rise)
        let placed = CIImage(cgImage: pill).transformed(by: CGAffineTransform(translationX: extent.minX + origin.x, y: extent.minY + origin.y + rise))
        return state.opacity < 1 ? MotionRenderer.faded(placed, by: state.opacity) : placed
    }

    /// The pill for a display at a size, drawn once and kept while the size and style stay the same.
    private func pill(for display: KeystrokeFeed.Display, unit: CGFloat, style: KeystrokeStyle) -> CGImage? {
        let key = "\(display)|\(style.rawValue)|\(Int((unit * 100).rounded()))"
        if let cached = pills.withLock({ $0[key] }) { return cached }
        guard let image = KeystrokePillDrawing.draw(display, unit: unit, style: style) else { return nil }
        pills.withLock { cache in
            if cache.count > 96 { cache.removeAll() }
            cache[key] = image
        }
        return image
    }

    /// Holds the renderer playback draws with; edits swap it out from the main actor while frames render elsewhere.
    nonisolated final class Box: Sendable {
        private let current = Mutex<OverlayRenderer?>(nil)

        init(_ renderer: OverlayRenderer? = nil) {
            current.withLock { $0 = renderer }
        }

        var renderer: OverlayRenderer? {
            get { current.withLock { $0 } }
            set { current.withLock { $0 = newValue } }
        }
    }
}

/// The keystroke overlay's pill drawn into a bitmap: keycaps for a shortcut, or the text being typed, on a dark or
/// light rounded panel, measured as the on-screen overlay is. unit is pixels per overlay point.
nonisolated enum KeystrokePillDrawing {
    static func draw(_ display: KeystrokeFeed.Display, unit: CGFloat, style: KeystrokeStyle) -> CGImage? {
        let dark = style == .dark
        let ink = dark ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0.1, alpha: 1)
        let padding = (10 * unit).rounded()
        var items: [(width: CGFloat, height: CGFloat, draw: (CGContext, CGRect) -> Void)] = []
        var spacings: [CGFloat] = []
        var isText = false
        switch display {
        case .keys(let caps, let count):
            for cap in caps {
                let line = makeLine(cap, size: ((cap.count > 1 ? 17 : 22) * unit).rounded(), color: dark ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0.12, alpha: 1), weight: .medium)
                let height = (46 * unit).rounded()
                let depth = (3 * unit).rounded()
                let width = max(height - depth, ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + (28 * unit).rounded())
                items.append((width, height, { context, rect in drawKeycap(line, in: rect, unit: unit, dark: dark, context: context) }))
                spacings.append((7 * unit).rounded())
            }
            if count > 1 {
                let line = makeLine("×\(count)", size: (17 * unit).rounded(), color: ink.copy(alpha: 0.6) ?? ink, weight: .semibold)
                let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
                if !spacings.isEmpty { spacings[spacings.count - 1] = (10 * unit).rounded() }
                items.append((ceil(CTLineGetTypographicBounds(line, nil, nil, nil)), ceil(bounds.height + 4 * unit), { context, rect in drawLine(line, centredIn: rect, context: context) }))
                spacings.append(0)
            }
        case .text(let text):
            isText = true
            let line = makeLine(text, size: (22 * unit).rounded(), color: ink, weight: .medium)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = ceil(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            items.append((width, ceil(ascent + descent + 2 * unit), { context, rect in drawLine(line, centredIn: rect, context: context) }))
            spacings.append(0)
        }
        guard !items.isEmpty else { return nil }
        let contentWidth = items.map(\.width).reduce(0, +) + spacings.dropLast().reduce(0, +)
        let contentHeight = items.map(\.height).max() ?? 0
        let width = Int(ceil(contentWidth + padding * 2 + (isText ? 8 * unit : 0)))
        let height = Int(ceil(contentHeight + padding * 2))
        guard width > 0, height > 0, width < 8192, height < 4096, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let radius = min((18 * unit).rounded(), bounds.height / 2)
        let panel = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(panel)
        context.setFillColor(dark ? CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.86) : CGColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 0.92))
        context.fillPath()
        context.addPath(panel)
        context.setStrokeColor(dark ? CGColor(gray: 1, alpha: 0.14) : CGColor(gray: 0, alpha: 0.1))
        context.setLineWidth(max(1, unit))
        context.strokePath()
        var x = (CGFloat(width) - contentWidth) / 2
        for (index, item) in items.enumerated() {
            let rect = CGRect(x: x.rounded(), y: ((CGFloat(height) - item.height) / 2).rounded(), width: item.width, height: item.height)
            item.draw(context, rect)
            x += item.width + (index < spacings.count ? spacings[index] : 0)
        }
        return context.makeImage()
    }

    private static func makeLine(_ text: String, size: CGFloat, color: CGColor, weight: NSFont.Weight) -> CTLine {
        let font = NSFont.systemFont(ofSize: max(1, size), weight: weight) as CTFont
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    }

    private static func drawLine(_ line: CTLine, centredIn rect: CGRect, context: CGContext) {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.textPosition = CGPoint(x: (rect.midX - width / 2).rounded(), y: (rect.midY - (ascent - descent) / 2).rounded())
        CTLineDraw(line, context)
    }

    /// A raised face over a darker base, the label centred on the face, as the overlay's keycaps are drawn.
    private static func drawKeycap(_ line: CTLine, in rect: CGRect, unit: CGFloat, dark: Bool, context: CGContext) {
        let radius = (9 * unit).rounded()
        let depth = (3 * unit).rounded()
        let base = rect.insetBy(dx: 0.5, dy: 0.5)
        context.addPath(CGPath(roundedRect: base, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(CGColor(gray: dark ? 0.08 : 0.68, alpha: 0.9))
        context.fillPath()
        let face = CGRect(x: base.minX, y: base.minY + depth, width: base.width, height: base.height - depth)
        let facePath = CGPath(roundedRect: face, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.addPath(facePath)
        context.clip()
        let colors = dark ? [CGColor(gray: 0.34, alpha: 1), CGColor(gray: 0.25, alpha: 1)] : [CGColor(gray: 1, alpha: 1), CGColor(gray: 0.93, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2), colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: face.midX, y: face.maxY), end: CGPoint(x: face.midX, y: face.minY), options: [])
        }
        context.restoreGState()
        context.addPath(CGPath(roundedRect: face.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil))
        context.setStrokeColor(dark ? CGColor(gray: 1, alpha: 0.16) : CGColor(gray: 0, alpha: 0.1))
        context.setLineWidth(max(1, unit * 0.75))
        context.strokePath()
        drawLine(line, centredIn: face, context: context)
    }
}
