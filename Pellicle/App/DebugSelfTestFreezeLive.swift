#if DEBUG
import AppKit
import CoreMedia
import ImageIO
import Imaging
import ScreenCaptureKit

/// Suite `freeze-live`, run with `-pellicleLiveOverlay YES`: records the display while the area overlay opens over its
/// frozen frame and is cancelled. Every frame must be the live screen under the dim: same scale, same place, same
/// colours, with no window animation zooming, cross-fading or blurring the frame as it goes up or comes down.
/// With `dir`, the screen just before, the first overlay frame and the first frame after it closes are written there as PNGs.
extension DebugSelfTest {
    static func freezeLive(directory: URL?) async {
        guard QuietMode.liveOverlay else { return check("live overlay", false, "launch with -pellicleLiveOverlay YES") }
        SettingsStore.shared.freezeScreen = true
        guard Permissions.hasScreenRecording else { return check("screen recording", false, "missing, nothing to freeze") }
        let screen = NSScreen.screens[0]
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            return check("display", false, "no SCDisplay for the main screen")
        }
        // One of Pellicle's own windows on screen, as a Quick Access card or a pin would be: the frozen frame must keep it.
        let marker = liveMarker(on: screen)
        defer { marker.orderOut(nil) }
        let markerRect = Displays.globalRect(fromAppKit: marker.frame)
        info("screen", "\(screen.localizedName) \(Int(screen.frame.width))x\(Int(screen.frame.height)) pt at \(screen.backingScaleFactor)x, \(screen.colorSpace?.localizedName ?? "?"), EDR headroom \(screen.maximumExtendedDynamicRangeColorComponentValue)")

