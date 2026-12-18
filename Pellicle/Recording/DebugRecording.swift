#if DEBUG
import AppKit
import AVFoundation
import Naming
import OSLog

enum DebugRecording {
    nonisolated(unsafe) private static var preview: [NSWindow] = []

    /// A frame window is mostly transparent, and window captures crop to what's drawn; a fill too faint to
    /// see keeps captures at the window's full size so they line up with the bars.
    static func keepFullBounds(_ frame: RecordingFrameWindow) {
        frame.contentView?.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.004).cgColor
    }

    static func showCountdown(rect: CGRect, number: Int, total: Int) {
        let frame = RecordingFrameWindow(globalRect: rect)
        keepFullBounds(frame)
        frame.show()
        let countdown = CountdownWindow(globalRect: rect)
        countdown.show(number, of: total)
        countdown.debugFreeze()
        preview = [frame, countdown]
    }

    static func showSetup(rect: CGRect, gif: Bool) {
        let frame = RecordingFrameWindow(globalRect: rect)
        keepFullBounds(frame)
        frame.show()
        let panel = RecordingSetupPanel(area: rect, gif: gif)
        panel.present()
        preview = [frame, panel]
    }

    static func showFrame(rect: CGRect, style: RecordingFrameWindow.Style) {
        let frame = RecordingFrameWindow(globalRect: rect)
        frame.apply(style, animated: false)
        keepFullBounds(frame)
        frame.show()
        preview = [frame]
    }

    static func showClickHighlight(rect: CGRect) {
        let window = ClickHighlightWindow(globalRect: rect)
        window.orderFrontRegardless()
        preview = [window]
        Logger.pellicle.info("click highlight window \(window.windowNumber)")
        let center = Displays.appKitRect(fromGlobal: rect)
        Task {
            for _ in 0..<150 {
                window.pulse(atScreen: NSPoint(x: center.midX, y: center.midY))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    static func deliver(_ capture: Capture, gif: Bool, out: URL?) async {
        var capture = capture
        guard case .video(let video, _) = capture.kind else { return }
        let settings = SettingsStore.shared
        if gif {
            let target = video.deletingPathExtension().appendingPathExtension("gif")
            do {
                try await GIFConverter.convert(video: video, to: target, fps: settings.gifFPS, maxWidth: settings.gifMaxWidth) { _ in }
                capture.kind = .video(video, gifURL: target)
            } catch {
                Logger.pellicle.error("debug GIF conversion failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if let out, let media = capture.mediaURL {
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            let destination = unusedURL(like: out)
            do {
                try FileManager.default.copyItem(at: media, to: destination)
                Logger.pellicle.info("debug recording saved \(destination.path, privacy: .public)")
            } catch {
                Logger.pellicle.error("debug recording copy failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        QuickAccessController.shared.show(capture)
    }

    /// out when it's free, otherwise "name 2.ext" and so on, so a debug route never replaces an existing file.
    static func unusedURL(like out: URL) -> URL {
        let folder = out.deletingLastPathComponent()
        let name = FilenameTemplate.uniqueFileName(base: out.deletingPathExtension().lastPathComponent, fileExtension: out.pathExtension) {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        return folder.appendingPathComponent(name)
    }

    /// Writes a short moving-gradient mp4 so the video and GIF paths can be tested without screen access.
    static func makeSyntheticVideo(seconds: Double, to url: URL, fps: Int = 30) async throws {
        let size = CGSize(width: 480, height: 300)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frames = Int(seconds * Double(fps))
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw RecordingError.emptyFile
            }
            draw(frame: index, of: frames, into: buffer, size: size)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    private static func draw(frame: Int, of total: Int, into buffer: CVPixelBuffer, size: CGSize) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        let progress = CGFloat(frame) / CGFloat(max(total - 1, 1))
        context.setFillColor(NSColor(hue: progress * 0.6, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(NSColor.white.cgColor)
        let x = 30 + (size.width - 120) * progress
        context.fillEllipse(in: CGRect(x: x, y: size.height / 2 - 40, width: 80, height: 80))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("frame \(frame)" as NSString).draw(at: NSPoint(x: 16, y: 16), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .bold), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
    }
}
#endif
