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
    static func showBubble(rect: CGRect, hover: Bool, frame showsFrame: Bool = true, fullFrame: Bool = false) {
        let bubble = CameraBubbleWindow(globalArea: rect, deviceID: nil)
        if fullFrame { bubble.setFullFrame(true, animated: false) }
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
    static func showKeystrokes(rect: CGRect, spec: String, mode: KeystrokeFeed.Mode, position: KeystrokePosition = .bottom,
                               size: KeystrokeSize = .medium, style: KeystrokeStyle = .dark) {
        let overlay = KeystrokeOverlayWindow(globalArea: rect, mode: mode, position: position, size: size, style: style)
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
                window.pulse(atScreen: NSPoint(x: center.midX, y: center.midY), holdFor: 0.15)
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
    /// with a quiet 440 Hz tone when audio is on. `scene` draws a desktop with a window and a moving pointer instead.
    static func makeSyntheticVideo(seconds: Double, to url: URL, fps: Int = 30, size: CGSize = CGSize(width: 480, height: 300), audio: Bool = false, scene: Bool = false, fragmented: Bool = false, bitRate: Int? = nil) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        if fragmented { writer.movieFragmentInterval = StreamRecorder.fragmentInterval }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ].merging(bitRate.map { [AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: $0]] } ?? [:]) { $1 })
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        // Fragments are written as a live recording writes them, so the movie is laid out the way a real one is.
        input.expectsMediaDataInRealTime = fragmented
        writer.add(input)
        let sampleRate = 48_000
        var tone: (input: AVAssetWriterInput, format: CMAudioFormatDescription)?
        if audio {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
            ])
            audioInput.expectsMediaDataInRealTime = fragmented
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
                draw(frame: videoIndex, of: frames, into: buffer, size: size, scene: scene, busy: bitRate != nil)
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

    /// `busy` scatters changing tiles over the picture, so the encoder has as much to do as on a busy screen.
    private static func draw(frame: Int, of total: Int, into buffer: CVPixelBuffer, size: CGSize, scene: Bool, busy: Bool = false) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        let progress = CGFloat(frame) / CGFloat(max(total - 1, 1))
        if scene {
            drawScene(progress: progress, in: context, size: size)
            return
        }
        context.setFillColor(NSColor(hue: progress * 0.6, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        if busy {
            var seed = UInt64(frame &+ 1) &* 0x9E37_79B9_7F4A_7C15
            func next() -> CGFloat {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                return CGFloat(seed % 10_000) / 10_000
            }
            for _ in 0..<1_500 {
                context.setFillColor(CGColor(red: next(), green: next(), blue: next(), alpha: 1))
                context.fill(CGRect(x: next() * size.width, y: next() * size.height, width: 6 + next() * 40, height: 6 + next() * 24))
            }
        }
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

    /// A wallpaper, an app window with a sidebar and rows, and a pointer that wanders over it and clicks a row.
    private static func drawScene(progress: CGFloat, in context: CGContext, size: CGSize) {
        let unit = size.height / 900
        let space = CGColorSpaceCreateDeviceRGB()
        let wallpaper = [NSColor(srgbRed: 0.16, green: 0.22, blue: 0.48, alpha: 1).cgColor, NSColor(srgbRed: 0.5, green: 0.3, blue: 0.62, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: space, colors: wallpaper as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }

        let window = CGRect(x: size.width * 0.12, y: size.height * 0.1, width: size.width * 0.76, height: size.height * 0.78)
        let radius = 14 * unit
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14 * unit), blur: 40 * unit, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        context.setFillColor(NSColor(white: 0.98, alpha: 1).cgColor)
        context.addPath(CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        let titlebar = 52 * unit
        let sidebar = CGRect(x: window.minX, y: window.minY, width: window.width * 0.24, height: window.height)
        context.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor)
        context.fill(sidebar)
        let lights: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
        for (index, color) in lights.enumerated() {
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: window.minX + (20 + CGFloat(index) * 20) * unit, y: window.maxY - 32 * unit, width: 12 * unit, height: 12 * unit))
        }
        let rowHeight = 44 * unit
        let selectedRow = progress > 0.62 ? 3 : 1
        for row in 0..<8 {
            let y = window.maxY - titlebar - 20 * unit - CGFloat(row + 1) * rowHeight
            let line = CGRect(x: sidebar.minX + 14 * unit, y: y, width: sidebar.width - 28 * unit, height: rowHeight - 8 * unit)
            if row == selectedRow {
                context.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor)
                context.addPath(CGPath(roundedRect: line, cornerWidth: 8 * unit, cornerHeight: 8 * unit, transform: nil))
                context.fillPath()
            }
            context.setFillColor(row == selectedRow ? NSColor.white.cgColor : NSColor(white: 0.62, alpha: 1).cgColor)
            context.fill(CGRect(x: line.minX + 14 * unit, y: line.midY - 5 * unit, width: line.width * (0.45 + CGFloat(row % 3) * 0.12), height: 10 * unit))
            let content = CGRect(x: sidebar.maxX + 32 * unit, y: y, width: window.maxX - sidebar.maxX - 64 * unit, height: rowHeight - 8 * unit)
            context.setFillColor(NSColor(white: row == 0 ? 0.2 : 0.8, alpha: 1).cgColor)
            context.fill(CGRect(x: content.minX, y: content.midY - 6 * unit, width: content.width * (row == 0 ? 0.4 : 0.55 + CGFloat(row % 4) * 0.1), height: row == 0 ? 16 * unit : 10 * unit))
        }
        context.restoreGState()

        // The pointer eases along a curve from the top right to the fourth sidebar row, and clicks there.
        let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
        let from = CGPoint(x: window.maxX - window.width * 0.2, y: window.maxY - window.height * 0.25)
        let to = CGPoint(x: sidebar.midX, y: window.maxY - titlebar - 20 * unit - 4 * rowHeight + rowHeight / 2)
        let bend = CGPoint(x: (from.x + to.x) / 2, y: window.minY + window.height * 0.15)
        let t = min(eased / 0.62, 1)
        let point = CGPoint(
            x: (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * bend.x + t * t * to.x,
            y: (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * bend.y + t * t * to.y
        )
        if progress > 0.62 && progress < 0.8 {
            let ring = (progress - 0.62) / 0.18
            context.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(1 - ring).cgColor)
            context.setLineWidth(3 * unit)
            let r = (10 + 26 * ring) * unit
            context.strokeEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
        }
        let s = 1.6 * unit
        let arrow = CGMutablePath()
        let tip = CGPoint(x: point.x, y: point.y)
        for (dx, dy) in [(0.0, 0.0), (0, -17), (4, -13), (7, -20), (10, -19), (7, -12), (12, -12), (0, 0)] as [(CGFloat, CGFloat)] {
            let p = CGPoint(x: tip.x + dx * s, y: tip.y + dy * s)
            if dx == 0 && dy == 0 && arrow.isEmpty { arrow.move(to: p) } else { arrow.addLine(to: p) }
        }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -2 * unit), blur: 4 * unit, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(arrow)
        context.fillPath()
        context.restoreGState()
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1.5 * unit)
        context.setLineJoin(.round)
        context.addPath(arrow)
        context.strokePath()
    }
}
#endif