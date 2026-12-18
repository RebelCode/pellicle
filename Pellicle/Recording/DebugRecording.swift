#if DEBUG
import AppKit
import AVFoundation
import Naming
import OSLog
import Recording

enum DebugRecording {
    nonisolated(unsafe) private static var preview: [NSWindow] = []

    /// A frame window is mostly transparent, and window captures crop to what's drawn; a fill too faint to
    /// see keeps captures at the window's full size so they line up with the bars.
    static func keepFullBounds(_ frame: RecordingFrameWindow) {
        frame.contentView?.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.004).cgColor
    }

    /// The self-timer has no recording frame around it, only the dial.
    static func showCountdown(rect: CGRect, number: Int, total: Int, kind: CountdownWindow.Kind = .recording) {
        let countdown = CountdownWindow(globalRect: rect, kind: kind)
        countdown.show(number, of: total)
        countdown.debugFreeze()
        guard kind == .recording else {
            preview = [countdown]
            return
        }
        let frame = RecordingFrameWindow(globalRect: rect)
        keepFullBounds(frame)
        frame.show()
        countdown.orderFrontRegardless()
        preview = [frame, countdown]
    }

    static func showSetup(rect: CGRect, gif: Bool, camera: Bool = false, notice: RecordingSetupPanel.Notice? = nil) {
        let frame = RecordingFrameWindow(globalRect: rect)
        keepFullBounds(frame)
        frame.show()
        var windows: [NSWindow] = [frame]
        if camera {
            let bubble = CameraBubbleWindow(globalArea: rect, deviceID: nil)
            Task { await bubble.show() }
            windows.append(bubble)
        }
        let panel = RecordingSetupPanel(area: rect, gif: gif)
        panel.present()
        if let notice { panel.showNotice(notice) }
        preview = windows + [panel]
    }

    /// The camera bubble on its test pattern, optionally with its hover bar, inside a recording frame.
    static func showBubble(rect: CGRect, hover: Bool, frame showsFrame: Bool = true) {
        let bubble = CameraBubbleWindow(globalArea: rect, deviceID: nil)
        if showsFrame {
            let frame = RecordingFrameWindow(globalRect: rect)
            frame.apply(.recording, animated: false)
            keepFullBounds(frame)
            frame.show()
            preview = [frame, bubble]
        } else {
            preview.append(bubble)
        }
        Task {
            await bubble.show()
            if hover { bubble.debugShowBar() }
        }
    }

    /// The keystroke overlay holding what `spec` presses, e.g. "cmd+shift+4" or "text:Hello".
    static func showKeystrokes(rect: CGRect, spec: String, mode: KeystrokeFeed.Mode) {
        let overlay = KeystrokeOverlayWindow(globalArea: rect, mode: mode)
        let bubble = preview.compactMap { $0 as? CameraBubbleWindow }.first
        overlay.obstacle = { bubble?.frame }
        overlay.start()
        for keystroke in keystrokes(spec) { overlay.receive(keystroke) }
        overlay.debugHold()
        preview.append(overlay)
    }

    /// Comma-separated presses: "cmd+shift+4", "return", "z", or "text:Some words" for typing.
    static func keystrokes(_ spec: String) -> [Keystroke] {
        let names: [String: UInt16] = [
            "return": 36, "tab": 48, "space": 49, "delete": 51, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "f1": 122,
        ]
        let modifierNames: [String: KeyModifiers] = ["ctrl": .control, "opt": .option, "shift": .shift, "cmd": .command]
        return spec.split(separator: ",").flatMap { item -> [Keystroke] in
            if item.hasPrefix("text:") {
                return item.dropFirst(5).map { character in
                    let typed = String(character)
                    return Keystroke(keyCode: character == " " ? 49 : 0, base: typed.lowercased(), typed: typed,
                                     modifiers: character.isUppercase ? [.shift] : [])
                }
            }
            var modifiers: KeyModifiers = []
            var key = ""
            for part in item.split(separator: "+").map({ $0.lowercased() }) {
                if let modifier = modifierNames[part] { modifiers.insert(modifier) } else { key = part }
            }
            return [Keystroke(keyCode: names[key] ?? 0, base: key, modifiers: modifiers)]
        }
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

    /// Writes a short moving-gradient mp4 so the video and GIF paths can be tested without screen access,
    /// with a quiet 440 Hz tone when audio is on.
    static func makeSyntheticVideo(seconds: Double, to url: URL, fps: Int = 30, size: CGSize = CGSize(width: 480, height: 300), audio: Bool = false) async throws {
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
        let sampleRate = 48_000
        var tone: (input: AVAssetWriterInput, format: CMAudioFormatDescription)?
        if audio {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
            ])
            writer.add(audioInput)
            tone = (audioInput, try toneFormat(sampleRate: sampleRate))
        }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frames = Int(seconds * Double(fps))
        let perFrame = sampleRate / fps
        var videoIndex = 0
        var audioIndex = tone == nil ? frames : 0
        // Feed whichever input is ready: the writer interleaves, and holding one back while waiting on the other stalls it.
        while videoIndex < frames || audioIndex < frames {
            if let error = writer.error { throw error }
            var moved = false
            if videoIndex < frames && input.isReadyForMoreMediaData {
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                    throw RecordingError.emptyFile
                }
                draw(frame: videoIndex, of: frames, into: buffer, size: size)
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(videoIndex), timescale: CMTimeScale(fps)))
                videoIndex += 1
                if videoIndex == frames { input.markAsFinished() }
                moved = true
            }
            if let tone, audioIndex < frames && tone.input.isReadyForMoreMediaData {
                tone.input.append(try toneBuffer(start: audioIndex * perFrame, count: perFrame, sampleRate: sampleRate, format: tone.format))
                audioIndex += 1
                // Finish each input as soon as it runs out, or the writer waits on it to interleave the other.
                if audioIndex == frames { tone.input.markAsFinished() }
                moved = true
            }
            if !moved { try await Task.sleep(for: .milliseconds(2)) }
        }
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    private static func toneFormat(sampleRate: Int) throws -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard let format else { throw RecordingError.emptyFile }
        return format
    }

    private static func toneBuffer(start: Int, count: Int, sampleRate: Int, format: CMAudioFormatDescription) throws -> CMSampleBuffer {
        let samples = (0..<count).map { offset in
            Int16(sin(2 * Double.pi * 440 * Double(start + offset) / Double(sampleRate)) * 0.15 * Double(Int16.max))
        }
        let length = count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        guard let block else { throw RecordingError.emptyFile }
        samples.withUnsafeBytes { bytes in
            _ = CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        guard let sample else { throw RecordingError.emptyFile }
        return sample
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
        let unit = size.height / 300
        let x = 30 * unit + (size.width - 120 * unit) * progress
        context.fillEllipse(in: CGRect(x: x, y: size.height / 2 - 40 * unit, width: 80 * unit, height: 80 * unit))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("frame \(frame)" as NSString).draw(at: NSPoint(x: 16 * unit, y: 16 * unit), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 22 * unit, weight: .bold), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
    }
}
#endif