        // Half the point size keeps each frame small enough to hold in memory and still shows a 1% zoom as 4 px at the edges.
        let recorder = FrameRecorder(width: Int(display.frame.width) / 2, height: Int(display.frame.height) / 2)
        let configuration = SCStreamConfiguration()
        configuration.width = recorder.width
        configuration.height = recorder.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.displayP3
        configuration.showsCursor = false
        configuration.queueDepth = 8
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: nil)
        do {
            try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
            try await stream.startCapture()
        } catch {
            return check("display recording", false, error.localizedDescription)
        }
        await pause(0.3)

        // Text capture can't pick windows, so the dim covers the whole display and nothing is highlighted.
        let selected = now()
        let task = Task { await AreaSelectionOverlay.select(purpose: .text, activating: false) }
        guard let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }),
              let overlay = AreaSelectionOverlay.active else {
            try? await stream.stopCapture()
            task.cancel()
            return check("overlay opens", false, "no overlay panel")
        }
        await pause(0.35)
        let chrome = chromeRects(panel.overlayView, mouse: Displays.globalPoint(fromAppKit: overlay.mouse))
        let frozen = overlay.isFrozen
        let capturedMarker = overlay.snapshots[screen.displayID].flatMap { snapshot in
            CaptureService.shared.capture(markerRect.insetBy(dx: 20, dy: 20), from: snapshot, of: screen)?.image
        }
        let cancelled = now()
        overlay.cancel()
        _ = await task.value
        await pause(0.35)
        try? await stream.stopCapture()
        marker.orderOut(nil)
        check("the overlay showed a frozen frame", frozen, "")

        let frames = recorder.finish()
        let scale = CGFloat(recorder.width) / screen.frame.width
        func pixels(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale) }
        let mask = FrameMatch.Mask(width: recorder.width, height: recorder.height, ignoring: (chrome + [markerRect]).map { pixels($0).insetBy(dx: -2, dy: -2) })
        let markerOnly = FrameMatch.Mask(width: recorder.width, height: recorder.height, ignoring: chrome.map { pixels($0).insetBy(dx: -2, dy: -2) },
                                         only: pixels(markerRect).insetBy(dx: 4, dy: 4))
        // The first frame that dims is the overlay going up; the frame before it is the screen the frozen frame copies.
        guard let firstAfter = frames.firstIndex(where: { $0.time >= selected }), firstAfter > 0,
              let opening = frames.indices.dropFirst(firstAfter).first(where: { FrameMatch.compare(frames[$0].pixels, frames[$0 - 1].pixels, mask: mask).changed }),
              let live = frames.last, live.time > cancelled else {
            return check("frames recorded", false, "\(frames.count) frames, no overlay among them")
        }
        let reference = frames[opening - 1]
        func describe(_ frame: RecordedFrame, _ match: FrameMatch.Result) -> String {
            String(format: "%+.0f ms %@", (frame.time - selected) * 1000, match.summary)
        }
        var shown: [(frame: RecordedFrame, match: FrameMatch.Result)] = []
        var between: [String] = []
        var zoomed: [String] = []
        for frame in frames[opening...] {
            let match = FrameMatch.compare(frame.pixels, reference.pixels, mask: mask)
            let isOverlay = match.changed && match.isDimmedCopy && match.zoom == 1
            if isOverlay {
                shown.append((frame, match))
                continue
            }
            if frame.time > cancelled, !FrameMatch.compare(frame.pixels, live.pixels, mask: mask).changed,
               FrameMatch.compare(frame.pixels, live.pixels, mask: mask).isDimmedCopy { continue }
            between.append(describe(frame, match))
            if match.zoom != 1 { zoomed.append(describe(frame, match)) }
        }
        check("frames recorded", shown.count > 3, "\(frames.count) frames, \(shown.count) with the overlay up")
        check("the overlay never zooms the frozen frame as it opens or closes", zoomed.isEmpty, zoomed.prefix(4).joined(separator: "; "))
        let worst = shown.max { $0.match.residual < $1.match.residual }
        check("every frame shows the screen under an even dim or the live screen, nothing in between", between.isEmpty,
              between.isEmpty ? "worst overlay frame " + (worst.map { describe($0.frame, $0.match) } ?? "") : between.prefix(4).joined(separator: "; "))
        let opened = shown.first.map { ($0.frame.time - selected) * 1000 } ?? 0
        let lastShown = shown.last.map { ($0.frame.time - cancelled) * 1000 } ?? 0
        info("timing", String(format: "first overlay frame %.0f ms after the overlay was asked for, last %.0f ms after cancel", opened, lastShown))

        if let steady = shown.last(where: { $0.frame.time < cancelled }) {
            let gains = steady.match.gains
            check("the frozen frame keeps the screen's colours under the dim", gains.max()! - gains.min()! < 0.012 && abs(gains[0] - 0.62) < 0.03,
                  describe(steady.frame, steady.match))
            let kept = FrameMatch.compare(steady.frame.pixels, reference.pixels, mask: markerOnly)
            check("Pellicle's own windows stay in the frozen frame", kept.isDimmedCopy && kept.gains.allSatisfy { abs($0 - gains[0]) < 0.03 },
                  kept.summary)
        }
        let markerCentre = (Int((markerRect.midY * scale).rounded()) * recorder.width + Int((markerRect.midX * scale).rounded())) * 4
        let shownMarker = [reference.pixels[markerCentre + 2], reference.pixels[markerCentre + 1], reference.pixels[markerCentre]].map(Int.init)
        if let capturedMarker, let sampled = PixelSampler.color(in: capturedMarker, x: capturedMarker.width / 2, y: capturedMarker.height / 2) {
            let inCapture = [Int(sampled.red), Int(sampled.green), Int(sampled.blue)]
            let distance = zip(inCapture, shownMarker).map { abs($0 - $1) }.reduce(0, +)
            check("captures cut from the frozen frame still leave Pellicle's windows out", distance > 90,
                  "on screen \(shownMarker), in the capture \(inCapture)")
        } else {
            check("captures cut from the frozen frame still leave Pellicle's windows out", false, "no capture of the marker's area")
        }

        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var picks = [("screen-before", reference)]
            if let first = shown.first { picks.append(("overlay-first-frame", first.frame)) }
            if let gone = frames.first(where: { $0.time > cancelled }) { picks.append(("first-frame-after-cancel", gone)) }
            for (name, frame) in picks {
                recorder.writePNG(frame, to: directory.appendingPathComponent("\(name).png"))
            }
        }
    }

    private static func liveMarker(on screen: NSScreen) -> NSPanel {
        let size = NSSize(width: 260, height: 160)
        let frame = NSRect(x: screen.visibleFrame.maxX - size.width - 40, y: screen.visibleFrame.minY + 40, width: size.width, height: size.height)
        let marker = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        marker.identifier = QuietMode.liveWindow
        marker.level = .floating
        marker.backgroundColor = NSColor(srgbRed: 1, green: 0.1, blue: 0.6, alpha: 1)
        marker.hasShadow = false
        marker.animationBehavior = .none
        marker.isReleasedWhenClosed = false
        marker.orderFrontRegardless()
        return marker
    }

    private static func now() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }
}

struct RecordedFrame {
    var time: Double
    var pixels: [UInt8]
}

/// One frame of the display against the frame before the overlay opened, both BGRA at the same size.
enum FrameMatch {
    struct Mask {
        var width: Int
        var height: Int
        var ignoring: [CGRect]
        /// Compare only inside this rect.
        var only: CGRect?

        func ignores(_ x: Int, _ y: Int) -> Bool {
            let point = CGPoint(x: x, y: y)
            return only.map { !$0.contains(point) } ?? false || ignoring.contains { $0.contains(point) }
        }
    }

    struct Result {
        /// Gain per channel, R G B: the dim shows as an even gain on all three.
        var gains: [Double]
        /// Mean difference in 8-bit levels once the gains are applied.
        var residual: Double
        /// Share of 8 px tiles where some pixel is more than 16 levels off after the gains.
        var offTiles: Double
        /// The zoom about the centre that fits best, 1 when the frame isn't scaled.
        var zoom: Double

        var changed: Bool { gains.contains { abs($0 - 1) > 0.01 } }
        var isDimmedCopy: Bool { residual < 3 && offTiles < 0.03 }
        var summary: String {
            String(format: "gain R %.3f G %.3f B %.3f, off %.2f levels, %.1f%% tiles off, zoom %.3f", gains[0], gains[1], gains[2], residual, offTiles * 100, zoom)
        }
    }

    static func compare(_ frame: [UInt8], _ base: [UInt8], mask: Mask) -> Result {
        let width = mask.width, height = mask.height
        var samples: [Int] = []
        for y in stride(from: 6, to: height - 6, by: 3) {
            for x in stride(from: 6, to: width - 6, by: 3) where !mask.ignores(x, y) { samples.append(y * width + x) }
        }
        return frame.withUnsafeBufferPointer { f in
            base.withUnsafeBufferPointer { b in
                func fit(_ zoom: Double) -> (gains: [Double], residual: Double) {
                    let cx = Double(width) / 2, cy = Double(height) / 2
                    var pairs: [(Int, Int)] = []
                    pairs.reserveCapacity(samples.count)
                    for index in samples {
                        let x = index % width, y = index / width
                        let bx = Int((cx + (Double(x) - cx) / zoom).rounded()), by = Int((cy + (Double(y) - cy) / zoom).rounded())
                        if bx >= 0, bx < width, by >= 0, by < height { pairs.append((index, by * width + bx)) }
                    }
                    // The median ratio, so a window that's in one frame and not the other can't skew the gain for the rest.
                    var gains = [1.0, 1.0, 1.0]
                    for channel in 0..<3 {
                        var ratios: [Double] = []
                        ratios.reserveCapacity(pairs.count)
                        for (i, j) in pairs {
                            let bv = Double(b[j * 4 + 2 - channel])
                            if bv >= 48 { ratios.append(Double(f[i * 4 + 2 - channel]) / bv) }
                        }
                        if ratios.count > 50 {
                            ratios.sort()
                            gains[channel] = ratios[ratios.count / 2]
                        }
                    }
                    var total = 0.0
                    for (i, j) in pairs {
                        for channel in 0..<3 { total += abs(Double(f[i * 4 + 2 - channel]) - gains[channel] * Double(b[j * 4 + 2 - channel])) }
                    }
                    return (gains, total / Double(max(1, pairs.count * 3)))
                }
                let flat = fit(1)
                var zoom = 1.0, best = flat.residual
                if flat.residual >= 1.5 {
                    for step in 0..<16 {
                        let candidate = 0.97 + Double(step) * 0.002
                        let residual = fit(candidate).residual
                        if residual < best - 0.25 { (zoom, best) = (candidate, residual) }
                    }
                }
                var tiles = 0, off = 0
                for ty in stride(from: 0, through: height - 8, by: 8) {
                    for tx in stride(from: 0, through: width - 8, by: 8) where !mask.ignores(tx + 4, ty + 4) {
                        tiles += 1
                        tile: for y in ty..<(ty + 8) {
                            for x in tx..<(tx + 8) {
                                let i = (y * width + x) * 4
                                for channel in 0..<3 where abs(Double(f[i + 2 - channel]) - flat.gains[channel] * Double(b[i + 2 - channel])) > 16 {
                                    off += 1
                                    break tile
                                }
                            }
                        }
                    }
                }
                return Result(gains: flat.gains, residual: flat.residual, offTiles: Double(off) / Double(max(1, tiles)), zoom: zoom)
            }
        }
    }
}

private nonisolated final class FrameRecorder: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "freeze-live")
    let width: Int
    let height: Int
    private var frames: [RecordedFrame] = []

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let image = CMSampleBufferGetImageBuffer(buffer),
              CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(image)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { destination in
            for row in 0..<height {
                destination.baseAddress!.advanced(by: row * width * 4).copyMemory(from: base.advanced(by: row * rowBytes), byteCount: width * 4)
            }
        }
        frames.append(RecordedFrame(time: CMSampleBufferGetPresentationTimeStamp(buffer).seconds, pixels: pixels))
    }

    func finish() -> [RecordedFrame] {
        queue.sync { frames }
    }

    func writePNG(_ frame: RecordedFrame, to url: URL) {
        guard let provider = CGDataProvider(data: Data(frame.pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
#endif
