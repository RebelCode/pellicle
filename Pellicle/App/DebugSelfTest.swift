#if DEBUG
import Annotation
import AppKit
import AVFoundation
import Imaging
import OSLog
import Recording
import ScreenCaptureKit
import Stitching
import Synchronization
import Utilities

/// In-process checks run from the -pellicleURL launch argument. Everything is driven by calling the app's own
/// methods or handing events straight to a view, so nothing reaches the system's input; results go to a JSON file.
enum DebugSelfTest {
    private static var results: [[String: String]] = []

    static func run(suite: String, options: [String: String], out: URL?) {
        Task {
            results = []
            let started = Date()
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                info("display", "asleep: animated steps (card swipes and closes, zoom steps) can't finish until it wakes, so their checks fail")
            }
            switch suite {
            case "record": await record(gif: options["gif"] == "1", seconds: Double(options["seconds"] ?? "") ?? 3)
            case "record-race": await recordRace(cancelAfter: Double(options["cancelAt"] ?? "") ?? 0.4)
            case "record-pause": await recordPause(systemAudio: options["audio"] == "1")
            case "record-restart": await recordRestart()
            case "record-discard": await recordDiscard()
            case "record-extras": await recordExtras(frames: options["frames"].map { URL(fileURLWithPath: $0, isDirectory: true) })
            case "qao-save": await quickAccessSave()
            case "qao-stack": await quickAccessStack()
            case "qao-gif-cancel": await quickAccessCancelGIF()
            case "colour": await colourPanel()
            case "undo": await undoRuns()
            case "editor": await editorTools()
            case "editor-edit": await editorEditing()
            case "pin": await pins()
            case "scroll-cancel": await scrollCancel()
            case "scroll-feed": await scrollFeed()
            case "selection": await selection()
            case "documents": await documents()
            case "beautify": beautify()
            case "modes": await modes()
            case "integrity": await integrity()
            case "freeze": await freeze()
            case "freeze-live": await freezeLive(directory: options["dir"].map { URL(fileURLWithPath: $0, isDirectory: true) })
            case "motion": await motion()
            case "capture": await captureExtras(fixture: options["fixture"].flatMap { pid_t($0) }, out: out)
            case "canvas": await canvas()
            case "record-options": await recordOptions()
            case "record-audio": await recordAudio(microphone: options["mic"], seconds: Double(options["seconds"] ?? "") ?? 10, pauses: Int(options["pauses"] ?? "") ?? 0, mono: options["stereo"] != "1")
            case "record-mic-warning": await recordMicWarning()
            case "record-camera-full": await recordCameraFullFrame()
            case "record-recover": await recordRecover()
            case "record-finalize": await recordFinalize(out: options["dir"].map { URL(fileURLWithPath: $0, isDirectory: true) })
            case "record-recover-dir": await recordRecoverFolder(options["dir"].map { URL(fileURLWithPath: $0, isDirectory: true) })
            case "qao-pins": await quickAccessAndPins()
            case "extras": await extras()
            case "video-backdrop": await videoBackdrop()
            case "video-extras": await videoExtras()
            case "recent": await recentMenu()
            case "settings": updateSettings()
            case "output-settings": await outputSettings()
            case "annotate-tools": await annotateTools()
            case "capture-text": await captureText()
            case "upload": await upload()
            default: check("suite", false, "unknown suite \(suite)")
            }
            check("suite finished", true, String(format: "%.1fs", Date().timeIntervalSince(started)))
            if let out, let data = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: out, options: .atomic)
            }
            Logger.pellicle.info("selftest \(suite, privacy: .public) done")
            if options["quit"] != "0" { NSApp.terminate(nil) }
        }
    }

    static func check(_ name: String, _ pass: Bool, _ detail: String) {
        results.append(["name": name, "result": pass ? "PASS" : "FAIL", "detail": detail])
    }

    static func info(_ name: String, _ detail: String) {
        results.append(["name": name, "result": "INFO", "detail": detail])
    }

    static func waitFor<T>(_ seconds: Double, _ body: () -> T?) async -> T? {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let value = body() { return value }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return body()
    }

    static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// A rect in global points near the bottom-right corner of the main display.
    static func cornerRect(width: CGFloat, height: CGFloat, inset: CGFloat = 12) -> CGRect {
        let main = NSScreen.screens[0].frame
        return CGRect(x: main.width - width - inset, y: main.height - height - inset, width: width, height: height)
    }

    static var quickAccessPanels: [QuickAccessPanel] {
        NSApp.windows.compactMap { $0 as? QuickAccessPanel }.filter(\.isVisible)
    }

    /// On-screen windows this process owns, as the window server reports them.
    private static func onScreenWindows() -> [String] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let pid = ProcessInfo.processInfo.processIdentifier
        return list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.map { window in
            let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            let owner = (window[kCGWindowNumber as String] as? Int).flatMap { NSApp.window(withWindowNumber: $0) }.map { "\(type(of: $0))" } ?? "?"
            let alpha = window[kCGWindowAlpha as String] as? Double ?? -1
            return "\(owner) layer \(layer) \(Int(bounds["Width"] ?? 0))x\(Int(bounds["Height"] ?? 0)) alpha \(String(format: "%.2f", alpha))"
        }
    }

    static func strayRecordingWindows() -> [String] {
        NSApp.windows.filter { ($0 is CountdownWindow || $0 is RecordingFrameWindow || $0 is RecordingBarPanel) && $0.isVisible }.map { "\(type(of: $0))" }
    }

    private static func recordings(since date: Date) -> [URL] {
        let folder = RecordingController.recordingsDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter {
            $0.pathExtension == "mp4"
                && ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) >= date
        }
    }

    static func videoSize(_ url: URL) async -> CGSize? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize) else { return nil }
        return size
    }

    // MARK: Video backdrop

    /// sRGB bytes of one pixel, top-left origin.
    private static func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [-1, -1, -1] }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes.prefix(3).map(Int.init)
    }

    private static func near(_ pixel: [Int], _ color: RGBAColor, within tolerance: Int = 24) -> Bool {
        let target = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        return zip(pixel, target).allSatisfy { abs($0 - $1) <= tolerance }
    }

    private static func videoFrame(_ url: URL, at seconds: Double, composition: AVVideoComposition? = nil) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = composition
        return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// The backdrop on the preview and on MP4 and GIF exports: canvas size, background in the padding, rounded corners,
    /// the recording in the opening, and nothing left once it's switched off.
    private static func videoBackdrop() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-selftest-backdrop-\(UUID().uuidString)", isDirectory: true)
        let source = folder.appendingPathComponent("source.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 2, to: source, size: CGSize(width: 640, height: 400), scene: true)
        } catch {
            return check("synthetic video", false, error.localizedDescription)
        }
        guard let editor = await VideoEditorWindowController.open(url: source, focus: false) else { return check("editor opens", false, "") }
        defer { editor.window?.close() }
        let model = editor.model
        check("off by default", !model.backdrop.enabled && model.player.currentItem?.videoComposition == nil, "")

        let green = RGBAColor(hex: 0x37B37E)
        model.backdrop = BeautifyStyle(enabled: true, padding: 40, background: .solid(green), cornerRadius: 16, shadow: false, aspect: .auto)
        check("canvas adds the padding", model.canvasSize == CGSize(width: 720, height: 480), "\(model.canvasSize)")
        let preview = await waitFor(5) { model.player.currentItem?.videoComposition }
        check("preview composites the backdrop", preview?.renderSize == CGSize(width: 720, height: 480), "\(preview?.renderSize ?? .zero)")
        if let preview, let frame = await videoFrame(source, at: 0.5, composition: preview) {
            check("preview frame is framed", frame.width == 720 && near(rgb(frame, 4, 4), green) && !near(rgb(frame, 360, 240), green),
                  "corner \(rgb(frame, 4, 4)) centre \(rgb(frame, 360, 240))")
        } else {
            check("preview frame is framed", false, "no frame")
        }

        model.format = .mp4
        model.shortSide = 0
        let mp4 = folder.appendingPathComponent("framed.mp4")
        let exported = await model.debugExport(to: mp4)
        let size = await videoSize(mp4)
        check("mp4 exports at the canvas size", exported && size == CGSize(width: 720, height: 480), "\(size ?? .zero)")
        if let frame = await videoFrame(mp4, at: 0.5) {
            check("mp4 padding shows the background", near(rgb(frame, 4, 4), green) && near(rgb(frame, 715, 475), green),
                  "\(rgb(frame, 4, 4)) \(rgb(frame, 715, 475))")
            check("mp4 corners are rounded", near(rgb(frame, 41, 41), green), "\(rgb(frame, 41, 41))")
            check("mp4 recording fills the opening", !near(rgb(frame, 44, 240), green) && !near(rgb(frame, 360, 240), green),
                  "\(rgb(frame, 44, 240)) \(rgb(frame, 360, 240))")
        } else {
            check("mp4 frame", false, "unreadable")
        }

        model.setTrimStart(0.5)
        let trimmed = folder.appendingPathComponent("trimmed.mp4")
        let trimmedOK = await model.debugExport(to: trimmed)
        let trimmedLength = (try? await AVURLAsset(url: trimmed).load(.duration).seconds) ?? 0
        let trimmedSize = await videoSize(trimmed)
        check("trimmed mp4 keeps the backdrop", trimmedOK && abs(trimmedLength - model.trim.length) < 0.1 && trimmedSize == CGSize(width: 720, height: 480),
              String(format: "%.2fs of %.2fs", trimmedLength, model.trim.length))
        model.resetTrim()

        var portrait = model.backdrop
        portrait.aspect = .story
        model.backdrop = portrait
        let ratio = model.canvasSize.width / model.canvasSize.height
        check("9:16 shapes the canvas", abs(ratio - 9.0 / 16.0) < 0.005, "\(model.canvasSize)")
        model.format = .gif
        model.gifWidth = 360
        let gif = folder.appendingPathComponent("framed.gif")
        let gifOK = await model.debugExport(to: gif)
        let image = CGImageSourceCreateWithURL(gif as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        let expected = model.gifSize
        if let image {
            check("gif exports at its size", gifOK && image.width == expected.width && image.height == expected.height, "\(image.width)x\(image.height), expected \(expected.width)x\(expected.height)")
            check("gif is framed", near(rgb(image, 3, 3), green, within: 32) && near(rgb(image, 3, image.height / 2), green, within: 32)
                    && !near(rgb(image, image.width / 2, image.height / 2), green, within: 32),
                  "corner \(rgb(image, 3, 3)) centre \(rgb(image, image.width / 2, image.height / 2))")
        } else {
            check("gif exports at its size", false, "unreadable")
        }

        var off = model.backdrop
        off.enabled = false
        model.backdrop = off
        let cleared = await waitFor(3) { model.player.currentItem?.videoComposition == nil ? true : nil }
        check("switching off clears the preview", cleared == true && model.canvasSize == model.pixelSize, "\(model.canvasSize)")
    }

    // MARK: Recording

    private static func record(gif: Bool, seconds: Double) async {
        let rect = cornerRect(width: 200, height: 150)
        let started = Date()
        RecordingController.shared.debugRecord(rect: rect, seconds: seconds, gif: gif, out: nil)
        let panel = await waitFor(seconds + 40) { quickAccessPanels.first { $0.capture.isVideo && (!gif || $0.capture.isGIF) } }
        guard let panel, case .video(let video, let gifURL) = panel.capture.kind else {
            check("quick access card", false, "no card within \(seconds + 40)s; recordings \(recordings(since: started).count)")
            return
        }
        check("quick access card", panel.isVisible, "frame \(NSStringFromRect(panel.frame)) windows \(onScreenWindows())")
        info("video", video.path)
        if let gifURL { info("gif", gifURL.path) }
        info("rect", NSStringFromRect(rect))
        panel.dismiss(animated: false)
        await pause(0.3)
        check("card closed", !panel.isVisible && quickAccessPanels.isEmpty, "visible cards \(quickAccessPanels.count)")
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    static func waitUntilRecording() async -> Bool {
        await waitFor(15) { RecordingController.shared.state == .recording ? true : nil } ?? false
    }

    static func recordedVideo(within seconds: Double) async -> URL? {
        let panel = await waitFor(seconds) { quickAccessPanels.first { $0.capture.isVideo } }
        guard let panel, case .video(let video, _) = panel.capture.kind else { return nil }
        panel.dismiss(animated: false)
        return video
    }

    /// Presentation times of every video sample, read without decoding.
    private static func sampleTimes(_ url: URL) async -> [Double] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { return [] }
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times.sorted()
    }

    /// Records with the camera bubble on its test pattern and the keystroke overlay fed ⌘⇧4 twice, then reads frames
    /// back from the file: the bubble's colour and the keycaps must be in the delivered video, where the windows sat on
    /// screen. They get there by being drawn in afterwards: the recording keeps them apart, so the original beside it
    /// has neither, and the keystrokes, the camera movie and the bubble's spot are saved for the editor.
    private static func recordExtras(frames: URL?) async {
        let controller = RecordingController.shared
        let settings = SettingsStore.shared
        info("access", "screen \(Permissions.hasScreenRecording), camera \(Cameras.access), input monitoring \(CGPreflightListenEventAccess()), accessibility \(AXIsProcessTrusted())")
        info("cameras", Cameras.all.map(\.name).joined(separator: ", "))
        if let notifications = await controller.debugNotificationCenter {
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let layers = content?.windows.filter { $0.owningApplication?.processID == notifications.processID }.map(\.windowLayer) ?? []
            check("notification process found", true, "pid \(notifications.processID), window layers \(Array(Set(layers)).sorted())")
        } else {
            check("notification process found", false, "no com.apple.notificationcenterui in shareable content")
        }

        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        guard !locked else {
            check("screen unlocked", false, "the lock screen covers every window, so nothing Pellicle shows can reach a recording; run again once unlocked")
            return
        }

        settings.recordingCountdown = 0
        settings.recordingCamera = true
        settings.recordingCameraShape = .circle
        settings.recordingCameraSize = .medium
        settings.recordingCameraMirror = true
        settings.recordingCameraAnchor = nil
        settings.recordingKeystrokes = true
        settings.recordingKeystrokeMode = .allKeys
        controller.debugCameraTestPattern = true
        controller.debugKeystrokesWithoutAccess = true
        controller.debugOnlyKeptWindows = QuietMode.isOn
        defer { info("included windows", controller.debugIncludedWindows.joined(separator: "; ")) }
        info("filter", QuietMode.isOn ? "quiet mode sends windows to the back, so only the windows kept in recordings are captured" : "whole display")
        defer {
            controller.debugCameraTestPattern = false
            controller.debugKeystrokesWithoutAccess = false
            controller.debugOnlyKeptWindows = false
        }

        let rect = cornerRect(width: 560, height: 360)
        let area = Displays.appKitRect(fromGlobal: rect)
        let removeBackdrop = recordingBackdrop(area)
        defer { removeBackdrop() }
        controller.debugRecord(rect: rect, seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            controller.stop()
            return
        }
        guard let bubble = controller.debugBubble, let overlay = controller.debugKeystrokeOverlay else {
            check("bubble and overlay shown", false, "bubble \(controller.debugBubble != nil) overlay \(controller.debugKeystrokeOverlay != nil)")
            controller.stop()
            return
        }
        let started = Date()
        let listed = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true))?.windows ?? []
        for (name, window) in [("bubble", bubble as NSWindow), ("overlay", overlay)] {
            let match = listed.first { $0.windowID == CGWindowID(window.windowNumber) }
            info("\(name) window", "number \(window.windowNumber) visible \(window.isVisible) level \(window.level.rawValue) alpha \(window.alphaValue) listed \(match != nil) on screen \(match?.isOnScreen ?? false) layer \(match?.windowLayer ?? -1)")
        }
        await pause(1.0)
        let shortcut = Keystroke(keyCode: 21, base: "4", typed: "$", modifiers: [.command, .shift])
        controller.debugKeystroke(shortcut)
        await pause(0.3)
        controller.debugKeystroke(shortcut)
        overlay.debugHold()
        await pause(1.2)
        let bubbleFrame = bubble.frame
        let pillFrame = overlay.debugPillFrame
        let keysShownAt = 1.3
        let elapsed = Date().timeIntervalSince(started)
        controller.stop()
        guard let video = await recordedVideo(within: 30), let size = await videoSize(video) else {
            check("recording delivered", false, "no card")
            return
        }
        info("video", "\(video.lastPathComponent) \(Int(size.width))x\(Int(size.height)), recorded \(String(format: "%.1f", elapsed))s")
        check("bubble inside the area", area.contains(bubbleFrame), "bubble \(NSStringFromRect(bubbleFrame)) area \(NSStringFromRect(area))")

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        guard let before = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image,
              let after = try? await generator.image(at: CMTime(seconds: min(elapsed - 0.2, keysShownAt + 0.8), preferredTimescale: 600)).image else {
            check("frames read", false, "couldn't decode frames")
            return
        }
        if let frames {
            try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
            for (name, image) in [("before-keys", before), ("with-keys", after)] {
                let url = frames.appendingPathComponent("record-extras-\(name).png")
                if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(destination, image, nil)
                    CGImageDestinationFinalize(destination)
                    info("frame", url.path)
                }
            }
        }
        let scale = CGFloat(after.width) / area.width
        /// Screen rect in AppKit points to a pixel rect in the frame, top-left origin.
        func pixels(_ rect: NSRect) -> CGRect {
            CGRect(x: (rect.minX - area.minX) * scale, y: (area.maxY - rect.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
        }
        func isBubbleColour(_ colour: (r: Double, g: Double, b: Double)) -> Bool {
            colour.r > 170 && colour.g < 130 && colour.b < 150 && colour.r - colour.g > 90
        }
        let withKeys = Bitmap(after)
        let centre = NSRect(x: bubbleFrame.midX - 8, y: bubbleFrame.midY - 8, width: 16, height: 16)
        let bubbleColour = withKeys.average(in: pixels(centre))
        check("camera bubble in the video", isBubbleColour(bubbleColour), "centre rgb \(bubbleColour)")
        let elsewhere = withKeys.average(in: pixels(NSRect(x: area.minX + 20, y: area.maxY - 36, width: 16, height: 16)))
        check("control: top-left of the area isn't the bubble", !isBubbleColour(elsewhere), "rgb \(elsewhere)")

        let pill = pixels(pillFrame.insetBy(dx: 6, dy: 6))
        let shownKeys = withKeys.keycapScore(in: pill)
        let beforeKeys = Bitmap(before).keycapScore(in: pill)
        check("keycaps in the video", shownKeys.dark && shownKeys.text > 0.02 && shownKeys.text < 0.4,
              "pill \(NSStringFromRect(pillFrame)) mean \(Int(shownKeys.mean)) text share \(String(format: "%.3f", shownKeys.text))")
        check("control: no keycaps before the first press", !(beforeKeys.dark && beforeKeys.text > 0.02 && beforeKeys.text < 0.4),
              "before mean \(Int(beforeKeys.mean)) text share \(String(format: "%.3f", beforeKeys.text))")
        await overlaysKeptApart(video, area: area, bubbleFrame: bubbleFrame, pill: pill, afterTime: min(elapsed - 0.2, keysShownAt + 0.8), recorded: elapsed)
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
        check("bubble and overlay closed", controller.debugBubble == nil && controller.debugKeystrokeOverlay == nil, "")
    }

    /// A flickering grey window over the area that recordings keep. The bubble and keycaps stay out of the stream, so
    /// in quiet mode, which records only kept windows, this gives a recording a picture of its own. Returns its remover.
    static func recordingBackdrop(_ area: NSRect) -> () -> Void {
        let backdrop = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 2)
        backdrop.isReleasedWhenClosed = false
        backdrop.backgroundColor = NSColor(white: 0.5, alpha: 1)
        backdrop.orderFrontRegardless()
        var flicker = false
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { _ in
            MainActor.assumeIsolated {
                flicker.toggle()
                backdrop.backgroundColor = NSColor(white: flicker ? 0.5 : 0.52, alpha: 1)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RecordingController.shared.debugKeptWindows = [CGWindowID(backdrop.windowNumber)]
        return {
            timer.invalidate()
            backdrop.orderOut(nil)
            RecordingController.shared.debugKeptWindows = []
        }
    }

    /// The live recording's motion folder: the original without the bubble or keycaps, and each kept on its own.
    private static func overlaysKeptApart(_ video: URL, area: NSRect, bubbleFrame: NSRect, pill: CGRect, afterTime: Double, recorded: Double) async {
        guard let contents = MotionSidecar.load(for: video), let clean = contents.clean else {
            return check("recording keeps the keystrokes and camera apart", false, "no motion folder with an original")
        }
        let presses = contents.keystrokes?.events.filter { $0.keys != nil } ?? []
        check("keystrokes logged beside the recording", !presses.isEmpty && (0.4...2.4).contains(presses[0].time),
              "\(presses.count) presses, first at \(presses.first.map { String(format: "%.2fs", $0.time) } ?? "none"): \(presses.first?.keys ?? [])")
        guard let camera = contents.camera, let movie = contents.cameraMovie else {
            return check("camera recorded on its own", false, "camera \(contents.camera != nil) movie \(contents.cameraMovie != nil)")
        }
        let movieLength = (try? await AVURLAsset(url: movie).load(.duration).seconds) ?? 0
        check("camera recorded on its own", movieLength > recorded - 1.2 && abs(camera.start) < 1.5,
              String(format: "%.2fs movie for %.2fs recorded, starting at %.2fs", movieLength, recorded, camera.start))
        let expected = CGRect(
            x: (bubbleFrame.minX - area.minX) / area.width, y: (area.maxY - bubbleFrame.maxY) / area.height,
            width: bubbleFrame.width / area.width, height: bubbleFrame.height / area.height
        )
        let placed = camera.placement(at: afterTime)?.frame ?? .null
        let off = placed.isNull ? 1 : max(abs(placed.minX - expected.minX), abs(placed.minY - expected.minY), abs(placed.width - expected.width))
        check("bubble's spot logged", off < 0.02, "logged \(placed), on screen \(expected)")

        func isBubbleColour(_ colour: (r: Double, g: Double, b: Double)) -> Bool {
            colour.r > 170 && colour.g < 130 && colour.b < 150 && colour.r - colour.g > 90
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        if let picture = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image {
            let colour = Bitmap(picture).average(in: CGRect(x: picture.width / 2 - 8, y: picture.height / 2 + 10, width: 16, height: 16))
            check("camera movie holds the camera", isBubbleColour(colour), "rgb \(colour)")
        } else {
            check("camera movie holds the camera", false, "unreadable")
        }
        let originals = AVAssetImageGenerator(asset: AVURLAsset(url: clean))
        originals.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        originals.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        guard let original = try? await originals.image(at: CMTime(seconds: afterTime, preferredTimescale: 600)).image else {
            return check("original frame read", false, "")
        }
        let scale = CGFloat(original.width) / area.width
        let centre = CGRect(x: (bubbleFrame.midX - 8 - area.minX) * scale, y: (area.maxY - bubbleFrame.midY - 8) * scale, width: 16 * scale, height: 16 * scale)
        let bitmap = Bitmap(original)
        let colour = bitmap.average(in: centre)
        check("original has no bubble in its picture", !isBubbleColour(colour), "centre rgb \(colour)")
        let keys = bitmap.keycapScore(in: pill)
        check("original has no keycaps in its picture", !(keys.dark && keys.text > 0.02 && keys.text < 0.4),
              "mean \(Int(keys.mean)) text share \(String(format: "%.3f", keys.text))")
    }

    /// Records 1.5 s, pauses 2.5 s, records 1.5 s more: the file must hold about 3 s, with no sample
    /// stamped past the active time.
    private static func recordPause(systemAudio: Bool) async {
        let controller = RecordingController.shared
        SettingsStore.shared.recordingSystemAudio = systemAudio
        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return
        }
        await pause(1.5)
        controller.pause()
        check("paused", controller.state == .paused, "\(controller.state)")
        await pause(0.4)
        let frozen = controller.elapsedSeconds
        await pause(2.1)
        check("timer holds while paused", controller.elapsedSeconds == frozen, "\(frozen) then \(controller.elapsedSeconds)")
        let recorder = controller.debugRecorder
        let writtenBeforeResume = recorder?.debugWrittenFrames ?? 0
        controller.resume()
        check("resumed", controller.state == .recording, "\(controller.state)")
        await pause(1.5)
        info("frames", "written before resume \(writtenBeforeResume), after \(recorder?.debugWrittenFrames ?? 0), stamped in the pause and dropped \(recorder?.debugDroppedInPause ?? 0)")
        controller.stop()
        guard let video = await recordedVideo(within: 30) else {
            check("recording delivered", false, "no card")
            return
        }
        let duration = (try? await AVURLAsset(url: video).load(.duration).seconds) ?? 0
        info("video", video.path)
        check("length leaves out the pause", duration > 2.5 && duration < 3.6, String(format: "%.2fs (5.5s if the pause were kept)", duration))
        if systemAudio {
            let tracks = (try? await AVURLAsset(url: video).loadTracks(withMediaType: .audio)) ?? []
            let range = try? await tracks.first?.load(.timeRange)
            check("system audio track", tracks.count == 1, String(format: "%d tracks, %.2fs", tracks.count, range?.duration.seconds ?? 0))
        }
        // The stamps under test are the recorder's own, so read its file: with the cursor drawn in, that's the original beside it.
        let times = await sampleTimes(MotionSidecar.load(for: video)?.clean ?? video)
        let steps = zip(times.dropFirst(), times).map { $0 - $1 }
        check("samples in order, none past the active time", !times.isEmpty && steps.allSatisfy { $0 > 0 } && (times.last ?? 99) < 3.6,
              String(format: "%d samples, first %.3f last %.3f, largest step %.3f", times.count, times.first ?? -1, times.last ?? -1, steps.max() ?? 0))
        let folder = RecordingController.recordingsDirectory.path
        func listing() -> String {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { name in
                let size = (try? FileManager.default.attributesOfItem(atPath: folder + "/" + name)[.size] as? Int) ?? -1
                return "\(name) \(size)"
            }.joined(separator: ", ")
        }
        await pause(0.3)
        info("files", listing())
        // The cursor track's folder sits beside the recording by design; anything else is a stray.
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0 != MotionSidecar.folder(for: video).lastPathComponent }
        check("one file written", files == [video.lastPathComponent], "\(files)")
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    /// Records 2 s, restarts, records 1.5 s: only the part after the restart is kept.
    private static func recordRestart() async {
        let controller = RecordingController.shared
        SettingsStore.shared.recordingCountdown = 0
        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return
        }
        await pause(2)
        controller.restart()
        let restarted = await waitFor(5) { controller.state == .recording && controller.elapsedSeconds == 0 ? true : nil } ?? false
        check("restarted at zero", restarted, "state \(controller.state) elapsed \(controller.elapsedSeconds)")
        await pause(1.5)
        controller.stop()
        guard let video = await recordedVideo(within: 30) else {
            check("recording delivered", false, "no card")
            return
        }
        let duration = (try? await AVURLAsset(url: video).load(.duration).seconds) ?? 0
        check("only the take after the restart", duration > 1.0 && duration < 2.1, String(format: "%.2fs (3.5s if the first take were kept)", duration))
        await pause(0.5)
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    /// Discarding delivers nothing and leaves no files behind.
    private static func recordDiscard() async {
        let controller = RecordingController.shared
        let started = Date()
        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return
        }
        await pause(1.5)
        controller.discard()
        let idle = await waitFor(10) { controller.state == .idle ? true : nil } ?? false
        check("back to idle", idle, "\(controller.state)")
        await pause(1)
        check("no card", quickAccessPanels.isEmpty, "cards \(quickAccessPanels.count)")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: RecordingController.recordingsDirectory.path)) ?? []
        check("no files left", files.isEmpty && recordings(since: started).isEmpty, "\(files)")
        check("said so", HUD.debugMessages.contains("Recording discarded"), "\(HUD.debugMessages)")
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    /// C2: cancel a countdown, start another straight away; only the second may record.
    private static func recordRace(cancelAfter: Double) async {
        let first = cornerRect(width: 200, height: 150)
        let second = cornerRect(width: 160, height: 120, inset: 40)
        let started = Date()
        let controller = RecordingController.shared
        controller.debugRecord(rect: first, seconds: 2, gif: false, out: nil, countdown: true)
        await pause(cancelAfter)
        info("state at cancel", "\(controller.state)")
        controller.stop()
        let messages = HUD.debugMessages.count
        controller.debugRecord(rect: second, seconds: 2, gif: false, out: nil, countdown: true)
        var timeline: [String] = []
        let panel = await waitFor(30) { () -> QuickAccessPanel? in
            let entry = "\(controller.state)"
            if timeline.last != entry { timeline.append(entry) }
            return quickAccessPanels.first { $0.capture.isVideo }
        }
        info("states after second start", timeline.joined(separator: " → "))
        info("HUD", HUD.debugMessages.dropFirst(messages).joined(separator: " | "))
        info("start error", controller.debugLastStartError ?? "none")
        await pause(5)
        let files = recordings(since: started)
        let cards = quickAccessPanels.filter { $0.capture.isVideo }
        info("recordings", files.map(\.path).joined(separator: "\n"))
        check("exactly one recording", files.count == 1 && cards.count == 1, "files \(files.count) cards \(cards.count)")
        if let panel, case .video(let video, _) = panel.capture.kind {
            let size = await videoSize(video)
            let scale = NSScreen.screens[0].backingScaleFactor
            let expected = CGSize(width: second.width * scale, height: second.height * scale)
            check("recorded the second area", size == expected, "size \(String(describing: size)) expected \(expected)")
        } else {
            check("recorded the second area", false, "no card")
        }
        check("no stray countdown or border windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows()) on screen \(onScreenWindows())")
        check("controller idle", controller.state == .idle, "\(controller.state)")
        cards.forEach { $0.dismiss(animated: false) }
    }

    // MARK: Quick Access

    /// C3: Save on a recording card copies the file and remembers where it went.
    private static func quickAccessSave() async {
        let source = RecordingController.recordingsDirectory.appendingPathComponent("QA Synthetic \(Int(Date().timeIntervalSince1970)).mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 1, to: source)
        } catch {
            check("synthetic video", false, error.localizedDescription)
            return
        }
        let folder = SettingsStore.shared.saveFolder
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        QuickAccessController.shared.show(Capture(kind: .video(source, gifURL: nil)))
        guard let panel = await waitFor(5, { quickAccessPanels.first }),
              let save = buttons(in: panel.contentView).first(where: { $0.toolTip == "Save to Folder" }) else {
            check("save button", false, "no card or Save button")
            return
        }
        save.performClick(nil)
        let firstURL = panel.capture.fileURL
        save.performClick(nil)
        await pause(0.6)
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let added = after.subtracting(before).sorted()
        info("save folder", folder.path)
        check("one file saved for two clicks", added.count == 1, "added \(added)")
        check("saved file remembered", firstURL != nil && panel.capture.fileURL == firstURL, "\(firstURL?.lastPathComponent ?? "nil")")
        check("recording kept in the cache", FileManager.default.fileExists(atPath: source.path), source.lastPathComponent)
        let copied = panel.capture.fileURL ?? panel.capture.mediaURL
        check("file a copy would hand over exists", copied.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, copied?.lastPathComponent ?? "nil")
        info("cleanup", ([source.path] + added.map { folder.appendingPathComponent($0).path }).joined(separator: "\n"))
        panel.dismiss(animated: false)
    }

    /// C4: sizing, stacking, the context menu, swipe outcomes, Close All, restore and Option to keep a card open.
    private static func quickAccessCancelGIF() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Cancel test \(Int(Date().timeIntervalSince1970)).mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 8, to: video)
        } catch {
            check("synthetic video", false, error.localizedDescription)
            return
        }
        let controller = QuickAccessController.shared
        controller.show(Capture(kind: .video(video, gifURL: nil)))
        guard let panel = await waitFor(5, { controller.debugPanels.first { $0.capture.mediaURL == video } }) else {
            check("card shown", false, "")
            return
        }
        panel.onConvertToGIF?()
        let started = await waitFor(3) { panel.isConverting ? true : nil } ?? false
        check("conversion starts", started, "")
        panel.onCancelConversion?()
        let stopped = await waitFor(5) { panel.isConverting ? nil : true } ?? false
        check("cancel ends the conversion", stopped, "")
        let gif = video.deletingPathExtension().appendingPathExtension("gif")
        check("partial GIF removed", !FileManager.default.fileExists(atPath: gif.path), gif.lastPathComponent)
        check("card keeps the recording", !panel.capture.isGIF && panel.capture.mediaURL == video, "")
        panel.dismiss(animated: false)
        try? FileManager.default.removeItem(at: video)
    }

    private static func quickAccessStack() async {
        let settings = SettingsStore.shared
        let saves = QuietMode.directory("Saves") ?? FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-qao-saves")
        try? FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        settings.saveFolder = saves
        settings.quickAccessSize = .medium
        let controller = QuickAccessController.shared
        func image(_ width: Int, _ height: Int) -> CGImage {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(red: 0.3, green: 0.5, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()!
        }
        let shapes: [(Int, Int, CGFloat)] = [(2880, 1800, 2), (1600, 12_000, 2), (60, 40, 1)]
        for (width, height, scale) in shapes {
            controller.show(Capture(kind: .image(image(width, height), scale: scale)))
        }
        await pause(0.8)
        check("three cards", quickAccessPanels.count == 3, "\(quickAccessPanels.count)")
        let panels = controller.debugPanels
        for (panel, shape) in zip(panels, shapes) {
            let content = CGSize(width: CGFloat(shape.0) / shape.2, height: CGFloat(shape.1) / shape.2)
            let expected = QuickAccessLayout.cardSize(for: content, size: .medium)
            check("card size \(shape.0)x\(shape.1)", panel.cardSize == expected, "\(panel.cardSize) expected \(expected)")
        }
        let padding = QuickAccessPanel.shadowPadding
        let cards: [NSRect] = panels.map { $0.frame.insetBy(dx: padding, dy: padding) }
        var ordered = cards.count == 3
        for index in cards.indices.dropFirst() where cards[index].minY <= cards[index - 1].maxY {
            ordered = false
        }
        let visibleFrame: NSRect = NSScreen.screens.first { $0.frame.intersects(cards.first ?? .zero) }?.visibleFrame ?? .zero
        check("stacked bottom up without overlap", ordered, cards.map { NSStringFromRect($0) }.joined(separator: " "))
        check("cards inside the visible frame", cards.allSatisfy { visibleFrame.contains($0) }, NSStringFromRect(visibleFrame))

        guard let first = panels.first else { return }
        let titles = first.debugMenuTitles
        info("image menu", titles.joined(separator: " | "))
        let expectedTitles = ["Copy", "Copy and Keep Open", "Save", "Save As…", "Annotate", "Pin to Screen", "Quick Look", "Show in Finder", "Move to Trash", "Close", "Close All"]
        check("image menu items", expectedTitles.allSatisfy { title in titles.contains { $0.hasPrefix(title) } }, "")
        check("trash disabled before saving", titles.contains("Move to Trash (disabled)"), "")

        first.debugPerform(.save, keepOpen: true)
        await pause(0.4)
        let savedURL = first.capture.fileURL
        check("option-save keeps the card", first.isVisible && quickAccessPanels.count == 3, "visible \(quickAccessPanels.count)")
        check("saved file exists", savedURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, savedURL?.lastPathComponent ?? "nil")
        check("trash enabled once saved", first.debugMenuTitles.contains("Move to Trash"), "")

        let edge: CGFloat = settings.quickAccessCorner == .bottomLeft ? -1 : 1
        let swiped = panels[1]
        let swipedID = swiped.capture.id
        swiped.applySwipe(offset: 60 * edge)
        swiped.finishSwipe(offset: 60 * edge, velocity: 0)
        await pause(0.6)
        check("short swipe settles back", swiped.isVisible && swiped.frame == swiped.restingFrame, NSStringFromRect(swiped.frame))
        swiped.applySwipe(offset: 160 * edge)
        swiped.finishSwipe(offset: 160 * edge, velocity: 0)
        await pause(0.6)
        check("swipe to the edge closes", !swiped.isVisible && quickAccessPanels.count == 2, "visible \(quickAccessPanels.count)")
        check("closed card can be restored", controller.recentlyClosed.last?.id == swipedID, "")

        let saveSwiped = panels[2]
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? [])
        saveSwiped.finishSwipe(offset: -160 * edge, velocity: 0)
        await pause(0.6)
        let added = Set((try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []).subtracting(before)
        check("swipe away from the edge saves and closes", added.count == 1 && !saveSwiped.isVisible, "added \(added.sorted())")

        controller.closeAll()
        await pause(0.6)
        check("close all", quickAccessPanels.isEmpty, "visible \(quickAccessPanels.count)")
        let lastClosed = controller.recentlyClosed.last?.id
        controller.restoreLast()
        await pause(0.8)
        check("restore brings back the last card", quickAccessPanels.count == 1 && quickAccessPanels.first?.capture.id == lastClosed, "visible \(quickAccessPanels.count)")
        quickAccessPanels.forEach { $0.dismiss(animated: false) }
        info("cleanup", saves.path)
    }

    static func buttons(in view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    // MARK: Editor helpers

    static func pattern(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let light = (x / 4 + y / 4) % 2 == 0
                context.setFillColor(gray: light ? 0.62 : 0.38, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        return context.makeImage()!
    }

    struct Bitmap {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(
                data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.bytes = bytes
        }

        /// Share of pixels in a pixel rect (top-left origin) that differ from other by more than a small tolerance.
        func changed(from other: Bitmap, in rect: CGRect) -> Double {
            let area = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
            guard area.width > 0, area.height > 0 else { return 0 }
            var count = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    let i = (y * width + x) * 4
                    if (0..<3).contains(where: { abs(Int(bytes[i + $0]) - Int(other.bytes[i + $0])) > 6 }) { count += 1 }
                }
            }
            return Double(count) / Double(area.width * area.height)
        }

        func average(in rect: CGRect) -> (r: Double, g: Double, b: Double) {
            let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard area.width > 0, area.height > 0 else { return (0, 0, 0) }
            var totals = [0, 0, 0]
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    for channel in 0..<3 { totals[channel] += Int(bytes[(y * width + x) * 4 + channel]) }
                }
            }
            let count = Double(area.width * area.height)
            return (Double(totals[0]) / count, Double(totals[1]) / count, Double(totals[2]) / count)
        }

        /// How a keystroke pill reads: a dark background with a small share of near-white glyph pixels.
        func keycapScore(in rect: CGRect) -> (mean: Double, dark: Bool, text: Double) {
            let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard area.width > 0, area.height > 0 else { return (0, false, 0) }
            var total = 0
            var bright = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    let i = (y * width + x) * 4
                    let luma = (Int(bytes[i]) * 3 + Int(bytes[i + 1]) * 6 + Int(bytes[i + 2])) / 10
                    total += luma
                    if luma > 200 { bright += 1 }
                }
            }
            let count = Double(area.width * area.height)
            let mean = Double(total) / count
            return (mean, mean < 120, Double(bright) / count)
        }

        func mean(in rect: CGRect) -> Double {
            let area = rect.integral
            var total = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) { total += Int(bytes[(y * width + x) * 4]) }
            }
            return Double(total) / Double(area.width * area.height)
        }
    }

    /// An editor on a 400x300 pt, 2x checkerboard, tucked into the bottom-right corner behind other windows.
    private static func openEditor() async -> EditorWindowController? {
        let capture = Capture(kind: .image(pattern(width: 800, height: 600), scale: 2))
        guard let editor = EditorWindowController.open(capture: capture, focus: false), let window = editor.window else { return nil }
        let visible = NSScreen.screens[0].visibleFrame
        window.setFrame(NSRect(x: visible.maxX - 300, y: visible.minY + 300 - window.frame.height, width: window.frame.width, height: window.frame.height), display: true)
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        await pause(0.4)
        return editor
    }

    private static func mouse(_ type: NSEvent.EventType, _ editor: EditorWindowController, _ point: CGPoint, shift: Bool = false) -> NSEvent {
        let location = editor.canvas.debugWindowPoint(forDocument: point)
        return NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editor.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    private static func drag(_ editor: EditorWindowController, from start: CGPoint, to end: CGPoint, shift: Bool = false) {
        let canvas = editor.canvas
        canvas.mouseDown(with: mouse(.leftMouseDown, editor, start, shift: shift))
        for step in 1...8 {
            let t = CGFloat(step) / 8
            let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t + (step % 2 == 0 ? 0 : 3))
            canvas.mouseDragged(with: mouse(.leftMouseDragged, editor, step == 8 ? end : point, shift: shift))
        }
        canvas.mouseUp(with: mouse(.leftMouseUp, editor, end, shift: shift))
    }

    private static func click(_ editor: EditorWindowController, at point: CGPoint) {
        editor.canvas.mouseDown(with: mouse(.leftMouseDown, editor, point))
        editor.canvas.mouseUp(with: mouse(.leftMouseUp, editor, point))
    }

    private static func key(_ editor: EditorWindowController, code: UInt16, characters: String) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editor.window?.windowNumber ?? 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )!
        editor.canvas.keyDown(with: event)
    }

    private static func reset(_ editor: EditorWindowController) {
        let model = editor.model
        model.tool = .select
        model.document = AnnotationDocument(image: model.baseImage, scale: model.capture.scale)
        model.selectedID = nil
    }

    // MARK: Canvas: image layers, turning, expanding, saved colours

    private static func solidImage(_ color: CGColor, width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private static func canvas() async {
        guard let editor = await openEditor() else {
            check("open editor", false, "")
            return
        }
        let model = editor.model
        let base = Bitmap(model.baseImage)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-canvas-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        func rgba(_ bitmap: Bitmap, _ x: Int, _ y: Int) -> [UInt8] {
            let start = (y * bitmap.width + x) * 4
            return Array(bitmap.bytes[start..<start + 4])
        }
        func exported() -> Bitmap? { model.exportImage().map(Bitmap.init) }
        func pasteboard(_ objects: [NSPasteboardWriting]) -> NSPasteboard {
            let board = NSPasteboard(name: NSPasteboard.Name("Pellicle-selftest-\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects(objects)
            return board
        }
        let green: [UInt8] = [0, 255, 0, 255]
        let red: [UInt8] = [255, 0, 0, 255]

        // A picture file dropped on the canvas lands as a layer at its own size, centred where it was dropped.
        let file = scratch.appendingPathComponent("green.png")
        try? ImageEncoder.encode(solidImage(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 120, height: 80), as: .png, scale: 2).write(to: file)
        let fileBoard = pasteboard([file as NSURL])
        let accepted = editor.canvas.insertImages(from: fileBoard, atWindowPoint: editor.canvas.debugWindowPoint(forDocument: CGPoint(x: 200, y: 150)))
        let layer = await waitFor(2) { model.document.items.first { $0.kind == .image } }
        check("drop a picture file", accepted && layer?.rect == CGRect(x: 170, y: 130, width: 60, height: 40)
              && layer.flatMap(\.imageURL).map { BeautifyBackdrop.isPicture($0, inside: LayerPictures.directory) } == true
              && model.selectedIDs == Set(layer.map { [$0.id] } ?? []) && model.tool == .select,
              "rect \(layer.map { NSStringFromRect($0.rect) } ?? "none") selected \(model.selectedIDs.count)")
        if let after = exported() {
            check("layer drawn", rgba(after, 400, 300) == green && rgba(after, 100, 100) == rgba(base, 100, 100), "centre \(rgba(after, 400, 300))")
        }

        // Image data with no file, as browsers and other apps drag it, lands the same way.
        let redImage = NSImage(cgImage: solidImage(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 40, height: 40), size: NSSize(width: 20, height: 20))
        editor.canvas.insertImages(from: pasteboard([redImage]), atWindowPoint: editor.canvas.debugWindowPoint(forDocument: CGPoint(x: 60, y: 60)))
        let second = await waitFor(2) { model.document.items.count == 2 ? model.document.items.last : nil }
        check("drop image data", second?.kind == .image && second?.rect == CGRect(x: 50, y: 50, width: 20, height: 20), second.map { NSStringFromRect($0.rect) } ?? "none")
        let empty = pasteboard([NSString(string: "not a picture")])
        check("text is not a picture", !LayerPictures.canRead(empty) && !editor.canvas.insertImages(from: empty, atWindowPoint: .zero), "")

        // A corner keeps the picture's shape, Shift stretches it, an edge stretches one way.
        if let layer {
            model.selectedID = layer.id
            drag(editor, from: CGPoint(x: 230, y: 170), to: CGPoint(x: 290, y: 175))
            let kept = model.document.items.first { $0.id == layer.id }?.rect ?? .zero
            check("corner keeps the shape", kept.origin == layer.rect.origin && abs(kept.width / kept.height - 1.5) < 0.01 && kept.width > 100,
                  NSStringFromRect(kept))
            model.undo()
            drag(editor, from: CGPoint(x: 230, y: 170), to: CGPoint(x: 290, y: 175), shift: true)
            let free = model.document.items.first { $0.id == layer.id }?.rect ?? .zero
            check("shift stretches", abs(free.width - 120) < 0.5 && abs(free.height - 45) < 0.5, NSStringFromRect(free))
            model.undo()
        }

        // Undo takes both drops back off in turn.
        model.undo()
        let afterOneUndo = model.document.items.count
        model.undo()
        check("undo removes dropped layers", afterOneUndo == 1 && model.document.items.isEmpty, "after one \(afterOneUndo)")
        model.redo()
        model.redo()
        check("redo brings them back", model.document.items.map(\.kind) == [.image, .image], "")

        // Expanding the canvas adds filled room; transparent leaves it clear.
        model.setCanvasPadding(CanvasPadding(all: 40))
        model.setCanvasFill(RGBAColor(hex: 0xF2464B))
        if let after = exported() {
            check("expand canvas", after.width == 960 && after.height == 760 && rgba(after, 2, 2) == [0xF2, 0x46, 0x4B, 255]
                  && rgba(after, 480, 380) == green && rgba(after, 80 + 20, 80 + 20) == rgba(base, 20, 20),
                  "\(after.width)x\(after.height) corner \(rgba(after, 2, 2))")
        }
        model.setCanvasFill(nil)
        if let after = exported() { check("transparent canvas", rgba(after, 2, 2)[3] == 0, "corner \(rgba(after, 2, 2))") }
        model.setCanvasPadding(CanvasPadding(top: 10, left: 0, bottom: 0, right: 30), live: true)
        model.setCanvasPadding(CanvasPadding(top: 20, left: 0, bottom: 0, right: 30), live: true)
        model.endLiveChange()
        model.undo()
        check("live padding is one undo step", model.document.canvasPadding == CanvasPadding(all: 40), "\(model.document.canvasPadding)")

        // Turning moves everything with the image and undoes back to the same pixels.
        let beforeTurn = exported()
        editor.canvas.turn(.rotateRight)
        if let after = exported() {
            // The red layer's centre at (60, 60) turns to (240, 60), then the 40 pt of room on each side.
            check("rotate right", after.width == 760 && after.height == 960 && rgba(after, 560, 200) == red && rgba(after, 380, 480) == green,
                  "\(after.width)x\(after.height) \(rgba(after, 560, 200))")
        }
        editor.canvas.turn(.flipHorizontal)
        if let after = exported() {
            check("flip horizontal", after.width == 760 && rgba(after, 200, 200) == red && rgba(after, 560, 200) != red, "\(rgba(after, 200, 200))")
        }
        editor.canvas.turn(.rotateLeft)
        editor.canvas.turn(.flipVertical)
        if let after = exported(), let beforeTurn {
            // Right, mirror, left and a vertical mirror come back to where they started.
            check("turns compose back to the start", after.bytes == beforeTurn.bytes && model.document.orientation == .up, "")
        }
        for _ in 0..<4 { model.undo() }
        check("turns undo", exported()?.bytes == beforeTurn?.bytes && model.document.orientation == .up, "")
        let turnedOnce = model.document.turned(.rotateLeft)

        // A .pellicle package carries the layers, the turn and the canvas, and opens the same.
        var saved = turnedOnce
        saved.canvasFill = RGBAColor(hex: 0x22A6E8)
        let package = scratch.appendingPathComponent("canvas.pellicle")
        do {
            try EditableDocuments.shared.writePackage(saved, baseImage: model.baseImage, to: package)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: package.path)) ?? []
            let layerFiles = names.filter { PellicleDocumentPackage.isLayerName($0) }
            switch EditableDocuments.shared.readPackage(at: package) {
            case .success(let restoration):
                var expected = saved
                expected.baseImageURL = nil
                let same = restoration.document == expected
                let rendered = AnnotationRenderer.render(restoration.document, baseImage: restoration.baseImage).map(Bitmap.init)
                let original = AnnotationRenderer.render(expected, baseImage: model.baseImage).map(Bitmap.init)
                check("package round trip", layerFiles.count == 2 && same && rendered != nil && rendered?.bytes == original?.bytes,
                      "layer files \(layerFiles.count) same \(same)")
            case .failure(let error):
                check("package round trip", false, "\(error)")
            }
        } catch {
            check("package round trip", false, error.localizedDescription)
        }

        // A package written by a version 1 build still opens, with its annotations.
        var plain = AnnotationDocument(image: model.baseImage, scale: 2)
        plain.items = [AnnotationItem(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 90, y: 60))]
        let oldPackage = scratch.appendingPathComponent("old.pellicle")
        if var object = (try? JSONSerialization.jsonObject(with: EditableDocument.encode(plain))) as? [String: Any],
           var body = object["document"] as? [String: Any] {
            for key in ["orientation", "canvasPadding", "canvasFill"] { body[key] = nil }
            object["document"] = body
            object["version"] = 1
            try? FileManager.default.createDirectory(at: oldPackage, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: object).write(to: oldPackage.appendingPathComponent("document.json"))
            try? ImageEncoder.encode(model.baseImage, as: .png, scale: 2).write(to: oldPackage.appendingPathComponent("image.png"))
        }
        if case .success(let restoration) = EditableDocuments.shared.readPackage(at: oldPackage) {
            check("version 1 package opens", restoration.document.items.map(\.kind) == [.rectangle] && restoration.document.orientation == .up, "")
        } else {
            check("version 1 package opens", false, "")
        }

        // Saved colours persist and come off again.
        let teal = RGBAColor(hex: 0x1A7F86)
        let before = SettingsStore.shared.savedAnnotationColors
        model.saveColor(teal.withAlpha(0.5))
        model.saveColor(teal)
        let stored = SettingsStore.shared.savedAnnotationColors
        model.removeSavedColor(teal)
        check("saved colours", stored == before + [teal] && SettingsStore.shared.savedAnnotationColors == before, "stored \(stored.count)")

        // A crafted pasteboard can't point a layer at a file outside Pellicle's layer folder.
        let crafted = [
            AnnotationItem(kind: .image, end: CGPoint(x: 40, y: 40), imageURL: URL(fileURLWithPath: "/etc/hosts")),
            AnnotationItem(kind: .image, end: CGPoint(x: 40, y: 40), imageURL: LayerPictures.directory.appendingPathComponent("../../x.png")),
            AnnotationItem(kind: .rectangle, end: CGPoint(x: 40, y: 40)),
        ]
        let craftedBoard = NSPasteboard(name: NSPasteboard.Name("Pellicle-selftest-\(UUID().uuidString)"))
        craftedBoard.clearContents()
        if let data = try? JSONEncoder().encode(crafted) { craftedBoard.setData(data, forType: EditorModel.pasteboardType) }
        let ownBoard = model.pasteboard
        model.pasteboard = craftedBoard
        let countBefore = model.document.items.count
        let pasted = model.paste()
        let added = model.document.items.suffix(model.document.items.count - countBefore)
        check("crafted paste drops outside layers", pasted && added.map(\.kind) == [.rectangle], "added \(added.map(\.kind))")
        model.pasteboard = ownBoard
        craftedBoard.releaseGlobally()

        editor.window?.close()
    }

    // MARK: Editor tools

    private static func editorTools() async {
        guard let editor = await openEditor() else {
            check("open editor", false, "")
            return
        }
        let model = editor.model
        let base = Bitmap(model.baseImage)
        info("canvas", NSStringFromRect(editor.canvas.bounds))
        let box = CGRect(x: 60, y: 60, width: 100, height: 80)
        let far = CGRect(x: 600, y: 440, width: 160, height: 120)
        let boxPixels = CGRect(x: box.minX * 2, y: box.minY * 2, width: box.width * 2, height: box.height * 2)

        let dragTools: [EditorTool] = [.arrow, .line, .rectangle, .ellipse, .highlighter, .pen, .pixelate, .blur]
        for tool in dragTools {
            reset(editor)
            model.tool = tool
            drag(editor, from: CGPoint(x: box.minX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY))
            guard let image = model.exportImage() else {
                check(tool.rawValue, false, "export failed")
                continue
            }
            let after = Bitmap(image)
            let inside = after.changed(from: base, in: boxPixels.insetBy(dx: -8, dy: -8))
            let outside = after.changed(from: base, in: far)
            let kinds = model.document.items.map(\.kind.rawValue)
            check(tool.rawValue, kinds == [tool.kind!.rawValue] && inside > 0.02 && outside == 0,
                  "items \(kinds) changed inside \(String(format: "%.3f", inside)) far \(String(format: "%.3f", outside))")
        }

        reset(editor)
        model.tool = .spotlight
        drag(editor, from: CGPoint(x: box.minX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY))
        if let image = model.exportImage() {
            let after = Bitmap(image)
            let inside = after.changed(from: base, in: boxPixels.insetBy(dx: 12, dy: 12))
            let outside = after.changed(from: base, in: far)
            check("spotlight", inside == 0 && outside > 0.9 && after.mean(in: far) < base.mean(in: far),
                  "inside \(String(format: "%.3f", inside)) outside \(String(format: "%.3f", outside)) far mean \(Int(base.mean(in: far)))→\(Int(after.mean(in: far)))")
        }

        reset(editor)
        model.tool = .counter
        click(editor, at: CGPoint(x: 100, y: 100))
        if let image = model.exportImage() {
            let changed = Bitmap(image).changed(from: base, in: CGRect(x: 160, y: 160, width: 80, height: 80))
            check("counter", model.document.items.map(\.kind) == [.counter] && changed > 0.2, "changed \(String(format: "%.3f", changed))")
        }

        reset(editor)
        model.tool = .text
        click(editor, at: CGPoint(x: 80, y: 100))
        let textView = editor.canvas.debugTextView
        textView?.insertText("QA", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.canvas.endTextEditing()
        if let image = model.exportImage() {
            let changed = Bitmap(image).changed(from: base, in: CGRect(x: 140, y: 120, width: 200, height: 120))
            let texts = model.document.items.filter { $0.kind == .text }.map(\.text)
            check("text", textView != nil && texts == ["QA"] && changed > 0.02, "texts \(texts) changed \(String(format: "%.3f", changed))")
        }

        reset(editor)
        let steps = model.history.undoStack.count
        model.tool = .text
        click(editor, at: CGPoint(x: 80, y: 100))
        editor.canvas.endTextEditing()
        check("empty text leaves nothing", model.document.items.isEmpty && model.history.undoStack.count == steps,
              "items \(model.document.items.count) undo steps \(steps)→\(model.history.undoStack.count)")

        reset(editor)
        model.tool = .line
        drag(editor, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 112), shift: true)
        if let line = model.document.items.first {
            check("shift constrains line", abs(line.end.y - line.start.y) < 0.01 && line.end.x > 190,
                  "start \(line.start) end \(line.end)")
        } else {
            check("shift constrains line", false, "no line")
        }

        reset(editor)
        model.tool = .rectangle
        drag(editor, from: CGPoint(x: 60, y: 60), to: CGPoint(x: 160, y: 140))
        let selected = model.selectedID != nil
        key(editor, code: 51, characters: "\u{7F}")
        check("delete removes selection", selected && model.document.items.isEmpty && model.canUndo, "selected before \(selected) items \(model.document.items.count)")

        reset(editor)
        model.tool = .crop
        drag(editor, from: CGPoint(x: 400, y: 300), to: CGPoint(x: 200, y: 150))
        key(editor, code: 36, characters: "\r")
        if let image = model.exportImage() {
            check("crop", model.document.crop == CGRect(x: 0, y: 0, width: 200, height: 150) && image.width == 400 && image.height == 300 && model.tool == .select,
                  "crop \(String(describing: model.document.crop)) export \(image.width)x\(image.height)")
        }

        reset(editor)
        model.tool = .arrow
        drag(editor, from: CGPoint(x: 60, y: 60), to: CGPoint(x: 160, y: 140))
        let folder = SettingsStore.shared.saveFolder
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        editor.save()
        let added = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).subtracting(before).sorted()
        if added.count == 1, let saved = Capture(contentsOf: folder.appendingPathComponent(added[0])), let image = saved.image {
            let changed = Bitmap(image).changed(from: base, in: boxPixels)
            check("save writes the annotated image", image.width == 800 && image.height == 600 && changed > 0.02,
                  "\(added[0]) \(image.width)x\(image.height) changed \(String(format: "%.3f", changed))")
            info("cleanup", folder.appendingPathComponent(added[0]).path)
        } else {
            check("save writes the annotated image", false, "added \(added)")
        }
        editor.window?.close()
    }

    // MARK: Editing

    private static func event(_ type: NSEvent.EventType, _ editor: EditorWindowController, _ point: CGPoint, flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: editor.canvas.debugWindowPoint(forDocument: point), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.window?.windowNumber ?? 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    private static func drag(_ editor: EditorWindowController, from start: CGPoint, to end: CGPoint, flags: NSEvent.ModifierFlags) {
        editor.canvas.mouseDown(with: event(.leftMouseDown, editor, start, flags: flags))
        for step in 1...6 {
            let t = CGFloat(step) / 6
            editor.canvas.mouseDragged(with: event(.leftMouseDragged, editor, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), flags: flags))
        }
        editor.canvas.mouseUp(with: event(.leftMouseUp, editor, end, flags: flags))
    }

    private static func keyEvent(_ editor: EditorWindowController, code: UInt16, characters: String, flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editor.window?.windowNumber ?? 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeating, keyCode: code
        )!
    }

    private static func scroll(_ editor: EditorWindowController, at point: CGPoint, dx: Int32, dy: Int32, command: Bool) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return nil }
        // A windowless event reports its screen location as its window location, so place it where the window point would read back.
        let window = editor.canvas.debugWindowPoint(forDocument: point)
        cg.location = CGPoint(x: window.x, y: (NSScreen.screens.first?.frame.height ?? 0) - window.y)
        if command { cg.flags = .maskCommand }
        return NSEvent(cgEvent: cg)
    }

    /// Clipboard, duplicate, Option-drag, nudge, marquee, arrange, inspector edits and zoom on a live editor.
    private static func editorEditing() async {
        guard let editor = await openEditor() else {
            check("open editor", false, "")
            return
        }
        let model = editor.model
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pellicle-selftest-\(UUID().uuidString)"))
        model.pasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }

        model.tool = .rectangle
        drag(editor, from: CGPoint(x: 40, y: 40), to: CGPoint(x: 120, y: 100))
        drag(editor, from: CGPoint(x: 200, y: 150), to: CGPoint(x: 300, y: 230))
        let first = model.document.items[0]
        model.tool = .select
        model.selectedID = first.id

        model.copySelection()
        model.paste()
        model.paste()
        let pasted = model.document.items.suffix(2)
        check("paste cascades copies", model.document.items.count == 4 && pasted.map(\.start) == [CGPoint(x: 52, y: 52), CGPoint(x: 64, y: 64)],
              "\(pasted.map(\.start))")
        check("pasted items are new", Set(pasted.map(\.id)).isDisjoint(with: [first.id]) && model.selectedIDs == [pasted.last!.id], "")
        model.undo()
        model.undo()
        check("each paste is one undo step", model.document.items.count == 2, "items \(model.document.items.count)")

        model.selectedID = first.id
        let handled = editor.window?.performKeyEquivalent(with: keyEvent(editor, code: 2, characters: "d", flags: .command)) ?? false
        check("⌘D duplicates the selection", handled && model.document.items.count == 3 && model.selectedItem?.start == CGPoint(x: 52, y: 52), "handled \(handled)")
        model.undo()

        model.selectedIDs = []
        let depth = model.history.undoStack.count
        drag(editor, from: CGPoint(x: 80, y: 70), to: CGPoint(x: 130, y: 90), flags: .option)
        let copy = model.document.items.last
        check("Option-drag leaves the original and moves a copy",
              model.document.items.count == 3 && model.document.items[0] == first && copy?.start == CGPoint(x: 90, y: 60) && model.history.undoStack.count == depth + 1,
              "items \(model.document.items.count) copy \(String(describing: copy?.start))")
        model.undo()
        model.selectedIDs = []
        editor.canvas.mouseDown(with: event(.leftMouseDown, editor, CGPoint(x: 80, y: 70), flags: .option))
        editor.canvas.mouseUp(with: event(.leftMouseUp, editor, CGPoint(x: 80, y: 70), flags: .option))
        check("Option-click without moving adds nothing", model.document.items.count == 2 && model.history.undoStack.count == depth && model.selectedIDs == [first.id],
              "items \(model.document.items.count) steps \(model.history.undoStack.count - depth)")

        model.selectedID = first.id
        let before = model.history.undoStack.count
        editor.canvas.keyDown(with: keyEvent(editor, code: 124, characters: "\u{F703}"))
        for _ in 0..<5 { editor.canvas.keyDown(with: keyEvent(editor, code: 124, characters: "\u{F703}", repeating: true)) }
        editor.canvas.keyDown(with: keyEvent(editor, code: 125, characters: "\u{F701}", flags: .shift))
        let moved = model.selectedItem?.start ?? .zero
        check("arrow keys nudge by 1 and Shift by 10", moved == CGPoint(x: 46, y: 50), "\(moved)")
        check("a held arrow key is one undo step", model.history.undoStack.count == before + 2, "steps \(model.history.undoStack.count - before)")
        model.undo()
        model.undo()
        check("undo puts nudged items back", model.document.items[0].start == first.start, "\(model.document.items[0].start)")

        model.selectedIDs = []
        drag(editor, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 350, y: 280), flags: [])
        check("marquee selects what it touches", model.selectedIDs.count == 2, "selected \(model.selectedIDs.count)")
        editor.canvas.keyDown(with: keyEvent(editor, code: 51, characters: "\u{7F}"))
        check("Delete removes the whole selection", model.document.items.isEmpty, "items \(model.document.items.count)")
        model.undo()
        click(editor, at: CGPoint(x: 80, y: 70))
        editor.canvas.mouseDown(with: event(.leftMouseDown, editor, CGPoint(x: 250, y: 190), flags: .shift))
        editor.canvas.mouseUp(with: event(.leftMouseUp, editor, CGPoint(x: 250, y: 190), flags: .shift))
        check("Shift-click adds to the selection", model.selectedIDs.count == 2, "selected \(model.selectedIDs.count)")
        editor.canvas.mouseDown(with: event(.leftMouseDown, editor, CGPoint(x: 250, y: 190), flags: .shift))
        editor.canvas.mouseUp(with: event(.leftMouseUp, editor, CGPoint(x: 250, y: 190), flags: .shift))
        check("Shift-click again removes it", model.selectedIDs == [first.id], "selected \(model.selectedIDs.count)")

        model.selectedIDs = Set(model.document.items.map(\.id))
        model.setOpacity(0.5)
        check("opacity applies to every selected item", model.document.items.allSatisfy { $0.color.alpha == 0.5 }, "")
        model.undo()
        model.selectedID = first.id
        model.setFrame(of: first.id, to: CGRect(x: 10, y: 20, width: 50, height: 40))
        check("typed position and size apply", model.selectedItem?.rect == CGRect(x: 10, y: 20, width: 50, height: 40), "\(String(describing: model.selectedItem?.rect))")
        model.undo()
        check("undo restores the frame", model.document.items[0].rect == first.rect, "")
        model.arrangeSelection(.front)
        check("bring to front restacks", model.document.items.last?.id == first.id, "")
        model.undo()

        check("edits count as unsaved", model.hasUnexportedChanges, "")
        _ = model.exportCapture()
        check("an export clears unsaved", !model.hasUnexportedChanges, "")

        let canvas = editor.canvas
        let fitZoom = model.zoom
        canvas.perform(.zoomIn)
        await pause(0.4)
        check("⌘+ zooms in a step", !model.zoomsToFit && model.zoom > fitZoom, "fit \(fitZoom) now \(model.zoom)")
        canvas.perform(.level(3))
        await pause(0.4)
        let anchor = CGPoint(x: 100, y: 80)
        let anchorBefore = canvas.debugWindowPoint(forDocument: anchor)
        if let zoomEvent = scroll(editor, at: anchor, dx: 0, dy: 40, command: true) {
            canvas.scrollWheel(with: zoomEvent)
            let anchorAfter = canvas.debugWindowPoint(forDocument: anchor)
            check("⌘-scroll zooms around the pointer", model.zoom > 4 && hypot(anchorAfter.x - anchorBefore.x, anchorAfter.y - anchorBefore.y) < 1.5,
                  "zoom \(model.zoom) drift \(NSStringFromPoint(anchorBefore)) -> \(NSStringFromPoint(anchorAfter))")
        } else {
            check("⌘-scroll zooms around the pointer", false, "no scroll event")
        }
        if let panEvent = scroll(editor, at: anchor, dx: -30, dy: -20, command: false) {
            let start = canvas.debugWindowPoint(forDocument: anchor)
            canvas.scrollWheel(with: panEvent)
            let end = canvas.debugWindowPoint(forDocument: anchor)
            check("scrolling pans the zoomed canvas", abs(end.x - start.x + 30) < 1 && abs(end.y - start.y) > 0, "\(NSStringFromPoint(start)) -> \(NSStringFromPoint(end))")
        }
        canvas.perform(.fit)
        await pause(0.4)
        check("⌘0 returns to fit", model.zoomsToFit && abs(model.zoom - fitZoom) < 0.001, "zoom \(model.zoom)")
        editor.window?.close()
    }

    // MARK: Undo

    /// C5 and C6 on a live editor: no-op clicks keep redo; colour runs fold into one step and end on undo, redo and selection change.
    private static func undoRuns() async {
        guard let editor = await openEditor() else { return }
        let model = editor.model
        model.tool = .rectangle
        drag(editor, from: CGPoint(x: 40, y: 40), to: CGPoint(x: 120, y: 100))
        drag(editor, from: CGPoint(x: 200, y: 150), to: CGPoint(x: 300, y: 230))
        model.undo()
        check("undo removes the last rect", model.document.items.count == 1 && model.canRedo, "items \(model.document.items.count)")

        click(editor, at: CGPoint(x: 350, y: 60))
        check("no-op click with a shape tool keeps redo", model.canRedo && model.document.items.count == 1, "canRedo \(model.canRedo) items \(model.document.items.count)")

        model.tool = .select
        click(editor, at: CGPoint(x: 80, y: 70))
        click(editor, at: CGPoint(x: 120, y: 100))
        check("selecting and clicking a handle keeps redo", model.selectedID != nil && model.canRedo, "selected \(model.selectedID != nil) canRedo \(model.canRedo)")

        click(editor, at: CGPoint(x: 350, y: 260))
        check("clicking empty canvas keeps redo", model.canRedo, "canRedo \(model.canRedo)")
        model.redo()
        check("redo brings the rect back", model.document.items.count == 2, "items \(model.document.items.count)")

        let red = RGBAColor(hex: 0xFF0000), green = RGBAColor(hex: 0x00FF00), blue = RGBAColor(hex: 0x0000FF)
        let original = model.document.items[0].color
        model.selectedID = model.document.items[0].id
        let depth = model.history.undoStack.count
        model.setColor(red, coalescing: true)
        model.setColor(green, coalescing: true)
        model.setColor(blue, coalescing: true)
        check("a colour run is one undo step", model.history.undoStack.count == depth + 1 && model.document.items[0].color == blue,
              "steps added \(model.history.undoStack.count - depth)")
        model.undo()
        check("undo restores the colour before the run", model.document.items[0].color == original, "\(model.document.items[0].color)")
        model.redo()
        model.setColor(red, coalescing: true)
        model.undo()
        check("redo ends the run", model.document.items[0].color == blue, "\(model.document.items[0].color)")
        model.undo()
        model.setColor(green, coalescing: true)
        model.undo()
        check("undo ends the run", model.document.items[0].color == original, "\(model.document.items[0].color)")

        model.setColor(red, coalescing: true)
        let first = model.selectedID
        model.selectedID = nil
        model.selectedID = first
        model.setColor(green, coalescing: true)
        model.undo()
        check("selection change ends the run", model.document.items[0].color == red, "\(model.document.items[0].color)")
        editor.window?.close()
    }

    // MARK: Colour panel

    /// C4: two editors; the colour panel changes only the one in front, and closing every editor disconnects it.
    private static func colourPanel() async {
        guard let a = await openEditor(), let b = await openEditor(), let c = await openEditor() else { return }
        for editor in [a, b] {
            editor.model.tool = .rectangle
            drag(editor, from: CGPoint(x: 60, y: 60), to: CGPoint(x: 160, y: 140))
        }
        let startA = a.model.document.items[0].color
        let startB = b.model.document.items[0].color
        let bridge = ColorPanelBridge.shared
        let panel = NSColorPanel.shared
        bridge.open(initial: startA, target: .annotation, for: a.model)
        bridge.open(initial: startB, target: .annotation, for: b.model)
        panel.orderOut(nil)

        b.window?.makeKey()
        b.window?.makeMain()
        let realFront = EditorWindowController.frontmostModel
        info("front without activation", realFront === b.model ? "B" : realFront == nil ? "none" : "other")
        if realFront !== b.model { EditorWindowController.debugFrontmost = b }

        func send(_ color: NSColor) {
            panel.color = color
            NSApp.sendAction(Selector(("colorChanged:")), to: panelTarget(panel) ?? bridge, from: panel)
        }
        info("panel target readable", panelTarget(panel) === bridge ? "yes, bridge" : "no")
        send(.blue)
        send(NSColor(srgbRed: 0, green: 0, blue: 0.8, alpha: 1))
        let colourB = b.model.document.items[0].color
        check("only the front editor changes", colourB != startB && colourB.blue > 0.7 && a.model.document.items[0].color == startA,
              "B \(colourB) A unchanged \(a.model.document.items[0].color == startA)")
        b.model.undo()
        check("panel drags fold into one undo step", b.model.document.items[0].color == startB, "\(b.model.document.items[0].color)")

        EditorWindowController.debugFrontmost = c
        send(.green)
        check("an editor that never opened the panel ignores it",
              a.model.document.items[0].color == startA && b.model.document.items[0].color == startB && c.model.document.items.isEmpty, "")

        EditorWindowController.debugFrontmost = a
        send(.green)
        check("switching front switches the target", a.model.document.items[0].color.green > 0.5 && b.model.document.items[0].color == startB, "")

        EditorWindowController.debugFrontmost = nil
        b.window?.close()
        check("panel stays connected while editors remain", panelTarget(panel) === bridge, "")
        a.window?.close()
        c.window?.close()
        check("closing every editor disconnects the panel", panelTarget(panel) == nil, "target \(String(describing: panelTarget(panel)))")
    }

    /// NSColorPanel has a setter for its target but no getter, so read the instance variable behind it.
    private static func panelTarget(_ panel: NSColorPanel) -> AnyObject? {
        var type: AnyClass? = NSColorPanel.self
        while let current = type {
            if let ivar = class_getInstanceVariable(current, "_target") { return object_getIvar(panel, ivar) as AnyObject? }
            type = class_getSuperclass(current)
        }
        return nil
    }

    // MARK: Pin

    static func pinWindows() -> [NSWindow] {
        NSApp.windows.filter { "\(type(of: $0))" == "PinWindow" && $0.isVisible }
    }

    private static func pins() async {
        let screens = NSScreen.screens
        info("screens", screens.map { NSStringFromRect($0.frame) }.joined(separator: " "))
        let main = screens[0]
        let image = pattern(width: 400, height: 300)
        let partly = CGRect(x: main.frame.width - 80, y: main.frame.height - 60, width: 200, height: 150)
        PinController.shared.pin(capture: Capture(kind: .image(image, scale: 2), sourceRect: partly), sendToBack: true)
        if let window = pinWindows().last {
            check("pin clamps onto the source display", main.visibleFrame.contains(window.frame), "pin \(NSStringFromRect(window.frame)) visible \(NSStringFromRect(main.visibleFrame))")
        }
        let away = CGRect(x: -5000, y: -5000, width: 200, height: 150)
        PinController.shared.pin(capture: Capture(kind: .image(image, scale: 2), sourceRect: away), sendToBack: true)
        if let window = pinWindows().last {
            check("pin with an off-screen source lands on a screen", screens.contains { $0.visibleFrame.contains(window.frame) }, NSStringFromRect(window.frame))
        }
        for (index, screen) in screens.enumerated().dropFirst() {
            let global = Displays.globalRect(fromAppKit: screen.frame)
            let source = CGRect(x: global.maxX - 100, y: global.minY + 40, width: 200, height: 150)
            PinController.shared.pin(capture: Capture(kind: .image(image, scale: 2), sourceRect: source), sendToBack: true)
            if let window = pinWindows().last {
                check("pin stays on screen \(index)", screen.visibleFrame.contains(window.frame), NSStringFromRect(window.frame))
            }
        }

        guard let window = pinWindows().first, let content = window.contentView else {
            check("pin window", false, "none")
            return
        }
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
        let menu = content.menu(for: event)
        info("pin menu", menu?.items.map(\.title).joined(separator: ", ") ?? "none")
        if let lock = menu?.items.first(where: { $0.title == "Lock in Place" }), let action = lock.action {
            NSApp.sendAction(action, to: lock.target, from: lock)
        }
        check("lock makes the pin click-through", window.ignoresMouseEvents && PinController.shared.lockedCount == 1,
              "ignoresMouseEvents \(window.ignoresMouseEvents) locked \(PinController.shared.lockedCount)")
        PinController.shared.unlockAll()
        check("unlock all restores it", !window.ignoresMouseEvents && PinController.shared.lockedCount == 0, "ignoresMouseEvents \(window.ignoresMouseEvents)")

        for pin in pinWindows() {
            pin.keyDown(with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: pin.windowNumber, context: nil,
                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
            )!)
        }
        _ = await waitFor(1) { pinWindows().isEmpty ? true : nil }
        check("Esc closes pins", pinWindows().isEmpty, "\(pinWindows().count) left")
    }

    // MARK: Scrolling capture

    /// C9: cancelling while the first frame is being prepared shows no error and leaves no grabber behind.
    /// Default-preset rules: which captures it styles, that a styled capture reopens editable, and that presets persist.
    private static func beautify() {
        let settings = SettingsStore.shared
        let saved = (settings.beautifyPresets, settings.beautifyAutoApply, settings.beautifyAutoApplyOutside)
        defer { (settings.beautifyPresets, settings.beautifyAutoApply, settings.beautifyAutoApplyOutside) = saved }
        settings.beautifyPresets = .starter
        guard let preset = settings.beautifyPresets.defaultPreset else { return check("starter default", false, "none") }
        let raw = pattern(width: 400, height: 300)
        let area = Capture(kind: .image(raw, scale: 2))
        var window = Capture(kind: .image(raw, scale: 2))
        window.isWindow = true
        func size(_ capture: Capture) -> String { capture.image.map { "\($0.width)x\($0.height)" } ?? "none" }

        settings.beautifyAutoApply = .windows
        settings.beautifyAutoApplyOutside = true
        let freshArea = AppCoordinator.shared.fresh(area)
        check("windows only: area capture untouched", freshArea.unstyled == nil && size(freshArea) == "400x300", size(freshArea))
        let freshWindow = AppCoordinator.shared.fresh(window)
        let padding = Int(preset.style.padding * 2) * 2
        check("windows only: window capture framed", freshWindow.unstyled != nil && size(freshWindow) == "\(400 + padding)x\(300 + padding)", size(freshWindow))

        var twice = freshWindow
        twice.applyStyle(preset.style)
        check("applying again doesn't frame twice", size(twice) == size(freshWindow) && twice.unstyled?.image.width == 400 && twice.sourceRect == freshWindow.sourceRect, size(twice))

        if let model = EditorModel(capture: freshWindow, name: "Beautify") {
            let pixels = "\(Int(model.pixelSize.width))x\(Int(model.pixelSize.height))"
            check("styled capture reopens on the original", model.baseImage.width == 400 && model.document.style == preset.style, "base \(model.baseImage.width), style matches \(model.document.style == preset.style)")
            check("styled capture isn't framed twice", pixels == size(freshWindow), "\(pixels) vs \(size(freshWindow))")
            check("styled capture opens without unsaved changes", !model.hasUnexportedChanges, "\(model.hasUnexportedChanges)")
            model.setBeautifyEnabled(false)
            let plain = model.exportImage().map { "\($0.width)x\($0.height)" } ?? "none"
            check("background can be removed", plain == "400x300", plain)
        } else {
            check("editor model", false, "nil")
        }

        settings.beautifyAutoApply = .all
        settings.beautifyAutoApplyOutside = false
        let editorOnly = AppCoordinator.shared.fresh(area)
        check("editor only: capture untouched", editorOnly.unstyled == nil && size(editorOnly) == "400x300", size(editorOnly))
        let applied = EditorModel(capture: editorOnly, name: "Beautify")
        check("editor only: editor opens styled", applied?.document.style == preset.style, "\(applied?.document.style.enabled ?? false)")
        let fromFile = EditorModel(capture: area, name: "Beautify")
        check("files and history aren't styled", fromFile?.document.style.enabled == false, "\(fromFile?.document.style.enabled ?? true)")

        settings.beautifyAutoApply = .never
        let never = EditorModel(capture: editorOnly, name: "Beautify")
        check("never: editor opens plain", never?.document.style.enabled == false, "\(never?.document.style.enabled ?? true)")
        never?.setBeautifyEnabled(true)
        check("switching on starts from the default preset", never?.document.style == preset.style, "\(never?.document.style.background == preset.style.background)")

        var library = settings.beautifyPresets
        let added = library.save(BeautifyStyle(padding: 20, background: .wallpaper("aurora"), alignment: .bottom))
        library.rename(added.id, to: "Launch")
        library.setDefault(added.id)
        settings.beautifyPresets = library
        let reloaded = SettingsStore(defaults: QuietMode.settingsDefaults).beautifyPresets
        check("presets persist", reloaded == library && reloaded.defaultPreset?.name == "Launch", "\(reloaded.presets.map(\.name))")
    }

    // MARK: Settings

    /// Updates: the feed and key ship in Info.plist, this launch never starts Sparkle, the toggle defaults on,
    /// and the menu offers the check right under About.
// MARK: Output settings, history, warnings, backup and automation

    /// Group G: after-capture choices, the filename counter, sRGB, history retention and opened files, warnings,
    /// settings backup, the scroll-capture keys, URL automation and Presenter Overlay. Runs only in quiet mode,
    /// since it rewrites settings and History.
    private static func outputSettings() async {
        guard QuietMode.isOn else {
            check("quiet mode", false, "this suite changes settings and History, so it only runs with -pellicleQuiet YES")
            return
        }
        let settings = SettingsStore.shared
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-output-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        // After-capture choices per type.
        settings.afterCaptureShowQuickAccess = false
        settings.afterCaptureCopy = false
        settings.afterCaptureSave = true
        settings.afterCaptureAnnotate = false
        settings.afterCapturePin = true
        settings.afterRecordingShowQuickAccess = true
        settings.afterRecordingCopy = false
        settings.afterRecordingSave = false
        let shot = AfterCapturePlan(screenshot: settings.screenshotChoices, recording: settings.recordingChoices, override: nil, isVideo: false)
        let video = AfterCapturePlan(screenshot: settings.screenshotChoices, recording: settings.recordingChoices, override: nil, isVideo: true)
        check("screenshots follow their own column", shot.pin && shot.save && !shot.showQuickAccess, "\(shot)")
        check("recordings follow theirs", video.showQuickAccess && !video.save && !video.pin, "\(video)")
        let pinned = AfterCapturePlan(screenshot: settings.screenshotChoices, recording: settings.recordingChoices, override: .copy, isVideo: false)
        check("a shortcut's own action wins", pinned.copy && !pinned.pin && !pinned.save, "\(pinned)")

        // Filename counter and UTC.
        settings.saveFolder = scratch
        settings.imageFormat = .png
        settings.askForName = false
        settings.filenameTemplate = "Shot {###}"
        settings.filenameCounter = 7
        check("counter in the name", settings.expandedFilename() == "Shot 007", settings.expandedFilename())
        let image = pattern(width: 64, height: 48)
        let first = try? OutputService.shared.save(Capture(kind: .image(image, scale: 1)))
        let second = try? OutputService.shared.save(Capture(kind: .image(image, scale: 1)))
        check("saves count up", first?.lastPathComponent == "Shot 007.png" && second?.lastPathComponent == "Shot 008.png" && settings.filenameCounter == 9,
              "\(first?.lastPathComponent ?? "nil"), \(second?.lastPathComponent ?? "nil"), next \(settings.filenameCounter)")
        let copy = scratch.appendingPathComponent("elsewhere.png")
        _ = try? OutputService.shared.save(Capture(kind: .image(image, scale: 1)), to: copy)
        check("Save As leaves the counter", settings.filenameCounter == 9, "next \(settings.filenameCounter)")
        settings.filenameTemplate = "Shot {yyyy}"
        settings.advanceFilenameCounter()
        check("no {#}, no count", settings.filenameCounter == 9, "next \(settings.filenameCounter)")
        settings.filenameTemplate = "{HH}"
        settings.filenameUsesUTC = true
        let utcHour = String(format: "%02d", Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: Date()).hour ?? -1)
        check("UTC hours", settings.expandedFilename() == utcHour, "\(settings.expandedFilename()) vs \(utcHour)")
        settings.filenameUsesUTC = false
        settings.filenameTemplate = "Pellicle {yyyy-MM-dd} at {HH.mm.ss}"

        // sRGB.
        let p3 = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        p3.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: [1, 0, 0, 1])!)
        p3.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        settings.convertToSRGB = true
        let converted = AppCoordinator.shared.fresh(Capture(kind: .image(p3.makeImage()!, scale: 1))).image
        check("sRGB on converts", converted?.colorSpace?.name == CGColorSpace.sRGB, "\(converted?.colorSpace?.name as String? ?? "nil")")
        settings.convertToSRGB = false
        let kept = AppCoordinator.shared.fresh(Capture(kind: .image(p3.makeImage()!, scale: 1))).image
        check("control: sRGB off keeps Display P3", kept?.colorSpace?.name == CGColorSpace.displayP3, "\(kept?.colorSpace?.name as String? ?? "nil")")

        // History retention and opened files.
        let store = HistoryStore.shared
        settings.historyLimit = 50
        settings.historyRetention = .forever
        let old = Capture(kind: .image(image, scale: 1), createdAt: Date().addingTimeInterval(-10 * 86_400))
        let recent = Capture(kind: .image(image, scale: 1))
        store.add(old)
        store.add(recent)
        let added = await waitFor(5) { store.record(for: old.id) != nil && store.record(for: recent.id) != nil ? true : nil } ?? false
        check("seeded", added, "records \(store.records.count)")
        store.prune()
        check("control: Never keeps old captures", store.record(for: old.id) != nil, "")
        settings.historyRetention = .oneWeek
        store.prune()
        check("a week drops the 10-day-old one", store.record(for: old.id) == nil && store.record(for: recent.id) != nil, "records \(store.records.count)")
        settings.historyRetention = .forever

        let opened = scratch.appendingPathComponent("Opened.png")
        try? ImageEncoder.encode(image, as: .png).write(to: opened)
        let before = store.records.count
        if let loaded = Capture(contentsOf: opened) {
            let one = await store.addOpened(loaded, from: opened)
            _ = await waitFor(5) { store.record(for: one.id) }
            let two = await store.addOpened(Capture(contentsOf: opened) ?? loaded, from: opened)
            let matching = store.records.filter { $0.sourcePath == opened.standardizedFileURL.path }
            check("opened file joins History once", matching.count == 1 && one.id == two.id && store.records.count == before + 1,
                  "matching \(matching.count), same id \(one.id == two.id), records \(before) -> \(store.records.count)")
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: opened.path)
            let three = await store.addOpened(Capture(contentsOf: opened) ?? loaded, from: opened)
            _ = await waitFor(5) { store.record(for: three.id) }
            check("an edited file is a new entry", three.id != one.id && store.records.filter { $0.sourcePath == opened.standardizedFileURL.path }.count == 2, "")
        } else {
            check("opened file joins History once", false, "couldn't load \(opened.path)")
        }

        // Warnings.
        Warnings.resetAll()
        Warnings.debugAsked = []
        Warnings.debugAnswer = false
        Warnings.debugTickSuppression = true
        let declined = Warnings.confirm(.moveToTrash, message: "", detail: "", action: "")
        check("Cancel with the box ticked doesn't stick", !declined && !Warnings.isSuppressed(.moveToTrash), "")
        Warnings.debugAnswer = true
        let accepted = Warnings.confirm(.moveToTrash, message: "", detail: "", action: "")
        Warnings.debugAnswer = false
        let skipped = Warnings.confirm(.moveToTrash, message: "", detail: "", action: "")
        check("Don't ask again sticks on confirm", accepted && skipped && Warnings.debugAsked == [.moveToTrash, .moveToTrash], "\(Warnings.debugAsked)")
        Warnings.resetAll()
        check("Reset Warnings brings it back", !Warnings.isSuppressed(.moveToTrash) && settings.suppressedWarnings.isEmpty, "\(settings.suppressedWarnings)")
        Warnings.debugTickSuppression = false

        let controller = RecordingController.shared
        settings.recordingCountdown = 0
        settings.recordingCamera = true
        controller.debugCameraTestPattern = true
        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 600, gif: false, out: nil)
        if await waitUntilRecording() {
            await pause(1)
            Warnings.debugAsked = []
            Warnings.debugAnswer = false
            controller.confirmDiscard()
            check("Cancel keeps recording", controller.state == .recording && Warnings.debugAsked == [.discardRecording], "state \(controller.state) asked \(Warnings.debugAsked)")

            // Presenter Overlay: the bubble steps aside while macOS draws the person into the stream.
            let bubble = controller.debugBubble
            _ = await waitFor(3) { (bubble?.alphaValue ?? 0) > 0.9 ? true : nil }
            controller.presenterOverlayChanged(true)
            let aside = await waitFor(2) { (bubble?.alphaValue ?? 1) < 0.01 ? true : nil } ?? false
            check("Presenter Overlay hides the bubble", aside && bubble?.ignoresMouseEvents == true && bubble?.isVisible == true,
                  "alpha \(bubble?.alphaValue ?? -1) visible \(bubble?.isVisible ?? false)")
            controller.presenterOverlayChanged(false)
            let back = await waitFor(2) { (bubble?.alphaValue ?? 0) > 0.99 ? true : nil } ?? false
            check("and brings it back", back && bubble?.ignoresMouseEvents == false, "alpha \(bubble?.alphaValue ?? -1)")

            Warnings.debugAnswer = true
            controller.confirmDiscard()
            let idle = await waitFor(10) { controller.state == .idle ? true : nil } ?? false
            check("Discard goes ahead", idle, "\(controller.state)")
        } else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
        }
        controller.debugCameraTestPattern = false
        settings.recordingCamera = false
        Warnings.debugAnswer = nil

        // Settings backup: everything listed comes back, nothing else gets in.
        settings.imageFormat = .webp
        settings.selfTimerSeconds = 7
        settings.allowURLAutomation = false
        if let data = try? SettingsTransfer.backupData(), let contents = try? SettingsBackup.decode(data) {
            check("backup carries choices", contents.preferences["imageFormat"] as? String == "webp" && contents.preferences["selfTimerSeconds"] as? Int == 7,
                  "\(contents.preferences.count) settings")
            check("backup leaves out URL automation", contents.preferences["allowURLAutomation"] == nil, "")
            var crafted = contents
            crafted.preferences["allowURLAutomation"] = true
            crafted.preferences["planted"] = "x"
            crafted.preferences["selfTimerSeconds"] = 3
            crafted.saveFolder = "/System/Library"
            let reread = (try? SettingsBackup.encode(crafted)).flatMap { try? SettingsBackup.decode($0) }
            let attack = try? PropertyListSerialization.data(fromPropertyList: [
                "format": SettingsBackup.format, "version": 1,
                "preferences": ["allowURLAutomation": true, "planted": "x", "selfTimerSeconds": "3", "historyTextSearch": true],
            ], format: .binary, options: 0)
            let attacked = attack.flatMap { try? SettingsBackup.decode($0) }
            check("a crafted file can't switch on automation or plant keys", attacked?.preferences.isEmpty == true, "\(attacked?.preferences.keys.sorted() ?? [])")
            if let reread {
                let defaults = settings.storage
                _ = SettingsTransfer.apply(reread)
                check("import restores settings", defaults.integer(forKey: "selfTimerSeconds") == 3, "\(defaults.integer(forKey: "selfTimerSeconds"))")
                check("import never turns on URL automation", defaults.object(forKey: "allowURLAutomation") as? Bool != true, "")
                check("import drops unknown keys", defaults.object(forKey: "planted") == nil, "")
                check("an unwritable save folder is ignored", defaults.string(forKey: "saveFolder") == scratch.path, defaults.string(forKey: "saveFolder") ?? "nil")
                var good = reread
                good.saveFolder = scratch.appendingPathComponent("Shots").path
                try? FileManager.default.createDirectory(atPath: good.saveFolder!, withIntermediateDirectories: true)
                _ = SettingsTransfer.apply(good)
                check("a writable save folder comes in", defaults.string(forKey: "saveFolder") == good.saveFolder, defaults.string(forKey: "saveFolder") ?? "nil")
            }
        } else {
            check("backup encodes", false, "")
        }
        let schema = SettingsBackup.Schema.pellicle
        func choices(_ key: String) -> Set<String> {
            if case .choice(let values) = schema.rules[key] { return values }
            if case .choices(let values) = schema.rules[key] { return values }
            return []
        }
        let enums: [(String, [String])] = [
            ("captureScale", CaptureScale.allCases.map(\.rawValue)), ("imageFormat", ImageFormat.allCases.map(\.rawValue)),
            ("allInOneMode", CaptureMode.allCases.map(\.rawValue)), ("quickAccessCorner", QuickAccessCorner.allCases.map(\.rawValue)),
            ("quickAccessSize", QuickAccessSize.allCases.map(\.rawValue)), ("recordingCodec", RecordingCodec.allCases.map(\.rawValue)),
            ("recordingCameraShape", CameraShape.allCases.map(\.rawValue)), ("recordingCameraSize", CameraSize.allCases.map(\.rawValue)),
            ("recordingKeystrokeMode", KeystrokeFeed.Mode.allCases.map(\.rawValue)), ("videoExportFormat", VideoExportFormat.allCases.map(\.rawValue)),
            ("videoExportCodec", RecordingCodec.allCases.map(\.rawValue)), ("videoExportQuality", VideoQuality.allCases.map(\.rawValue)),
            ("beautifyAutoApply", BeautifyAutoApply.allCases.map(\.rawValue)), ("suppressedWarnings", Warning.allCases.map(\.rawValue)),
            ("recordingResolution", RecordingResolution.allCases.map(\.rawValue)), ("recordingKeystrokePosition", KeystrokePosition.allCases.map(\.rawValue)),
            ("recordingKeystrokeSize", KeystrokeSize.allCases.map(\.rawValue)), ("recordingKeystrokeStyle", KeystrokeStyle.allCases.map(\.rawValue)),
        ]
        let drift = enums.filter { choices($0.0) != Set($0.1) }.map(\.0)
        check("backup schema matches the app's choices", drift.isEmpty, drift.isEmpty ? "\(enums.count) lists" : "out of step: \(drift)")
        // Write every setting once, so the check below sees the whole set and not only the ones changed so far.
        for child in Mirror(reflecting: settings).children {
            guard let name = child.label?.trimmingCharacters(in: CharacterSet(charactersIn: "_")), !name.hasPrefix("$") else { continue }
            if settings.storage.object(forKey: name) == nil, let flag = child.value as? Bool { settings.storage.set(flag, forKey: name) }
        }
        let excluded = SettingsBackup.leftOut
        let stored = Set(settings.storage.dictionaryRepresentation().keys).subtracting(UserDefaults(suiteName: "pellicle-empty-\(UUID().uuidString)")?.dictionaryRepresentation().keys.map { $0 } ?? [])
        let unlisted = stored.filter { !$0.hasPrefix(SettingsBackup.shortcutPrefix) && schema.rules[$0] == nil && !excluded.contains($0) }
        check("every setting Pellicle stores is in the backup or left out on purpose", unlisted.isEmpty, "\(stored.count) stored, unlisted \(unlisted.sorted())")
        let retention = Set(HistoryRetention.allCases.map(\.rawValue))
        if case .intChoice(let days) = schema.rules["historyRetentionDays"] {
            check("retention choices match", days == retention, "\(days.sorted())")
        }
        let shortcuts = Set(Hotkeys.bindings.map(\.name.rawValue))
        check("backup carries every capture shortcut", shortcuts == schema.shortcuts, "missing \(shortcuts.subtracting(schema.shortcuts).sorted()) extra \(schema.shortcuts.subtracting(shortcuts).sorted())")

        // Scroll-capture keys.
        let scroll = ScrollCaptureController.shared
        scroll.debugPresent(area: cornerRect(width: 200, height: 150), state: "ready", frames: [], appearance: nil)
        await pause(0.3)
        check("keys on while the bar is up", scroll.keysActive, "phase \(scroll.debugPhase)")
        scroll.handle(.confirm)
        let started = await waitFor(3) { scroll.debugPhase == "capturing" ? true : nil } ?? false
        check("Return starts", started, "phase \(scroll.debugPhase)")
        scroll.handle(.cancel)
        let cancelled = await waitFor(3) { !scroll.isActive ? true : nil } ?? false
        check("Escape cancels and the keys go off", cancelled && !scroll.keysActive, "phase \(scroll.debugPhase) keys \(scroll.keysActive)")
        scroll.handle(.confirm)
        check("control: Return with no bar does nothing", !scroll.isActive, "phase \(scroll.debugPhase)")

        // URL automation.
        func values(_ pairs: [String: String]) -> (String) -> String? { { pairs[$0] } }
        let main = NSScreen.screens[0]
        if case .action(.automated(let request)) = URLRouter.automation(
            for: "capture-area", value: values(["x": "10", "y": "20", "width": "300", "height": "200", "display": "1", "action": "pin"]), activate: false
        ) {
            let expected = Displays.globalRect(fromAppKit: CGRect(x: main.frame.minX + 10, y: main.frame.minY + 20, width: 300, height: 200))
            check("capture-area reads the area", request.area == expected && request.then == .pin, "\(String(describing: request.area)) vs \(expected)")
        } else {
            check("capture-area reads the area", false, "no request")
        }
        let bad: [(String, [String: String])] = [
            ("capture-area", ["x": "1", "y": "2", "width": "3"]), ("capture-area", ["x": "a", "y": "2", "width": "3", "height": "4"]),
            ("capture-fullscreen", ["display": "9"]), ("capture-area", ["action": "explode"]),
        ]
        let rejected = bad.filter { if case .invalid = URLRouter.automation(for: $0.0, value: values($0.1), activate: false) { return true } else { return false } }
        check("bad links are refused", rejected.count == bad.count, "\(rejected.count) of \(bad.count)")
        check("tab names", URLRouter.settingsTab(named: "screenshots") == .capture && URLRouter.settingsTab(named: "history") == .history, "")

        let pins = PinController.shared.count
        let pinFile = scratch.appendingPathComponent("Pin.png")
        try? ImageEncoder.encode(image, as: .png).write(to: pinFile)
        var link = URLComponents(string: "pellicle://pin")!
        link.queryItems = [URLQueryItem(name: "file", value: pinFile.path)]
        let accesses = Mutex<[String]>([])
        URLRouter.fileSystem = AutomationFile.FileSystem(
            resolve: { url in accesses.withLock { $0.append("resolve") }; return AutomationFile.FileSystem.live.resolve(url) },
            regularFile: { url in accesses.withLock { $0.append("stat") }; return AutomationFile.FileSystem.live.regularFile(url) }
        )
        defer { URLRouter.fileSystem = .live }
        settings.allowURLAutomation = false
        for route in ["pin", "quick-access", "annotate", "capture-text"] {
            var other = link
            other.host = route
            URLRouter.handle(other.url!, trusted: false)
        }
        await pause(0.5)
        check("links from other apps wait for the setting", PinController.shared.count == pins && accesses.withLock { $0 }.isEmpty,
              "pins \(pins) -> \(PinController.shared.count), file checks \(accesses.withLock { $0 })")
        let unknown = AutomationLink.routes.filter {
            if case .invalid("unknown link") = URLRouter.automation(for: $0, value: { _ in nil }, activate: false) { return true } else { return false }
        }
        check("every gated route is handled", unknown.isEmpty, "\(AutomationLink.routes.count) routes, unhandled \(unknown.sorted())")
        var outside = link
        outside.queryItems = [URLQueryItem(name: "file", value: "https://example.com/a.png")]
        if case .invalid = URLRouter.automation(for: "pin", value: { name in outside.queryItems?.first { $0.name == name }?.value }, activate: false) {
            check("remote files are refused", true, "")
        } else {
            check("remote files are refused", false, "")
        }
        settings.allowURLAutomation = true
        URLRouter.handle(link.url!, trusted: false)
        let pinnedByLink = await waitFor(3) { PinController.shared.count == pins + 1 ? true : nil } ?? false
        check("control: with it on, pin?file= pins after checking the file", pinnedByLink && !accesses.withLock { $0 }.isEmpty,
              "pins \(pins) -> \(PinController.shared.count), file checks \(accesses.withLock { $0 }.count)")
        settings.allowURLAutomation = false
        PinController.shared.closeAll()
    }

    private static func updateSettings() {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = info["SUFeedURL"] as? String
        check("feed URL", feed == "https://github.com/RebelCode/pellicle/releases/latest/download/appcast.xml", feed ?? "missing")
        let key = (info["SUPublicEDKey"] as? String).flatMap { Data(base64Encoded: $0) }
        check("public EdDSA key", key?.count == 32, "\(key?.count ?? 0) bytes")
        check("automatic checks on without asking", info["SUEnableAutomaticChecks"] as? Bool == true, "\(info["SUEnableAutomaticChecks"] ?? "missing")")
        check("checks daily", info["SUScheduledCheckInterval"] as? Int == 86400, "\(info["SUScheduledCheckInterval"] ?? "missing")")
        let updater = Updater.shared
        updater.start()
        check("updater stays off in debug launches", !Updater.isAllowed && !updater.isRunning, "allowed \(Updater.isAllowed), running \(updater.isRunning)")
        check("toggle defaults on", updater.checksAutomatically, "\(updater.checksAutomatically)")
        let lines = StatusMenu().describe().components(separatedBy: "\n")
        let about = lines.firstIndex(of: "About Pellicle")
        let item = lines.firstIndex(of: "Check for Updates\u{2026}")
        check("menu item under About", about != nil && item == about.map { $0 + 1 }, "about \(about ?? -1), item \(item ?? -1)")
    }

    private static func scrollCancel() async {
        let controller = ScrollCaptureController.shared
        let area = cornerRect(width: 200, height: 150)
        for delay in [0.0, 0.02, 0.06, 0.12, 0.25, 0.5] {
            let messages = HUD.debugMessages.count
            controller.debugPresent(area: area, state: "ready", frames: [], appearance: nil)
            await pause(0.3)
            controller.debugBegin()
            if delay > 0 { await pause(delay) }
            let hadGrabber = controller.debugHasGrabber
            controller.debugCancel()
            await pause(1.5)
            let shown = Array(HUD.debugMessages.dropFirst(messages))
            check("cancel after \(Int(delay * 1000)) ms", !controller.isActive && !controller.debugHasGrabber && shown.isEmpty,
                  "grabber at cancel \(hadGrabber) active \(controller.isActive) grabber after \(controller.debugHasGrabber) HUD \(shown)")
        }
        controller.debugPresent(area: area, state: "ready", frames: [], appearance: nil)
        await pause(0.3)
        controller.debugBegin()
        let ready = await waitFor(5) { controller.debugFrameCount > 0 ? true : nil }
        check("control: an uncancelled start grabs a frame", ready == true && controller.debugHasGrabber, "frames \(controller.debugFrameCount)")
        controller.debugCancel()
        check("control: cancel then clears it", !controller.debugHasGrabber && !controller.isActive, "")
    }

    /// Feeds frames cut from a tall, then a wide, synthetic image through the controller and finishes
    /// through the normal path, so both directions are stitched back to the original.
    private static func scrollFeed() async {
        await scrollFeed(axis: .vertical)
        await scrollFeed(axis: .horizontal)
    }

    private static func scrollFeed(axis: ScrollStitcher.Axis) async {
        let vertical = axis == .vertical
        let width = vertical ? 400 : 1600, height = vertical ? 1600 : 400
        var state: UInt32 = 12345
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for y in stride(from: 0, to: height, by: 6) {
            for x in stride(from: 0, to: width, by: 20) {
                state = state &* 1_664_525 &+ 1_013_904_223
                context.setFillColor(red: CGFloat(state >> 24) / 255, green: CGFloat((state >> 16) & 0xFF) / 255, blue: CGFloat((state >> 8) & 0xFF) / 255, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 20, height: 6))
            }
        }
        let full = context.makeImage()!
        let frames = [0, 280, 560, 840, 1100].compactMap { start in
            full.cropping(to: vertical ? CGRect(x: 0, y: start, width: width, height: 500) : CGRect(x: start, y: 0, width: 500, height: height))
        }
        let name = vertical ? "down" : "sideways"
        let controller = ScrollCaptureController.shared
        let area = vertical ? cornerRect(width: 200, height: 250) : cornerRect(width: 250, height: 200)
        controller.debugPresent(area: area, state: "capturing", frames: frames, appearance: nil)
        _ = await waitFor(10) { controller.debugFrameCount == frames.count ? true : nil }
        info("frames accepted \(name)", "\(controller.debugFrameCount) of \(frames.count)")
        check("direction found \(name)", controller.debugAxis == axis, "\(String(describing: controller.debugAxis))")
        controller.debugFinish()
        let panel = await waitFor(10) { quickAccessPanels.first { $0.capture.image != nil } }
        if let image = panel?.capture.image {
            let same = Bitmap(image).changed(from: Bitmap(full), in: CGRect(x: 0, y: 0, width: width, height: height))
            check("stitched result \(name)", image.width == width && image.height == height && same == 0,
                  "\(image.width)x\(image.height) differing \(String(format: "%.4f", same))")
        } else {
            check("stitched result \(name)", false, "no card")
        }
        check("session ended \(name)", !controller.isActive, "")
        panel?.dismiss(animated: false)
        _ = await waitFor(2) { quickAccessPanels.isEmpty ? true : nil }
    }

    // MARK: All-In-One and self-timer

    /// Drives the All-In-One picker with keys handed to its view: remembered area, mode keys, timer, Control to copy.
    private static func modes() async {
        let settings = SettingsStore.shared
        settings.freezeScreen = false
        settings.allInOneMode = .area
        settings.allInOneTimer = 0
        let remembered = CGRect(x: 300, y: 200, width: 400, height: 300)
        settings.lastArea = remembered

        func open(_ body: @escaping () async -> AreaSelection?) async -> (Task<AreaSelection?, Never>, OverlayPanel, AreaSelectionOverlay)? {
            let task = Task { await body() }
            guard let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }),
                  let overlay = AreaSelectionOverlay.active else {
                check("overlay opens", false, "no overlay panel")
                task.cancel()
                return nil
            }
            return (task, panel, overlay)
        }
        func key(_ panel: OverlayPanel, _ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            panel.overlayView.keyDown(with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            )!)
        }
        func flags(_ panel: OverlayPanel, _ flags: NSEvent.ModifierFlags) {
            panel.overlayView.flagsChanged(with: NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 59
            )!)
        }
        func show(_ rect: CGRect?) -> String { rect.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none" }
        func current(_ overlay: AreaSelectionOverlay) -> CGRect? { overlay.selection.map(Displays.globalRect(fromAppKit:)) }

        guard let (task, panel, overlay) = await open({ await AreaSelectionOverlay.selectAllInOne(activating: false) }) else { return }
        check("opens as All-In-One in the last mode", overlay.isAllInOne && overlay.mode == .area, "\(overlay.mode)")
        check("opens on the remembered area", current(overlay) == remembered, show(current(overlay)))
        check("confirm reads Capture", overlay.confirmTitle == "Capture", overlay.confirmTitle)

        key(panel, "w")
        check("W picks Window and sets the area aside", overlay.mode == .window && overlay.selection == nil && overlay.purpose == .window, "\(overlay.mode)")
        key(panel, "a")
        check("A brings the area back", overlay.mode == .area && current(overlay) == remembered, show(current(overlay)))
        key(panel, "f")
        check("F picks Full Screen", overlay.mode == .fullscreen && overlay.selection == nil && !overlay.showsLoupe, "\(overlay.mode)")
        key(panel, "g")
        check("G picks GIF on the same area", overlay.mode == .gif && current(overlay) == remembered && overlay.confirmTitle == "Record GIF", overlay.confirmTitle)
        overlay.cycleTimer()
        check("the timer stays off for recordings", overlay.timer == 0, "\(overlay.timer)")
        key(panel, "x")
        check("an unmapped key changes nothing", overlay.mode == .gif, "\(overlay.mode)")
        key(panel, "t", [.command])
        check("a key with Command changes nothing", overlay.mode == .gif, "\(overlay.mode)")
        key(panel, "a")
        overlay.cycleTimer()
        overlay.cycleTimer()
        check("the timer steps 3 then 5", overlay.timer == 5 && overlay.confirmTitle == "Capture in 5s", overlay.confirmTitle)
        flags(panel, [.control])
        check("Control turns confirm into Copy", overlay.controlCopies && overlay.confirmTitle == "Copy in 5s", overlay.confirmTitle)
        key(panel, "\r", code: 36, [.control])
        let result = await task.value
        check("Return with Control copies", result?.copy == true, "\(String(describing: result?.copy))")
        check("the result carries mode, timer and area", result?.mode == .area && result?.timer == 5 && result?.rect == remembered, "\(String(describing: result?.mode)) \(result?.timer ?? -1) \(show(result?.rect))")
        check("mode and timer are remembered", settings.allInOneMode == .area && settings.allInOneTimer == 5, "\(settings.allInOneMode) \(settings.allInOneTimer)")
        await pause(0.3)

        settings.allInOneTimer = 0
        settings.allInOneMode = .fullscreen
        guard let (fullTask, fullPanel, fullOverlay) = await open({ await AreaSelectionOverlay.selectAllInOne(activating: false) }) else { return }
        check("fullscreen opens with no area", fullOverlay.mode == .fullscreen && fullOverlay.selection == nil, show(current(fullOverlay)))
        let top = fullPanel.frame.maxY
        let click = NSPoint(x: fullPanel.frame.minX + 200, y: top - 200)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: type, location: fullPanel.convertPoint(fromScreen: click), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: fullPanel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )!
            type == .leftMouseDown ? fullPanel.overlayView.mouseDown(with: event) : fullPanel.overlayView.mouseUp(with: event)
        }
        let full = await fullTask.value
        let expected = Displays.globalRect(fromAppKit: fullPanel.screen?.frame ?? .zero)
        check("a click captures the whole display", full?.mode == .fullscreen && full?.rect == expected && full?.copy == false, show(full?.rect))
        await pause(0.3)

        guard let (timerTask, timerPanel, timerOverlay) = await open({ await AreaSelectionOverlay.select(purpose: .selfTimer, activating: false) }) else { return }
        check("self-timer picker says Start Timer", timerOverlay.confirmTitle == "Start Timer" && !timerOverlay.isFrozen, timerOverlay.confirmTitle)
        key(timerPanel, "\r", code: 36)
        let timed = await timerTask.value
        check("Return with nothing drawn takes the hovered window or the display", timed?.windowID != nil || timed?.rect.size == expected.size, show(timed?.rect))

        let rect = cornerRect(width: 300, height: 200)
        let cancelRun = Task { await SelfTimerCountdown.run(around: rect, seconds: 3) }
        let dial = await waitFor(2, { NSApp.windows.compactMap { $0 as? CountdownWindow }.first { $0.isVisible } })
        check("the countdown shows", dial != nil, "\(dial != nil)")
        let cancelStart = Date()
        dial?.onCancel?()
        let cancelled = await cancelRun.value
        check("a click cancels within a beat", !cancelled && Date().timeIntervalSince(cancelStart) < 0.3, String(format: "%.2fs", Date().timeIntervalSince(cancelStart)))
        let runStart = Date()
        let finished = await SelfTimerCountdown.run(around: rect, seconds: 1)
        let took = Date().timeIntervalSince(runStart)
        check("a one-second timer runs out", finished && took > 0.95 && took < 1.6, String(format: "%.2fs", took))
        check("the dial is gone before the capture", !NSApp.windows.contains { $0 is CountdownWindow && $0.isVisible }, "")

        let named = Task { await NamePromptPanel.ask(defaultName: "Default", fileExtension: "png", thumbnail: nil, on: NSScreen.screens[0]) }
        let prompt = await waitFor(2, { NamePromptPanel.debugCurrent })
        prompt?.debugType("Login bug", confirm: true)
        check("the name prompt returns what was typed", await named.value == "Login bug", "")
        let skipped = Task { await NamePromptPanel.ask(defaultName: "Default", fileExtension: "png", thumbnail: nil, on: NSScreen.screens[0]) }
        let second = await waitFor(2, { NamePromptPanel.debugCurrent })
        second?.debugType("ignored", confirm: false)
        check("Skip returns nothing", await skipped.value == nil, "")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-modes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        settings.saveFolder = folder
        settings.afterCaptureShowQuickAccess = true
        settings.afterCaptureCopy = false
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let panelsBefore = quickAccessPanels.count
        for format in ImageFormat.allCases {
            settings.imageFormat = format
            await AppCoordinator.shared.deliver(Capture(kind: .image(image, scale: 2)), then: .save)
        }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        let readable = files.filter { Capture(contentsOf: folder.appendingPathComponent($0))?.image?.width == image.width }
        check("Area and Save writes every format", files.count == ImageFormat.allCases.count && readable.count == files.count, files.joined(separator: ", "))
        check("Area and Save skips Quick Access", quickAccessPanels.count == panelsBefore, "\(quickAccessPanels.count - panelsBefore) new")
    }

    // MARK: Frozen frame

    /// Opens the area overlay on a real frozen frame. The overlay window, as the window server composites it, must be
    /// the frame under the dim with nothing moved, and the app may only take focus and give it back while it's up.
    private static func freeze() async {
        let settings = SettingsStore.shared
        settings.freezeScreen = true
        guard Permissions.hasScreenRecording else { return check("screen recording", false, "missing, nothing to freeze") }
        let screen = NSScreen.screens[0]
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            return check("display", false, "no SCDisplay for the main screen")
        }
        info("screen", "frame \(screen.frame) visible \(screen.visibleFrame) safe top \(screen.safeAreaInsets.top) scale \(screen.backingScaleFactor)")
        let live = await shot(SCContentFilter(display: display, excludingWindows: []), size: display.frame.size)

        // Text capture can't pick windows, so the dim covers the whole display and nothing is highlighted.
        let focusBefore = QuietMode.focusRequests.count
        let task = Task { await AreaSelectionOverlay.select(purpose: .text, activating: true) }
        guard let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }),
              let overlay = AreaSelectionOverlay.active else {
            task.cancel()
            return check("overlay opens", false, "no overlay panel")
        }
        await pause(0.6)
        check("the overlay covers the display", panel.frame == screen.frame, "\(panel.frame)")
        check("the overlay opens and closes without a window animation", panel.animationBehavior == .none, "\(panel.animationBehavior.rawValue)")
        guard let snapshot = overlay.shownImage(of: screen.displayID), overlay.isFrozen else {
            overlay.cancel()
            _ = await task.value
            return check("the overlay shows a frozen frame", false, "no snapshot")
        }
        check("the frozen frame has the display's pixels", snapshot.width == Int(display.frame.width * screen.backingScaleFactor)
            && snapshot.height == Int(display.frame.height * screen.backingScaleFactor), "\(snapshot.width)x\(snapshot.height)")
        let windows = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false))?.windows ?? []
        var shown: CGImage?
        if let window = windows.first(where: { $0.windowID == CGWindowID(panel.windowNumber) }) {
            shown = await shot(SCContentFilter(desktopIndependentWindow: window), size: window.frame.size)
        }
        let chrome = chromeRects(panel.overlayView, mouse: Displays.globalPoint(fromAppKit: overlay.mouse))
        overlay.cancel()
        _ = await task.value

        guard let shown else { return check("overlay window captured", false, "no image of the overlay window") }
        let drawn = FrameDiff.compare(shown, snapshot, dim: 0.38, scale: screen.backingScaleFactor, ignoring: chrome)
        check("the overlay draws the frozen frame in place under the dim", drawn.matches, drawn.summary)
        let shifted = FrameDiff.compare(shown, FrameDiff.shifted(snapshot, down: 33 * screen.backingScaleFactor), dim: 0.38,
                                        scale: screen.backingScaleFactor, ignoring: chrome)
        check("control: a frame 33 pt off fails the comparison", !shifted.matches, shifted.summary)
        if let live {
            let frozen = FrameDiff.compare(snapshot, live, dim: 0, scale: screen.backingScaleFactor, ignoring: [])
            check("the frozen frame lines up with the live screen", frozen.offset == (0, 0), frozen.summary)
        }

        let focus = QuietMode.focusRequests.dropFirst(focusBefore)
        let described = focus.map { "\($0.request) \($0.overlayShown ? "over" : "without") overlay" }.joined(separator: ", ")
        check("Pellicle takes focus only once the overlay is up", focus.first?.request == "activate" && focus.first?.overlayShown == true, described)
        let handBack = focus.first { $0.request == "hand back" }
        check("focus goes back before the overlay comes down", handBack?.overlayShown == true, described)
        check("the overlay is gone once selection returns", !NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible }, "")
    }

    /// The overlay's floating chrome and the crosshair through the mouse, in global top-left points, which draw over the frame.
    static func chromeRects(_ view: NSView, mouse: CGPoint) -> [CGRect] {
        let height = view.bounds.height
        let floating = view.subviews.filter { !$0.isHidden && $0.frame != view.bounds }.map { subview in
            CGRect(x: subview.frame.minX, y: height - subview.frame.maxY, width: subview.frame.width, height: subview.frame.height).insetBy(dx: -12, dy: -12)
        }
        let crosshair = [CGRect(x: 0, y: mouse.y - 3, width: view.bounds.width, height: 6), CGRect(x: mouse.x - 3, y: 0, width: 6, height: height)]
        return floating + crosshair
    }

    private static func shot(_ filter: SCContentFilter, size: CGSize) async -> CGImage? {
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(size.width * scale)
        configuration.height = Int(size.height * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    // MARK: Area selection

    /// Drives the real overlay with events handed straight to its view: draw, resize, move, nudge, ratio, typed size, confirm.
    private static func selection() async {
        let settings = SettingsStore.shared
        settings.confirmSelectionOnRelease = false
        settings.snapToWindowEdges = false
        settings.freezeScreen = true
        info("screen recording", Permissions.hasScreenRecording ? "granted" : "missing, freeze not tested")
        let task = Task { await AreaSelectionOverlay.select(purpose: .screenshot, activating: false) }
        guard let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first }),
              let overlay = AreaSelectionOverlay.active else {
            return check("overlay opens", false, "no overlay panel")
        }
        let view = panel.overlayView
        let top = panel.frame.maxY
        // Points below are global top-left, like every other rect in the app.
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
            let screenPoint = NSPoint(x: point.x, y: top - point.y)
            return NSEvent.mouseEvent(
                with: type, location: panel.convertPoint(fromScreen: screenPoint), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: clicks, pressure: 1
            )!
        }
        func drag(_ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            view.mouseDown(with: event(.leftMouseDown, from, flags))
            for step in 1...6 {
                let t = CGFloat(step) / 6
                view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), flags))
            }
            view.mouseUp(with: event(.leftMouseUp, to, flags))
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") {
            view.keyDown(with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            )!)
        }
        func current() -> CGRect? { overlay.selection.map(Displays.globalRect(fromAppKit:)) }
        func show(_ rect: CGRect?) -> String { rect.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none" }

        drag(CGPoint(x: 200, y: 200), CGPoint(x: 400.4, y: 320.6))
        check("drag draws a whole-point area", current() == CGRect(x: 200, y: 200, width: 200, height: 121), show(current()))
        check("release keeps adjusting", overlay.phase == .adjusting, "\(overlay.phase)")

        drag(CGPoint(x: 400, y: 260), CGPoint(x: 460, y: 300))
        check("right edge resizes width only", current() == CGRect(x: 200, y: 200, width: 260, height: 121), show(current()))

        drag(CGPoint(x: 460, y: 321), CGPoint(x: 500, y: 330), [.shift])
        if let rect = current() {
            check("shift on a corner keeps the ratio", abs(rect.width / rect.height - 260.0 / 121) < 0.02, show(rect))
        }

        let beforeMove = current()
        drag(CGPoint(x: 300, y: 260), CGPoint(x: 330, y: 250))
        check("dragging inside moves", current()?.size == beforeMove?.size && current()?.minX == (beforeMove?.minX ?? 0) + 30 && current()?.minY == (beforeMove?.minY ?? 0) - 10, show(current()))

        let beforeAxis = current()
        drag(CGPoint(x: 300, y: 260), CGPoint(x: 340, y: 268), [.shift])
        check("shift locks the move to one axis", current()?.minY == beforeAxis?.minY && current()?.minX == (beforeAxis?.minX ?? 0) + 40, show(current()))

        drag(CGPoint(x: 600, y: 500), CGPoint(x: 700, y: 560), [.option])
        check("option draws from the centre", current() == CGRect(x: 500, y: 440, width: 200, height: 120), show(current()))

        key(124)
        check("arrow nudges one point", current()?.minX == 501, show(current()))
        key(125, [.shift])
        check("shift-arrow nudges ten points", current()?.minY == 450, show(current()))
        key(124, [.option])
        check("option-arrow resizes", current()?.width == 201 && current()?.minX == 501, show(current()))

        overlay.setAspect(AspectRatio(width: 16, height: 9))
        if let rect = current() {
            check("ratio preset reshapes", abs(rect.width / rect.height - 16.0 / 9) < 0.02, show(rect))
        }
        overlay.commitSize(width: 640, height: nil)
        check("typed width follows the ratio", current()?.size == CGSize(width: 640, height: 360), show(current()))
        overlay.setAspect(nil)
        overlay.commitSize(width: 300, height: 200)
        check("typed size keeps the top-left corner", current()?.size == CGSize(width: 300, height: 200), show(current()))

        let clickInsideBefore = current()
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: 1, y: 1)))
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: 1, y: 1)))
        check("a click outside keeps the area", current() == clickInsideBefore, show(current()))

        let expected = current()
        key(36)
        let result = await task.value
        check("return confirms the area", result.map { $0.rect } == expected, show(result?.rect))
        if let frozen = result?.frozenCapture, let image = frozen.image, let expected {
            check("frozen capture matches the area", image.width == Int(expected.width * frozen.scale) && image.height == Int(expected.height * frozen.scale),
                  "\(image.width)x\(image.height) at \(frozen.scale)x")
        } else {
            info("frozen capture", Permissions.hasScreenRecording ? "missing" : "skipped without permission")
        }
        check("overlay closes", NSApp.windows.compactMap { $0 as? OverlayPanel }.allSatisfy { !$0.isVisible }, "")
    }

    // MARK: Editable documents

    private static func documents() async {
        let store = HistoryStore.shared
        let documents = EditableDocuments.shared
        let fileManager = FileManager.default
        let capture = Capture(kind: .image(pattern(width: 800, height: 600), scale: 2))
        store.add(capture)
        guard let record = await waitFor(5, { store.record(for: capture.id) }) else { return check("history record", false, "never appeared") }
        let documentURL = store.documentURL(for: record.id)
        let plainThumbnail = try? Data(contentsOf: store.thumbnailURL(for: record))
        let plainShare = store.fileForDragging(record)
        let expectedName = OutputService.shared.baseName(createdAt: record.createdAt)
        let storedBytes = (try? Data(contentsOf: store.fileURL(for: record)))?.count
        check("an unedited capture is shared under its filename, not its History id", plainShare.deletingPathExtension().lastPathComponent == expectedName,
              "\(plainShare.lastPathComponent) vs \(expectedName)")
        check("the shared file holds the stored image", (try? Data(contentsOf: plainShare))?.count == storedBytes && storedBytes != nil, "\(storedBytes ?? -1) bytes")
        check("sharing it again finds the same file", store.fileForDragging(record) == plainShare, "")

        func reopen() -> EditorWindowController? {
            guard let latest = store.record(for: record.id), let capture = store.capture(for: latest) else { return nil }
            return EditorWindowController.open(capture: capture, focus: false)
        }

        guard let first = reopen() else { return check("open from history", false, "") }
        first.model.document = EditorDemo.document(from: first.model.document)
        let saved = first.model.document
        let dragged = first.fileForDragging()
        let draggedSize = dragged.flatMap { ImageEncoder.load(contentsOf: $0) }.map { "\($0.image.width)x\($0.image.height)" }
        let renderSize = "\(Int(first.model.pixelSize.width))x\(Int(first.model.pixelSize.height))"
        check("drag out is the flattened image", draggedSize == renderSize, "\(draggedSize ?? "nil") vs \(renderSize)")
        let edited = await waitFor(3) { store.record(for: record.id)?.editedAt }
        check("history marks the capture annotated", edited != nil, "")
        check("annotations saved next to the capture", fileManager.fileExists(atPath: documentURL.path), documentURL.lastPathComponent)
        let annotatedThumbnail = try? Data(contentsOf: store.thumbnailURL(for: record))
        check("thumbnail shows the annotations", plainThumbnail != nil && annotatedThumbnail != nil && plainThumbnail != annotatedThumbnail, "")
        first.window?.close()

        documents.debugForgetSession()
        guard let reopened = reopen() else { return check("reopen from history", false, "") }
        let restored = reopened.model.document
        check("reopening restores every item", restored.items == saved.items, "\(restored.items.count) of \(saved.items.count)")
        check("reopening restores crop and background", restored.crop == saved.crop && restored.style == saved.style, "")
        check("reopened editor starts with no unsaved changes", !reopened.model.hasUnexportedChanges && reopened.window?.isDocumentEdited == false, "")
        check("opening the capture again brings the same window", reopen() === reopened, "")
        if let latest = store.record(for: record.id), let flattened = store.flattenedCapture(for: latest)?.image, let exported = reopened.model.exportImage() {
            check("history copy is the annotated image", flattened.width == exported.width && flattened.height == exported.height, "\(flattened.width)x\(flattened.height)")
        } else {
            check("history copy is the annotated image", false, "no render")
        }
        reopened.model.checkpoint()
        reopened.model.document.items.removeLast()
        reopened.model.undo()
        check("restored items undo like new ones", reopened.model.document.items == saved.items, "")

        let folder = fileManager.temporaryDirectory.appendingPathComponent("pellicle-documents-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        let package = folder.appendingPathComponent("Review.pellicle")
        check("save as Pellicle document", reopened.saveDocument(to: package), package.path)
        check("editor takes the document's name", reopened.model.name == "Review" && reopened.model.documentURL == package, reopened.model.name)
        let packedImage = ImageEncoder.load(contentsOf: package.appendingPathComponent("image.png"))
        check("document keeps the original pixels", packedImage.map { $0.image.width == 800 && $0.image.height == 600 && $0.scale == 2 } ?? false, "")
        reopened.window?.close()

        guard let fromFile = EditorWindowController.open(documentAt: package, focus: false) else { return check("open document", false, "") }
        check("document reopens with every item", fromFile.model.document.items == saved.items && fromFile.model.document.style == saved.style, "")
        check("document opens in one window", EditorWindowController.open(documentAt: package, focus: false) === fromFile, "")
        fromFile.model.document.items.removeAll { $0.kind == .text }
        fromFile.save()
        let resaved = try? PellicleDocumentPackage.read(from: package).document
        check("Save writes back to the document", resaved?.items.count == saved.items.count - 2, "\(resaved?.items.count ?? -1) items")
        fromFile.window?.close()

        if let base = capture.image, let picture = BeautifyImages.importImage(data: (try? ImageEncoder.encode(pattern(width: 64, height: 48), as: .png)) ?? Data()) {
            var pictured = saved
            pictured.style.enabled = true
            pictured.style.background = .image(picture)
            let shared = folder.appendingPathComponent("Shared.pellicle")
            try? documents.writePackage(pictured, baseImage: base, to: shared)
            let packed = try? PellicleDocumentPackage.read(from: shared)
            check("a picture background travels inside the document", packed?.background != nil, "")
            check("the document names no path on this Mac", packed?.document.style.background == .image(URL(string: PellicleDocumentPackage.backgroundName)!), "")
            if case .success(let opened) = documents.readPackage(at: shared), case .image(let kept) = opened.document.style.background {
                check("an opened picture is kept in Pellicle's folder", BeautifyBackdrop.isPicture(kept, inside: BeautifyImages.directory), kept.lastPathComponent)
            } else {
                check("an opened picture is kept in Pellicle's folder", false, "no picture")
            }
            var outside = pictured
            outside.style.background = .image(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.icns"))
            try? documents.writePackage(outside, baseImage: base, to: shared)
            let refused = try? PellicleDocumentPackage.read(from: shared)
            check("a picture from outside Pellicle's folder stays out", refused?.background == nil && refused?.document.style.background == BeautifyStyle().background, "")
        } else {
            check("a picture background travels inside the document", false, "couldn't keep a picture")
        }

        let missing = folder.appendingPathComponent("Missing.pellicle")
        try? fileManager.copyItem(at: package, to: missing)
        try? fileManager.removeItem(at: missing.appendingPathComponent("image.png"))
        check("document without its image is refused", EditorWindowController.open(documentAt: missing, focus: false) == nil, "")
        let newerPackage = folder.appendingPathComponent("Newer.pellicle")
        try? fileManager.copyItem(at: package, to: newerPackage)
        try? newerVersion(of: newerPackage.appendingPathComponent("document.json"))
        check("document from a newer build is refused", EditorWindowController.open(documentAt: newerPackage, focus: false) == nil, "")

        await pause(0.6)
        try? newerVersion(of: documentURL)
        let newerData = try? Data(contentsOf: documentURL)
        documents.debugForgetSession()
        guard let plain = reopen() else { return check("open with newer annotations", false, "") }
        check("newer annotations open the plain image", plain.model.document.isPlain, "")
        plain.model.document.items = [AnnotationItem(kind: .line, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 90, y: 90))]
        _ = plain.fileForDragging()
        await pause(0.6)
        check("newer annotations are left as they are", newerData != nil && (try? Data(contentsOf: documentURL)) == newerData, "")
        plain.window?.close()

        try? EditableDocument.encode(saved).write(to: documentURL, options: .atomic)
        documents.debugForgetSession()
        guard let clearing = reopen() else { return check("open to clear", false, "") }
        check("restored before clearing", clearing.model.document.items == saved.items, "")
        clearing.model.document.items = []
        clearing.model.document.crop = nil
        clearing.model.document.style.enabled = false
        _ = clearing.fileForDragging()
        let cleared = await waitFor(3) { store.record(for: record.id)?.editedAt == nil ? true : nil }
        check("clearing every annotation drops the saved copy", cleared == true && !fileManager.fileExists(atPath: documentURL.path), "")
        let revertedThumbnail = try? Data(contentsOf: store.thumbnailURL(for: record))
        check("thumbnail goes back to the plain capture", revertedThumbnail != nil && revertedThumbnail != annotatedThumbnail, "")
        clearing.window?.close()
    }

    // MARK: Integrity

    /// History file formats, the order of its writes, what the editors keep, and what closing or cancelling leaves behind.
    /// The Recent Captures submenu: a tile per capture that opens with a placeholder and takes its picture once it
    /// has loaded off the main thread, pictures at the screen's pixel size, a cached reopen, and the reveal and
    /// History items kept.
    private static func recentMenu() async {
        let store = HistoryStore.shared
        store.load()
        _ = await waitFor(5) { store.isLoaded ? true : nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-recent-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appendingPathComponent("clip.mp4")
        let gif = folder.appendingPathComponent("clip.gif")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 2, to: video)
            try await GIFConverter.convert(video: video, to: gif, fps: 10, maxWidth: 480) { _ in }
        } catch {
            check("synthetic media", false, error.localizedDescription)
            return
        }
        guard let wide = bands(width: 2880, height: 1800), let tall = bands(width: 1200, height: 9000) else {
            check("synthetic pictures", false, "couldn't draw")
            return
        }
        let now = Date()
        store.add(Capture(kind: .image(tall, scale: 2), createdAt: now.addingTimeInterval(-7200)))
        store.add(Capture(kind: .image(wide, scale: 2), createdAt: now.addingTimeInterval(-3600)))
        store.add(Capture(kind: .video(video, gifURL: nil), fileURL: video, createdAt: now.addingTimeInterval(-120)))
        store.add(Capture(kind: .video(video, gifURL: gif), fileURL: gif, createdAt: now))
        guard let records = await waitFor(15, { store.records.count >= 4 ? Array(store.records.prefix(4)) : nil }) else {
            check("history seeded", false, "\(store.records.count) records")
            return
        }

        let started = Date()
        let menu = StatusMenu()
        let items = menu.debugRecentItems()
        let coldMilliseconds = Date().timeIntervalSince(started) * 1000
        let rows = items.filter { $0.image != nil && !$0.isAlternate }
        let reveals = items.filter(\.isAlternate)
        let coldColours = rows.map { colourCount($0.image) }
        check("one row per capture", rows.count == 4, rows.map(\.title).joined(separator: ", "))
        check("rows name their kind", rows.map(\.title) == ["GIF", "Recording", "Screenshot", "Screenshot"], rows.map(\.title).joined(separator: ", "))
        check("screenshots show age and size", rows.count == 4 && rows[2].subtitle == "1 hr ago \u{00B7} 2880 \u{00D7} 1800", rows.count == 4 ? rows[2].subtitle ?? "nil" : "")
        check("recordings show their age", rows.first?.subtitle == "Just now", rows.first?.subtitle ?? "nil")
        check("every row has a 72 by 48 tile", !rows.isEmpty && rows.allSatisfy { $0.image?.size == RecentPreviews.tile }, rows.map { "\($0.image?.size ?? .zero)" }.joined(separator: ", "))
        check(
            "option reveals in Finder with the same tile",
            reveals.count == 4 && zip(rows, reveals).allSatisfy { $0.image === $1.image && $1.title == "Show in Finder" && $1.keyEquivalentModifierMask == .option },
            "\(reveals.count) alternates"
        )
        check("Open History ends the list", items.last?.title == "Open History\u{2026}" && items.dropLast().last?.isSeparatorItem == true, items.last?.title ?? "")
        check(
            "opening never waits for a picture",
            coldMilliseconds < 100 && records.allSatisfy { menu.debugPicture(for: $0) == nil },
            String(format: "menu built in %.1f ms, %d pictures ready", coldMilliseconds, records.filter { menu.debugPicture(for: $0) != nil }.count)
        )

        let loaded = await waitFor(5) { records.allSatisfy { menu.debugPicture(for: $0) != nil } ? true : nil }
        check("pictures load in the background", loaded != nil, "")
        // A placeholder is one fill, an edge and maybe a length badge; a picture brings many times its colours.
        let loadedColours = rows.map { colourCount($0.image) }
        check(
            "open rows swap their placeholder for the picture",
            loadedColours.count == 4 && zip(coldColours, loadedColours).allSatisfy { $0 * 2 < $1 },
            "colours " + zip(coldColours, loadedColours).map { "\($0)\u{2192}\($1)" }.joined(separator: ", ")
        )
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let sizes = records.map { record -> String in
            let picture = menu.debugPicture(for: record)
            return "\(picture?.width ?? 0)x\(picture?.height ?? 0)"
        }
        let expected = records.map { record -> String in
            let shown = PreviewTile.shownSize(pixelWidth: record.pixelWidth, pixelHeight: record.pixelHeight, tile: RecentPreviews.tile, aspects: RecentPreviews.aspects)
            return "\(Int(shown.width * scale))x\(Int(shown.height * scale))"
        }
        check("pictures match the screen's pixels", sizes == expected, sizes.joined(separator: ",") + " expected " + expected.joined(separator: ","))

        let reopened = Date()
        let warmRows = menu.debugRecentItems().filter { $0.image != nil && !$0.isAlternate }
        let warmMilliseconds = Date().timeIntervalSince(reopened) * 1000
        let warmColours = warmRows.map { colourCount($0.image) }
        check(
            "reopening shows pictures at once",
            warmColours.count == 4 && zip(coldColours, warmColours).allSatisfy { $0 * 2 < $1 },
            String(format: "%.1f ms, colours ", warmMilliseconds) + warmColours.map(String.init).joined(separator: ",")
        )
        try? FileManager.default.removeItem(at: folder)
    }

    /// Soft colour bands with fine stripes, so a placeholder and a picture are told apart by their colours.
    private static func bands(width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for row in stride(from: 0, to: height, by: 24) {
            let t = CGFloat(row) / CGFloat(height)
            context.setFillColor(CGColor(red: 0.2 + 0.6 * t, green: 0.5, blue: 0.9 - 0.6 * t, alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: width, height: 24))
        }
        context.setFillColor(CGColor(gray: 1, alpha: 0.6))
        for column in stride(from: 0, to: width, by: 40) {
            context.fill(CGRect(x: column, y: 0, width: 6, height: height))
        }
        return context.makeImage()
    }

    /// Distinct colours in the image drawn at 2x, counted on a grid.
    private static func colourCount(_ image: NSImage?) -> Int {
        guard let image, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return 0 }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        var colours = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let channels = [colour.redComponent, colour.greenComponent, colour.blueComponent, colour.alphaComponent].map { UInt32(($0 * 255).rounded()) }
                colours.insert(channels[0] << 24 | channels[1] << 16 | channels[2] << 8 | channels[3])
            }
        }
        return colours.count
    }

    private static func integrity() async {
        let steps: [(String, () async -> Void)] = [
            ("history scale", historyKeepsScale), ("history writes", historyWritesInOrder),
            ("editor save failure", editorSaveFailureKeepsWindow), ("editor windows", editorsOneWindowPerCapture),
            ("video editor windows", videoEditorOneWindowPerFile), ("closing a converting card", closingCardStopsGIF),
            ("recording card size", recordingCardSize), ("video export folders", videoExportLeavesNoFolders),
        ]
        for (name, step) in steps {
            let started = Date()
            await step()
            info(name, String(format: "%.1fs", Date().timeIntervalSince(started)))
        }
    }

    private static func historyKeepsScale() async {
        let settings = SettingsStore.shared
        let store = HistoryStore.shared
        let format = settings.imageFormat
        defer { settings.imageFormat = format }
        settings.imageFormat = .webp
        var capture = Capture(kind: .image(pattern(width: 400, height: 300), scale: 2))
        guard let saved = try? OutputService.shared.save(capture, to: FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-\(capture.id.uuidString).webp")) else {
            return check("save WebP", false, "")
        }
        defer { try? FileManager.default.removeItem(at: saved) }
        capture.fileURL = saved
        store.add(capture)
        guard let record = await waitFor(5, { store.record(for: capture.id) }) else { return check("history record", false, "never appeared") }
        check("history keeps its own PNG", record.fileName.hasSuffix(".png"), record.fileName)
        let reopened = store.capture(for: record)
        check("WebP capture reopens from History at 2x", reopened?.scale == 2, "scale \(reopened?.scale ?? 0)")
    }

    private static func historyWritesInOrder() async {
        let store = HistoryStore.shared
        let documents = EditableDocuments.shared
        let base = pattern(width: 400, height: 300)
        func seeded() async -> HistoryRecord? {
            let capture = Capture(kind: .image(base, scale: 2))
            store.add(capture)
            return await waitFor(5) { store.record(for: capture.id) }
        }
        func onDisk(_ id: UUID) -> [String: Any]? {
            (try? Data(contentsOf: store.directory.appendingPathComponent("\(id.uuidString).json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        let document = EditorDemo.document(from: AnnotationDocument(image: base, scale: 2))
        guard let data = try? EditableDocument.encode(document), let rendered = AnnotationRenderer.render(document, baseImage: base) else {
            return check("demo annotations", false, "")
        }

        guard let both = await seeded() else { return check("history record", false, "") }
        store.storeDocument(data, preview: rendered, for: both.id)
        store.debugStore(text: "needle", for: both.id)
        _ = await waitFor(3) { store.record(for: both.id)?.editedAt }
        await pause(0.8)
        let json = onDisk(both.id)
        check("annotations and recognised text both reach the record file", json?["editedAt"] != nil && json?["text"] as? String == "needle",
              "editedAt \(json?["editedAt"] != nil) text \(json?["text"] ?? "nil")")

        guard let doomed = await seeded() else { return check("history record", false, "") }
        store.storeDocument(data, preview: rendered, for: doomed.id)
        store.delete([doomed])
        await pause(0.8)
        let live = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path))?.filter { $0.hasPrefix(doomed.id.uuidString) } ?? ["unreadable"]
        check("a write queued before delete leaves nothing in History", live.isEmpty, "\(live)")
        store.restore([doomed])
        await pause(0.5)
        check("restore brings the record back", onDisk(doomed.id) != nil && store.record(for: doomed.id) != nil, "")

        guard let kept = await seeded() else { return check("history record", false, "") }
        let original = Capture(id: kept.id, kind: .image(base, scale: 2), createdAt: kept.createdAt)
        documents.save(document, rendered: rendered, baseImage: base, for: original)
        _ = await waitFor(3) { store.record(for: kept.id)?.editedAt }
        await pause(0.3)
        check("images leave memory once History has the annotations", !documents.debugKeepsImages(for: kept.id), "")
        let closedCard = Capture(id: kept.id, kind: .image(rendered, scale: 2), createdAt: kept.createdAt)
        let restored = documents.restoration(for: closedCard)
        check("a closed card reopens on the original with its annotations",
              restored.map { $0.document.items == document.items && $0.baseImage.width == base.width && $0.baseImage.height == base.height } ?? false,
              restored.map { "\($0.document.items.count) items on \($0.baseImage.width)x\($0.baseImage.height)" } ?? "nil")
        let unsaved = Capture(kind: .image(base, scale: 2))
        documents.save(document, rendered: rendered, baseImage: base, for: unsaved)
        check("a capture History doesn't keep stays editable", documents.restoration(for: unsaved)?.document.items == document.items, "")
    }

    private static func editorSaveFailureKeepsWindow() async {
        let settings = SettingsStore.shared
        let folder = settings.saveFolder
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-blocker-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        defer {
            settings.saveFolder = folder
            try? FileManager.default.removeItem(at: blocker)
        }
        guard let editor = EditorWindowController.open(capture: Capture(kind: .image(pattern(width: 400, height: 300), scale: 2)), focus: false) else {
            return check("open editor", false, "")
        }
        editor.model.document = EditorDemo.document(from: editor.model.document)
        settings.saveFolder = blocker.appendingPathComponent("Shots", isDirectory: true)
        editor.closeSheetEnded(.alertFirstButtonReturn)
        check("a failed Save keeps the window open", editor.window?.isVisible == true, "")
        check("and its changes still count as unsaved", editor.model.hasUnexportedChanges, "")
        editor.closeSheetEnded(.alertThirdButtonReturn)
        check("Don't Save closes", editor.window?.isVisible == false, "")
    }

    private static func editorsOneWindowPerCapture() async {
        let capture = Capture(kind: .image(pattern(width: 400, height: 300), scale: 2))
        guard let editor = EditorWindowController.open(capture: capture, focus: false) else { return check("open editor", false, "") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-integrity-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = editor.saveDocument(to: folder.appendingPathComponent("Kept.pellicle"))
        let again = EditorWindowController.open(capture: capture, focus: false)
        check("a capture saved as a document still opens in its one window", again === editor, "")
        if let again, again !== editor { again.window?.close() }
        editor.window?.close()
    }

    private static func videoEditorOneWindowPerFile() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Twice \(Int(Date().timeIntervalSince1970)).mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 2, to: video)
        } catch {
            return check("synthetic video", false, error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: video) }
        let first = Task { await VideoEditorWindowController.open(url: video, focus: false) }
        let second = Task { await VideoEditorWindowController.open(url: video, focus: false) }
        let a = await first.value, b = await second.value
        let windows = NSApp.windows.filter { ($0.windowController as? VideoEditorWindowController)?.model.url == video && $0.isVisible }
        check("opening a recording twice at once gives one editor", a != nil && a === b && windows.count == 1, "windows \(windows.count)")
        windows.forEach { $0.close() }
    }

    private static func closingCardStopsGIF() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Close test \(Int(Date().timeIntervalSince1970)).mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 8, to: video)
        } catch {
            return check("synthetic video", false, error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: video) }
        let controller = QuickAccessController.shared
        controller.show(Capture(kind: .video(video, gifURL: nil)))
        guard let panel = await waitFor(5, { controller.debugPanels.first { $0.capture.mediaURL == video } }) else {
            return check("card shown", false, "")
        }
        panel.onConvertToGIF?()
        let started = await waitFor(3) { panel.isConverting ? true : nil } ?? false
        check("conversion starts", started, "")
        panel.dismiss(animated: false)
        let stopped = await waitFor(15) { controller.debugConversionCount == 0 ? true : nil } ?? false
        let gif = video.deletingPathExtension().appendingPathExtension("gif")
        let leftover = FileManager.default.fileExists(atPath: gif.path)
        check("closing the card stops its GIF and removes the file", stopped && !leftover, "stopped \(stopped) file left \(leftover)")
        try? FileManager.default.removeItem(at: gif)
        check("no GIF ready message", !HUD.debugMessages.contains("GIF ready"), "\(HUD.debugMessages)")
    }

    private static func recordingCardSize() async {
        let controller = QuickAccessController.shared
        let size = SettingsStore.shared.quickAccessSize
        for scale in [1.0, 2.0] {
            let video = RecordingController.recordingsDirectory.appendingPathComponent("Card \(Int(scale))x \(Int(Date().timeIntervalSince1970)).mp4")
            do {
                try await DebugRecording.makeSyntheticVideo(seconds: 1, to: video, size: CGSize(width: 400, height: 300))
            } catch {
                return check("synthetic video", false, error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: video) }
            let area = CGRect(x: 100, y: 100, width: 400 / scale, height: 300 / scale)
            controller.show(Capture(kind: .video(video, gifURL: nil), sourceRect: area))
            let expected = QuickAccessLayout.cardSize(for: area.size, size: size)
            let panel = await waitFor(5) { controller.debugPanels.first { $0.capture.mediaURL == video && $0.isVisible } }
            check("a \(Int(scale))x recording's card matches its area", panel?.cardSize == expected,
                  "\(panel.map { NSStringFromSize($0.cardSize) } ?? "no card") expected \(NSStringFromSize(expected))")
            panel?.dismiss(animated: false)
        }
    }

    private static func videoExportLeavesNoFolders() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Export test \(Int(Date().timeIntervalSince1970)).mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 6, to: video)
        } catch {
            return check("synthetic video", false, error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: video) }
        let exports = OutputService.shared.cacheDirectory.appendingPathComponent("Exports", isDirectory: true)
        func folders() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: exports.path)) ?? [] }
        let before = Set(folders())
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else { return check("open video editor", false, "") }
        let model = editor.model
        model.format = .mp4
        model.setTrimEnd(model.duration / 2)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-export-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        model.export(.saveAs(out))
        _ = await waitFor(1) { model.isExporting ? true : nil }
        _ = await waitFor(30) { model.isExporting ? nil : true }
        check("export written", FileManager.default.fileExists(atPath: out.path), out.lastPathComponent)
        check("a saved export leaves no cache folder", Set(folders()).subtracting(before).isEmpty, "\(Set(folders()).subtracting(before))")

        model.export(.save)
        _ = await waitFor(1) { model.isExporting ? true : nil }
        await pause(0.1)
        model.cancelExport()
        _ = await waitFor(10) { model.isExporting ? nil : true }
        check("a cancelled export leaves no cache folder", Set(folders()).subtracting(before).isEmpty, "\(Set(folders()).subtracting(before))")
        editor.window?.close()
    }

    private static func newerVersion(of url: URL) throws {
        var saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        saved["version"] = EditableDocument.currentVersion + 1
        try JSONSerialization.data(withJSONObject: saved).write(to: url, options: .atomic)
    }

    // MARK: Annotate tools

    /// An image with lines of dark text on white and an optional grey panel, at two pixels per point; returns the
    /// line boxes in points.
    private static func textImage(lines: [String], size: CGSize = CGSize(width: 800, height: 500), fontSize: CGFloat = 22, panel: CGRect? = nil) -> (image: CGImage, lines: [CGRect]) {
        let scale: CGFloat = 2
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let panel {
            context.setFillColor(CGColor(gray: 0.86, alpha: 1))
            context.fill(CGRect(x: panel.minX * scale, y: CGFloat(height) - panel.maxY * scale, width: panel.width * scale, height: panel.height * scale))
        }
        let font = AnnotationRenderer.textFont(size: fontSize * scale, weight: .regular)
        var boxes: [CGRect] = []
        for (index, text) in lines.enumerated() {
            let top = 60 + CGFloat(index) * fontSize * 1.6
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black.cgColor]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
            let baseline = top + fontSize * 0.8
            context.textPosition = CGPoint(x: 40 * scale, y: CGFloat(height) - baseline * scale)
            CTLineDraw(line, context)
            boxes.append(CGRect(x: 40, y: top, width: lineWidth / scale, height: fontSize))
        }
        return (context.makeImage()!, boxes)
    }

    private static func openEditor(with image: CGImage) async -> EditorWindowController? {
        let capture = Capture(kind: .image(image, scale: 2))
        guard let editor = EditorWindowController.open(capture: capture, focus: false), let window = editor.window else { return nil }
        let visible = NSScreen.screens[0].visibleFrame
        window.setFrame(NSRect(x: visible.maxX - 300, y: visible.minY + 300 - 760, width: 1100, height: 760), display: true)
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        await pause(0.4)
        return editor
    }

    private static func annotateTools() async {
        let panel = CGRect(x: 520, y: 60, width: 240, height: 380)
        let source = textImage(lines: ["Highlight this sentence please", "A second line of words", "And a third"], panel: panel)
        guard let editor = await openEditor(with: source.image) else {
            check("open editor", false, "")
            return
        }
        let model = editor.model
        await model.debugFinishAnalysis()
        let found = model.textLines ?? []
        check("text lines found", found.count >= 3, "\(found.count): " + found.map { NSStringFromRect($0) }.joined(separator: " "))
        let edges = model.imageEdges ?? ImageEdges()
        check("panel edges found", edges.vertical.contains { abs($0 - 520) <= 1 } && edges.vertical.contains { abs($0 - 760) <= 1 }
              && edges.horizontal.contains { abs($0 - 60) <= 1 } && edges.horizontal.contains { abs($0 - 440) <= 1 },
              "x \(edges.vertical.prefix(12)) y \(edges.horizontal.prefix(12))")

        // A quarter turn carries the found edges and lines round with the picture.
        model.turn(.rotateRight)
        let turnedEdges = model.imageEdges ?? ImageEdges()
        let height = model.document.size.height
        check("edges turn with the picture", turnedEdges.horizontal.contains { abs($0 - 520) <= 1 } && turnedEdges.vertical.contains { abs($0 - (height - 60)) <= 1 },
              "x \(turnedEdges.vertical.prefix(8)) y \(turnedEdges.horizontal.prefix(8))")
        let turnedLine = model.textLines?.first { $0.height > $0.width }
        check("text lines turn with the picture", turnedLine != nil, turnedLine.map(NSStringFromRect) ?? "none")
        model.undo()

        // Smart highlighter: a rough level stroke over the first line takes its height and centre.
        let target = source.lines[0]
        let detected = found.min { abs($0.midY - target.midY) < abs($1.midY - target.midY) } ?? target
        reset(editor)
        model.tool = .highlighter
        model.fitsHighlighterToText = true
        drag(editor, from: CGPoint(x: target.minX + 6, y: target.midY + 5), to: CGPoint(x: target.maxX - 4, y: target.midY + 4))
        if let item = model.document.items.first, let band = item.bandHeight, let y = item.points.first?.y {
            check("highlighter fits the line", abs(y - detected.midY) < 1 && band > target.height * 0.8 && band < target.height * 2,
                  "band \(String(format: "%.1f", band)) y \(String(format: "%.1f", y)) line \(NSStringFromRect(detected))")
        } else {
            check("highlighter fits the line", false, "no band: \(model.document.items.map(\.bandHeight))")
        }
        reset(editor)
        model.tool = .highlighter
        model.fitsHighlighterToText = false
        drag(editor, from: CGPoint(x: target.minX + 6, y: target.midY + 5), to: CGPoint(x: target.maxX - 4, y: target.midY + 4))
        check("fit to text off leaves the band alone", model.document.items.first.map { $0.bandHeight == nil } ?? false, "")
        model.fitsHighlighterToText = true

        // Secure pixelate and blur: a seed of their own, stable, and unlike the smooth filter.
        for tool in [EditorTool.pixelate, .blur] {
            reset(editor)
            model.tool = tool
            model.setFilterMode(.secure)
            drag(editor, from: CGPoint(x: 30, y: 50), to: CGPoint(x: 360, y: 140))
            guard let item = model.document.items.first, let first = model.exportImage(), let second = model.exportImage() else {
                check("\(tool.rawValue) secure", false, "no item")
                continue
            }
            let secureMode = item.filterMode == .secure && item.noiseSeed != nil
            model.selectedID = item.id
            model.setFilterMode(.smooth)
            let smooth = model.exportImage().map(Bitmap.init)
            let box = CGRect(x: 60, y: 100, width: 660, height: 180)
            let differs = smooth.map { Bitmap(first).changed(from: $0, in: box) } ?? 0
            check("\(tool.rawValue) secure", secureMode && Bitmap(first).bytes == Bitmap(second).bytes && differs > 0.3 && model.document.items.first?.filterMode == .smooth,
                  "secure \(secureMode) differs from smooth \(String(format: "%.2f", differs))")
        }
        model.setFilterMode(.secure)

        // Seven text styles, each drawn differently, on the grey panel so a white outline shows.
        var renders: [AnnotationItem.TextStyle: [UInt8]] = [:]
        for style in AnnotationItem.TextStyle.allCases {
            reset(editor)
            var document = model.document
            document.items = [AnnotationItem(kind: .text, start: CGPoint(x: 560, y: 300), color: PaletteColor.presets[4].color, text: "Style", fontSize: 34, textStyle: style)]
            model.document = document
            renders[style] = model.exportImage().map { Bitmap($0).bytes }
        }
        let styles = AnnotationItem.TextStyle.allCases
        var same: [String] = []
        for (index, a) in styles.enumerated() {
            for b in styles.dropFirst(index + 1) where renders[a] == renders[b] { same.append("\(a.rawValue)=\(b.rawValue)") }
        }
        check("seven text styles render apart", renders.count == 7 && same.isEmpty, "\(renders.count) styles, same: \(same)")

        // Crop edges snap to the panel, and Command drags freely.
        reset(editor)
        model.tool = .crop
        await pause(0.2)
        editor.canvas.debugDragCrop(from: CGPoint(x: 800, y: 250), to: CGPoint(x: 763, y: 250))
        let snapped = editor.canvas.debugCrop
        editor.canvas.debugEndCropDrag(at: CGPoint(x: 763, y: 250))
        check("crop edge snaps to the panel", snapped.draft.map { abs($0.maxX - 760) < 0.6 } == true && snapped.snapX.map { abs($0 - 760) < 0.6 } == true,
              "draft \(snapped.draft.map(NSStringFromRect) ?? "nil") guide \(snapped.snapX.map { "\($0)" } ?? "nil")")
        check("guide clears on release", editor.canvas.debugCrop.snapX == nil, "")
        let edge = editor.canvas.debugCrop.draft?.maxX ?? 760
        editor.canvas.debugDragCrop(from: CGPoint(x: edge, y: 250), to: CGPoint(x: 703, y: 250), free: true)
        let free = editor.canvas.debugCrop
        editor.canvas.debugEndCropDrag(at: CGPoint(x: 703, y: 250))
        check("command drags the crop freely", free.draft.map { abs($0.maxX - 703) < 0.6 } == true && free.snapX == nil,
              free.draft.map(NSStringFromRect) ?? "nil")
        editor.canvas.cancelCrop()

        // Resize: the export comes out at the picked size, and undo brings it back.
        reset(editor)
        let base = model.framedPixelSize
        model.setOutputScale(ImageResize.scale(percent: 50))
        let half = model.exportImage()
        let capture = model.exportCapture()
        let expected = CGSize(width: (base.width / 2).rounded(), height: (base.height / 2).rounded())
        check("resize halves the export", half.map { CGSize(width: $0.width, height: $0.height) == expected } == true && model.pixelSize == expected,
              "\(half.map { "\($0.width)x\($0.height)" } ?? "nil") from \(base)")
        check("half-size Retina exports at 1x", capture?.scale == 1, "\(capture?.scale ?? 0)")
        model.setOutputScale(ImageResize.scale(width: 1000, base: base, current: model.document.outputScale, keepsAspect: true))
        check("typed width keeps the aspect", model.pixelSize.width == 1000 && abs(model.pixelSize.height - (base.height * 1000 / base.width).rounded()) < 1, "\(model.pixelSize)")
        model.undo()
        model.undo()
        check("undo restores the size", model.document.isNativeSize && model.pixelSize == base, "\(model.pixelSize)")
        check("symbols exist", NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil) != nil
              && NSImage(systemSymbolName: "arrow.up.and.down.text.horizontal", accessibilityDescription: nil) != nil, "")
        editor.window?.close()
    }

    // MARK: Capture text

    private static func captureText() async {
        let paragraph = textImage(lines: ["The quick brown fox jumps", "over the lazy dog and keeps", "running"], size: CGSize(width: 600, height: 260), fontSize: 26)
        func read(_ lineBreaks: ReadingOrder.LineBreaks) -> TextRecognizer.Outcome? {
            do {
                return try TextRecognizer.run(on: paragraph.image, lineBreaks: lineBreaks)
            } catch {
                info("text recognition error", error.localizedDescription)
                return nil
            }
        }
        let keep = read(.keep)
        let join = read(.join)
        if case .text(let kept) = keep, case .text(let joined) = join {
            check("keep shows three lines", kept.split(separator: "\n").count == 3, kept.replacingOccurrences(of: "\n", with: "⏎"))
            check("join runs them into one", !joined.contains("\n") && joined.lowercased().contains("jumps over") && joined.lowercased().contains("keeps running"), joined)
        } else {
            check("recognised the paragraph", false, "\(String(describing: keep)) \(String(describing: join))")
        }

        let controller = TextCaptureController.shared
        let original = (controller.pasteboard, controller.openURL)
        let board = NSPasteboard(name: NSPasteboard.Name("pellicle.selftest.\(UUID().uuidString)"))
        var opened: [URL] = []
        controller.pasteboard = board
        controller.openURL = { opened.append($0) }
        defer {
            controller.pasteboard = original.0
            controller.openURL = original.1
            board.releaseGlobally()
        }
        let settings = SettingsStore.shared
        settings.textCaptureDetectsLinks = true
        settings.playSound = true
        let plays = OutputService.shared.textCaptureSoundPlays

        controller.deliver(.text("See https://example.com/docs for more"), announce: true)
        let types = board.types ?? []
        check("links paste as rich text", types.contains(.rtf) && board.string(forType: .string) == "See https://example.com/docs for more" && !types.contains(.URL),
              types.map(\.rawValue).joined(separator: ","))
        check("text with a link says so", HUD.debugMessages.last == "Copied text with a link", HUD.debugMessages.last ?? "")
        check("text capture sound plays", OutputService.shared.textCaptureSoundPlays == plays + 1, "")

        controller.deliver(.text("https://example.com/pricing"), announce: false)
        check("a lone link copies as a URL", board.string(forType: .URL) == "https://example.com/pricing", board.types?.map(\.rawValue).joined(separator: ",") ?? "")
        check("a lone link offers Open", HUD.debugMessages.last == "Copied link", HUD.debugMessages.last ?? "")
        HUD.debugPerformAction()
        check("Open opens the link", opened == [URL(string: "https://example.com/pricing")!], opened.map(\.absoluteString).joined(separator: " "))
        check("only announced captures play", OutputService.shared.textCaptureSoundPlays == plays + 1, "")

        settings.textCaptureDetectsLinks = false
        controller.deliver(.text("See https://example.com/docs"), announce: false)
        check("detect links off copies plain text", !(board.types ?? []).contains(.rtf) && HUD.debugMessages.last == "Copied text", HUD.debugMessages.last ?? "")
        settings.textCaptureDetectsLinks = true

        let wav = TextCaptureSound.wav()
        check("text capture sound", wav.prefix(4) == Data("RIFF".utf8) && abs(OutputService.shared.debugTextCaptureSoundDuration - TextCaptureSound.duration) < 0.02,
              String(format: "%.2fs, %d bytes", OutputService.shared.debugTextCaptureSoundDuration, wav.count))
        check("second shortcut", Hotkeys.bindings.contains { $0.name == .captureTextWithoutLineBreaks && $0.title == "Capture Text Without Line Breaks" }, "")
    }

}

// MARK: Capture overlay extras

private extension Capture {
    var freshCopy: Capture {
        var copy = self
        copy.isFresh = true
        return copy
    }
}

extension DebugSelfTest {
    /// Snapping, Shift skipping the preset, menus and popovers, the notch crop, desktop widgets, the pointer and
    /// self-timer lengths. `fixture` is the PID of a helper app showing a fake menu and a popover; without it those checks are skipped.
    static func captureExtras(fixture: pid_t?, out: URL?) async {
        let settings = SettingsStore.shared
        settings.confirmSelectionOnRelease = false
        settings.freezeScreen = false
        settings.snapToWindowEdges = true
        settings.beautifyAutoApply = .never

        func open(_ purpose: SelectionPurpose = .screenshot) async -> (Task<AreaSelection?, Never>, OverlayPanel, AreaSelectionOverlay)? {
            let task = Task { await AreaSelectionOverlay.select(purpose: purpose, activating: false) }
            guard let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }),
                  let overlay = AreaSelectionOverlay.active else {
                check("overlay opens", false, "no overlay panel")
                task.cancel()
                return nil
            }
            return (task, panel, overlay)
        }
        func event(_ panel: OverlayPanel, _ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: panel.convertPoint(fromScreen: NSPoint(x: point.x, y: panel.frame.maxY - point.y)), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )!
        }
        /// Presses at `from`, drags to `to` and reports the guides in use just before letting go.
        @discardableResult
        func drag(_ panel: OverlayPanel, _ overlay: AreaSelectionOverlay, _ from: CGPoint, _ to: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> Int {
            let view = panel.overlayView
            view.mouseDown(with: event(panel, .leftMouseDown, from, flags))
            for step in 1...6 {
                let t = CGFloat(step) / 6
                view.mouseDragged(with: event(panel, .leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), flags))
            }
            let guides = overlay.activeGuides.count
            view.mouseUp(with: event(panel, .leftMouseUp, to, flags))
            return guides
        }
        func key(_ panel: OverlayPanel, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            panel.overlayView.keyDown(with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: code == 36 ? "\r" : "", charactersIgnoringModifiers: code == 36 ? "\r" : "",
                isARepeat: false, keyCode: code
            )!)
        }
        func shiftDown(_ panel: OverlayPanel, _ flags: NSEvent.ModifierFlags) {
            panel.overlayView.flagsChanged(with: NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56
            )!)
        }
        func current(_ overlay: AreaSelectionOverlay) -> CGRect? { overlay.selection.map(Displays.globalRect(fromAppKit:)) }
        func show(_ rect: CGRect?) -> String { rect.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none" }

        // Snapping, against one window at a known place rather than whatever is on screen. Each case gets its own
        // overlay, since a press on the last area's corner would resize it rather than draw afresh.
        let window = CGRect(x: 300, y: 200, width: 400, height: 300)
        let unsnapped = CGRect(x: 304, y: 203, width: 393, height: 303)
        func scenario(_ body: (OverlayPanel, AreaSelectionOverlay) -> Void) async {
            guard let (task, panel, overlay) = await open() else { return }
            overlay.debugSnap(to: [window])
            body(panel, overlay)
            key(panel, 53)
            _ = await task.value
            await pause(0.25)
        }
        await scenario { panel, overlay in
            let guides = drag(panel, overlay, CGPoint(x: 304, y: 203), CGPoint(x: 697, y: 506))
            check("a drawn area snaps both corners onto the window", current(overlay) == window, show(current(overlay)))
            check("two guides show while snapped", guides == 2, "\(guides)")
            check("the guides go once the drag ends", overlay.activeGuides.isEmpty, "\(overlay.activeGuides.count)")
        }
        await scenario { panel, overlay in
            let free = drag(panel, overlay, CGPoint(x: 304, y: 203), CGPoint(x: 697, y: 506), [.command])
            check("control: Command draws without snapping", current(overlay) == unsnapped && free == 0, show(current(overlay)))
            drag(panel, overlay, CGPoint(x: 697, y: 350), CGPoint(x: 703, y: 352))
            check("dragging the right edge snaps it", current(overlay)?.maxX == 700 && current(overlay)?.minX == 304, show(current(overlay)))
        }
        await scenario { panel, overlay in
            drag(panel, overlay, CGPoint(x: 304, y: 203), CGPoint(x: 697, y: 506), [.command])
            drag(panel, overlay, CGPoint(x: 450, y: 350), CGPoint(x: 452, y: 345))
            let moved = current(overlay)
            check("a moved area lines up its nearest sides", moved?.maxX == 700 && moved?.maxY == 500 && moved?.size == unsnapped.size, show(moved))
        }
        await scenario { panel, overlay in
            let square = drag(panel, overlay, CGPoint(x: 304, y: 203), CGPoint(x: 697, y: 560), [.shift])
            check("a square isn't pulled out of shape", current(overlay).map { $0.width == $0.height && $0.width != 400 } == true && square == 0, show(current(overlay)))
        }
        settings.snapToWindowEdges = false
        await scenario { panel, overlay in
            drag(panel, overlay, CGPoint(x: 304, y: 203), CGPoint(x: 697, y: 506))
            check("control: snapping off in Settings draws freely", current(overlay) == unsnapped, show(current(overlay)))
        }
        settings.snapToWindowEdges = true

        // Shift leaves the default preset off.
        if settings.beautifyPresets.defaultPreset == nil, let first = settings.beautifyPresets.presets.first {
            settings.beautifyPresets.setDefault(first.id)
        }
        settings.beautifyAutoApply = .all
        if let (task, panel, overlay) = await open() {
            check("the hint offers Shift", overlay.offersPresetSkip, "")
            drag(panel, overlay, CGPoint(x: 300, y: 200), CGPoint(x: 500, y: 350))
            shiftDown(panel, [.shift])
            check("Shift changes the button", overlay.confirmTitle == "Capture Without Preset", overlay.confirmTitle)
            key(panel, 36, [.shift])
            let result = await task.value
            check("Return with Shift skips the preset", result?.skipsPreset == true, "\(String(describing: result?.skipsPreset))")
            await pause(0.3)
        }
        if let (task, panel, overlay) = await open() {
            drag(panel, overlay, CGPoint(x: 300, y: 200), CGPoint(x: 500, y: 350))
            key(panel, 36)
            let result = await task.value
            check("control: Return alone keeps the preset", result?.skipsPreset == false, "\(String(describing: result?.skipsPreset))")
            await pause(0.3)
        }
        settings.confirmSelectionOnRelease = true
        if let (task, panel, overlay) = await open() {
            drag(panel, overlay, CGPoint(x: 300, y: 200), CGPoint(x: 500, y: 350), [.shift])
            let result = await task.value
            check("letting go of a Shift square keeps the preset", result?.skipsPreset == false && result.map { $0.rect.width == $0.rect.height } == true, show(result?.rect))
            await pause(0.3)
        }
        settings.confirmSelectionOnRelease = false
        let swatch = solidImage(width: 80, height: 60, gray: 0.5)
        var plain = AreaSelection(rect: CGRect(x: 0, y: 0, width: 40, height: 30), screen: NSScreen.screens[0])
        plain.frozenCapture = Capture(kind: .image(swatch, scale: 2), sourceRect: plain.rect)
        var skipping = plain
        skipping.skipsPreset = true
        settings.beautifyAutoApplyOutside = true
        if let kept = await AppCoordinator.shared.debugStill(plain), let skipped = await AppCoordinator.shared.debugStill(skipping) {
            let styled = AppCoordinator.shared.fresh(kept), unstyled = AppCoordinator.shared.fresh(skipped)
            check("control: a capture taken without Shift gets the preset", styled.unstyled != nil && settings.autoBeautifyStyle(for: kept.freshCopy) != nil, "")
            check("a capture taken with Shift stays plain, in copies and the editor", unstyled.unstyled == nil && settings.autoBeautifyStyle(for: skipped.freshCopy) == nil, "")
        } else {
            check("stills from a selection", false, "no capture")
        }
        settings.beautifyAutoApplyOutside = false
        settings.beautifyAutoApply = .never
        if let (task, panel, overlay) = await open() {
            check("with no preset in use, Shift isn't offered", !overlay.offersPresetSkip, "")
            key(panel, 53)
            _ = await task.value
            await pause(0.3)
        }

        await captureMenus(fixture: fixture)
        await notchCrop()
        await desktopWidgets()
        pointer(out: out)

        // Self-timer lengths.
        settings.selfTimerSeconds = 150
        check("a typed length past 99 is held at 99", SelfTimer.clamped(settings.selfTimerSeconds) == 99, "")
        settings.selfTimerSeconds = 42
        settings.allInOneMode = .area
        settings.allInOneTimer = 0
        let aio = Task { await AreaSelectionOverlay.selectAllInOne(activating: false) }
        if let panel = await waitFor(3, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }), let overlay = AreaSelectionOverlay.active {
            var seen: [Int] = []
            for _ in 0..<5 {
                overlay.cycleTimer()
                seen.append(overlay.timer)
            }
            check("the timer button steps through the Settings length", seen == [3, 5, 10, 42, 0], "\(seen)")
            overlay.cycleTimer(); overlay.cycleTimer(); overlay.cycleTimer(); overlay.cycleTimer()
            check("the button reads the custom length", overlay.confirmTitle == "Capture in 42s", overlay.confirmTitle)
            key(panel, 53)
            _ = await aio.value
        } else {
            check("All-In-One opens", false, "")
        }
        let menu = StatusMenu().describe()
        check("the menu lists the Settings length and Other Length", menu.contains("42 Seconds") && menu.contains("Other Length"),
              menu.split(separator: "\n").filter { $0.contains("Second") || $0.contains("Other") }.joined(separator: " | "))
    }

    private static func solidImage(width: Int, height: Int, gray: CGFloat, band: Int = 0, bandGray: CGFloat = 0) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: bandGray, green: bandGray, blue: bandGray, alpha: 1)
        context.fill(CGRect(x: 0, y: height - band, width: width, height: band))
        return context.makeImage()!
    }

    /// Share of pixels that differ by more than a little between two images of the same size.
    private static func changedShare(_ a: CGImage, _ b: CGImage) -> Double {
        let width = a.width, height = a.height
        func pixels(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
                context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return bytes
        }
        let one = pixels(a), two = pixels(b)
        var changed = 0
        for index in stride(from: 0, to: one.count, by: 4) where (0..<3).contains(where: { abs(Int(one[index + $0]) - Int(two[index + $0])) > 16 }) {
            changed += 1
        }
        return Double(changed) / Double(max(width * height, 1))
    }

    private static func captureMenus(fixture: pid_t?) async {
        guard let fixture else { return info("menus", "skipped: no fixture PID") }
        let settings = SettingsStore.shared
        let all = WindowPicker.windowsOnScreen(includingMenus: true).filter { $0.pid == fixture }
        let menus = all.filter { $0.kind == .menu }
        check("the fixture's windows are listed", all.count == 3, all.map { "\($0.kind) \(Int($0.frame.width))x\(Int($0.frame.height)) '\($0.title)'" }.joined(separator: ", "))
        guard let menu = menus.first, let popover = all.first(where: { $0.kind == .window && $0.title.isEmpty }) else {
            return check("a menu and a popover", false, "menus \(menus.count)")
        }
        check("the menu counts as a menu", menus.count == 1 && menu.frame.size == CGSize(width: 180, height: 140), "\(menu.frame)")
        check("control: menus stay out of the list unless asked for", !WindowPicker.windowsOnScreen().contains { $0.id == menu.id }, "")
        let transient = WindowPicker.transient(in: all, frontmost: fixture).map(\.id)
        check("the menu and the popover are taken early, the titled window isn't", Set(transient) == [menu.id, popover.id], "\(transient.count) of \(all.count)")
        check("control: a popover of an app in the background isn't", WindowPicker.transient(in: all, frontmost: nil).map(\.id) == [menu.id], "")

        guard Permissions.hasScreenRecording else { return info("menu capture", "skipped without screen recording") }
        settings.freezeScreen = true
        AreaSelectionOverlay.debugFrontmostPID = fixture
        defer { AreaSelectionOverlay.debugFrontmostPID = nil }
        let task = Task { await AreaSelectionOverlay.select(purpose: .window, activating: false) }
        guard let panel = await waitFor(4, { NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }),
              let overlay = AreaSelectionOverlay.active else {
            task.cancel()
            return check("window overlay opens", false, "")
        }
        check("window capture freezes the screen", overlay.isFrozen, "")
        let early = overlay.debugTransientCaptures
        let scale = panel.screen?.backingScaleFactor ?? 2
        check("the menu was captured as the overlay opened", early[menu.id]?.image.map { abs(CGFloat($0.width) - menu.frame.width * scale) <= 2 * scale } == true,
              early.map { "\($0.key): \($0.value.image?.width ?? 0)x\($0.value.image?.height ?? 0)" }.joined(separator: ", "))
        check("so was the popover", early[popover.id] != nil, "")
        let center = Displays.globalPoint(fromAppKit: NSPoint(x: menu.frame.midX, y: menu.frame.midY))
        let move = NSEvent.mouseEvent(
            with: .mouseMoved, location: panel.convertPoint(fromScreen: NSPoint(x: menu.frame.midX, y: menu.frame.midY)), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        )!
        panel.overlayView.mouseMoved(with: move)
        check("hovering the menu highlights it", overlay.hoveredWindow?.id == menu.id, "hovered \(overlay.hoveredWindow.map { "\($0.id) \($0.kind)" } ?? "none") at \(center)")
        overlay.confirm()
        let result = await task.value
        check("clicking it hands back the early capture", result?.windowID == menu.id && result?.windowCapture != nil, "\(String(describing: result?.windowID))")
        guard let result else { return }

        let gone = await waitFor(15) { CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID).map { ($0 as? [[String: Any]] ?? []).allSatisfy { $0[kCGWindowOwnerPID as String] as? pid_t != fixture } } == true ? true : nil }
        check("the fixture's menu has closed", gone == true, "")
        do {
            _ = try await CaptureService.shared.captureWindow(menu.id)
            check("control: the closed menu can't be captured live", false, "it still could")
        } catch {
            check("control: the closed menu can't be captured live", true, error.localizedDescription)
        }
        let delivered = await AppCoordinator.shared.debugStill(result)
        check("the menu is still delivered after it closed", delivered?.isWindow == true && delivered?.image?.width == result.windowCapture?.image?.width, "\(delivered?.image?.width ?? 0) px wide")
        var stale = result
        stale.windowCapture = nil
        let fallback = await AppCoordinator.shared.debugStill(stale)
        check("a closed window falls back to the frozen frame", fallback?.isWindow == true && fallback?.image != nil && fallback?.image?.width == result.frozenCapture?.image?.width,
              "\(fallback?.image?.width ?? 0) vs \(result.frozenCapture?.image?.width ?? 0)")
        settings.freezeScreen = false
    }

    private static func notchCrop() async {
        let settings = SettingsStore.shared
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { return info("notch", "no display with a notch") }
        let inset = screen.safeAreaInsets.top, scale = screen.backingScaleFactor
        let width = Int(screen.frame.width * scale), height = Int(screen.frame.height * scale), band = Int((inset * scale).rounded())
        let source = Displays.globalRect(fromAppKit: screen.frame)
        let fullScreenApp = Capture(kind: .image(solidImage(width: width, height: height, gray: 0.6, band: band, bandGray: 0), scale: scale), sourceRect: source)
        let cropped = CaptureService.shared.croppingNotch(fullScreenApp, on: screen)
        check("the black band beside the notch is cropped", cropped.image?.height == height - band && cropped.sourceRect?.minY == source.minY + inset,
              "\(cropped.image?.height ?? 0) of \(height) rows, band \(band)")
        let menuBar = Capture(kind: .image(solidImage(width: width, height: height, gray: 0.6, band: band, bandGray: 0.9), scale: scale), sourceRect: source)
        check("control: the menu bar is kept", CaptureService.shared.croppingNotch(menuBar, on: screen).image?.height == height, "")
        settings.cropNotch = false
        check("control: the setting off keeps the band", CaptureService.shared.croppingNotch(fullScreenApp, on: screen).image?.height == height, "")
        settings.cropNotch = true
        guard Permissions.hasScreenRecording, let live = try? await CaptureService.shared.captureDisplay(screen) else { return }
        let kept = CaptureService.shared.croppingNotch(live, on: screen)
        info("this display now", kept.image?.height == live.image?.height ? "menu bar on show, kept whole" : "full-screen app, band cropped")
    }

    private static func desktopWidgets() async {
        let settings = SettingsStore.shared
        guard Permissions.hasScreenRecording, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return info("widgets", "skipped without screen recording")
        }
        let widgets = content.windows.filter { $0.owningApplication?.bundleIdentifier == "com.apple.notificationcenterui" && $0.windowLayer < 0 && $0.frame.width >= 40 }
        guard let widget = widgets.first, let display = content.displays.first(where: { $0.frame.intersects(widget.frame) }) else {
            return info("widgets", "no desktop widget on screen")
        }
        func shot() async -> CGImage? {
            let filter = CaptureService.shared.displayFilter(display, content: content)
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = widget.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            configuration.width = Int(widget.frame.width * 2)
            configuration.height = Int(widget.frame.height * 2)
            configuration.showsCursor = false
            return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
        let center = widget.owningApplication?.processID ?? 0
        settings.hideDesktopIcons = true
        let hiding = CaptureService.shared.desktopExclusion(content)
        settings.hideDesktopIcons = false
        let showing = CaptureService.shared.desktopExclusion(content)
        let finderWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == "com.apple.finder" && $0.windowLayer >= 0 }.map(\.windowID)
        check("control: with the desktop shown nothing is left out", showing.apps.isEmpty && showing.keptWindows.isEmpty, "\(showing.apps.count) apps")
        check("hiding the desktop leaves out the widget's app and doesn't add the widget back", hiding.apps.contains(center) && !hiding.keptWindows.contains(widget.windowID),
              "\(hiding.apps.count) apps left out, \(hiding.keptWindows.count) windows kept, \(widgets.count) widgets")
        check("Finder windows stay in", Set(finderWindows).isSubset(of: hiding.keptWindows), "\(finderWindows.count) Finder windows")
        if #available(macOS 15.2, *) {
            settings.hideDesktopIcons = true
            let kept = CaptureService.shared.displayFilter(display, content: content).includedWindows.map(\.windowID)
            settings.hideDesktopIcons = false
            check("the built filter keeps no widget", !widgets.contains { kept.contains($0.windowID) } && !kept.isEmpty, "\(kept.count) windows kept")
        }
        settings.hideDesktopIcons = false
        let shown = await shot(), again = await shot()
        settings.hideDesktopIcons = true
        let hidden = await shot()
        settings.hideDesktopIcons = false
        guard let shown, let again, let hidden else { return check("widget shots", false, "capture failed") }
        let control = changedShare(shown, again), change = changedShare(shown, hidden)
        check("control: two shots with the desktop shown match", control < 0.01, String(format: "%.3f changed", control))
        let covered = !CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], CGWindowID(widget.windowID)).map { ($0 as? [[String: Any]] ?? []).filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.isEmpty }!
        if change > 0.05 {
            check("hiding the desktop takes the widget out", true, String(format: "%.0f%% of the widget's area changed", change * 100))
        } else {
            info("hiding the desktop takes the widget out", String(format: "%.3f changed; windows over it: %@", change, covered ? "yes" : "no"))
        }
    }

    private static func pointer(out: URL?) {
        guard let pointer = CursorSnapshot.current() else { return check("the system pointer can be read", false, "") }
        check("the system pointer can be read", pointer.size.width > 0 && pointer.image.width > 0, "\(pointer.size) hot spot \(pointer.hotSpot)")
        let base = solidImage(width: 400, height: 300, gray: 0.55)
        let around = CGRect(x: pointer.location.x - 50, y: pointer.location.y - 40, width: 200, height: 150)
        let drawn = Capture(kind: .image(base, scale: 2), sourceRect: around).drawingPointer(pointer)
        guard let image = drawn.image else { return }
        check("the pointer is drawn in where it was", changedShare(base, image) > 0.001, String(format: "%.2f%% changed", changedShare(base, image) * 100))
        let elsewhere = Capture(kind: .image(base, scale: 2), sourceRect: around.offsetBy(dx: 5000, dy: 0)).drawingPointer(pointer)
        check("control: a capture away from the pointer is untouched", elsewhere.image === base, "")
        var window = Capture(kind: .image(base, scale: 2), sourceRect: around)
        window.isWindow = true
        check("window captures leave it out", window.drawingPointer(pointer).image === base, "")
        if let out, let data = try? ImageEncoder.encode(image, as: .png, scale: 2) {
            try? data.write(to: out.deletingLastPathComponent().appendingPathComponent("pointer.png"), options: .atomic)
        }
    }
}

extension DebugSelfTest {
    /// Quick Access corners, display choice, hide and show, Save All, the newest dot, the card menu, 1x scaling and
    /// restoring several; pins' border, drag button and following their capture, including a pin from the editor.
    fileprivate static func quickAccessAndPins() async {
        let settings = SettingsStore.shared
        let saves = QuietMode.directory("Saves") ?? FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-qao-pins")
        try? FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        settings.saveFolder = saves
        settings.quickAccessSize = .small
        settings.quickAccessAutoClose = 0
        settings.quickAccessDisplay = .pointer
        let controller = QuickAccessController.shared
        let padding = QuickAccessPanel.shadowPadding
        let margin = Design.Space.lg
        func card(_ panel: QuickAccessPanel) -> NSRect { panel.frame.insetBy(dx: padding, dy: padding) }
        func shot(_ width: Int, _ height: Int, scale: CGFloat = 2) -> Capture {
            Capture(kind: .image(pattern(width: width, height: height), scale: scale))
        }
        func clear() async {
            controller.debugPanels.forEach { $0.dismiss(animated: false) }
            await pause(0.2)
        }
        func run(_ panel: QuickAccessPanel, _ title: String) -> Bool {
            guard let item = panel.debugMenuItem(title), let action = item.action else { return false }
            return NSApp.sendAction(action, to: item.target, from: item)
        }

        for corner in QuickAccessCorner.allCases {
            settings.quickAccessCorner = corner
            controller.show(shot(640, 400))
            controller.show(shot(400, 640))
            await pause(0.8)
            let panels = controller.debugPanels
            guard panels.count == 2, let visible = panels[0].screen?.visibleFrame else {
                check("\(corner.rawValue): two cards", false, "\(panels.count)")
                await clear()
                continue
            }
            let oldest = card(panels[0])
            let newest = card(panels[1])
            let horizontal = corner.isLeft ? abs(oldest.minX - (visible.minX + margin)) < 0.5 : abs(oldest.maxX - (visible.maxX - margin)) < 0.5
            let vertical = corner.isTop ? abs(oldest.maxY - (visible.maxY - margin)) < 0.5 : abs(oldest.minY - (visible.minY + margin)) < 0.5
            check("\(corner.rawValue): oldest card in the corner", horizontal && vertical, "card \(NSStringFromRect(oldest)) visible \(NSStringFromRect(visible))")
            let away = corner.isTop ? newest.maxY < oldest.minY : newest.minY > oldest.maxY
            check("\(corner.rawValue): newer card stacks away from it", away, "newest \(NSStringFromRect(newest))")
            check("\(corner.rawValue): both inside the visible frame", visible.contains(oldest) && visible.contains(newest), "")
            check("\(corner.rawValue): dot on the newest only", panels[1].debugIsNewest && !panels[0].debugIsNewest, "")
            await clear()
        }
        settings.quickAccessCorner = .bottomLeft

        controller.show(shot(640, 400))
        await pause(0.5)
        guard let single = controller.debugPanels.first else { return check("single card", false, "none") }
        check("one card wears no dot", !single.debugIsNewest, "")
        let singleMenu = single.debugMenuTitles
        info("card menu", singleMenu.joined(separator: " | "))
        check("menu has Copy Text and Scale Down to 1x", singleMenu.contains("Copy Text") && singleMenu.contains("Scale Down to 1x"), "")
        check("one card offers Hide, not Save All", singleMenu.contains("Hide") && !singleMenu.contains("Save All"), "")
        let originalID = single.capture.id
        let cardSize = single.cardSize
        check("scale down runs", run(single, "Scale Down to 1x"), "")
        let scaled = single.capture
        check("scaled to one pixel per point", scaled.scale == 1 && scaled.image?.width == 320 && scaled.image?.height == 200,
              "scale \(scaled.scale) \(scaled.image?.width ?? 0)x\(scaled.image?.height ?? 0)")
        check("scaled card keeps its size", single.cardSize == cardSize, "\(single.cardSize)")
        check("scaled image is a capture of its own", scaled.id != originalID && scaled.fileURL == nil, "")
        check("a 1x card has no Scale Down", !single.debugMenuTitles.contains("Scale Down to 1x"), "")
        controller.show(shot(400, 300, scale: 1))
        await pause(0.5)
        let stackedMenu = controller.debugPanels.last?.debugMenuTitles ?? []
        check("two cards offer Save All and Hide All", stackedMenu.contains("Save All") && stackedMenu.contains("Hide All"), stackedMenu.joined(separator: " | "))

        controller.toggleHidden()
        await pause(0.3)
        check("hide takes every card off screen", controller.isHidden && controller.debugPanels.allSatisfy { !$0.isVisible && $0.isConcealed },
              "hidden \(controller.isHidden) visible \(controller.debugPanels.filter(\.isVisible).count)")
        check("hidden cards stay in the stack", controller.count == 2, "\(controller.count)")
        controller.show(shot(500, 320))
        await pause(0.7)
        check("a new capture brings them back", !controller.isHidden && controller.debugPanels.allSatisfy { $0.isVisible && !$0.isConcealed } && controller.count == 3,
              "visible \(controller.debugPanels.filter(\.isVisible).count) of \(controller.count)")

        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? [])
        let toSave = controller.debugPanels
        controller.saveAll()
        let urls = toSave.compactMap { $0.capture.fileURL }
        check("save all writes every card", urls.count == 3 && urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, urls.map(\.lastPathComponent).joined(separator: ", "))
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? [])
        check("three new files in the folder", after.subtracting(before).count == 3, "\(after.subtracting(before).count)")
        let closed = await waitFor(3) { controller.count == 0 ? true : nil } ?? false
        check("save all closes the cards", closed, "\(controller.count) left")
        await clear()

        let restored = (0..<7).map { shot(320 + $0 * 20, 240) }
        let shown = controller.show(newestFirst: restored)
        await pause(1.4)
        check("restoring seven shows the newest five", shown == 5 && controller.count == 5, "shown \(shown) count \(controller.count)")
        check("newest restored lands on top", controller.debugPanels.last?.capture.id == restored[0].id && controller.debugPanels.first?.capture.id == restored[4].id, "")
        await clear()

        settings.quickAccessDisplay = .main
        controller.show(shot(400, 300))
        await pause(0.5)
        check("main display preference", controller.debugPanels.first?.screen == NSScreen.screens.first, controller.debugPanels.first?.screen?.localizedName ?? "nil")
        await clear()
        if let last = NSScreen.screens.last, let id = last.persistentID {
            settings.quickAccessDisplay = .display(id)
            controller.show(shot(400, 300))
            await pause(0.5)
            check("chosen display preference", controller.debugPanels.first?.screen == last, last.localizedName)
            await clear()
        }
        settings.quickAccessDisplay = .pointer

        await pinChecks()
    }

    private static func pinChecks() async {
        let settings = SettingsStore.shared
        let pins = PinController.shared
        let pinned = Capture(kind: .image(pattern(width: 400, height: 300), scale: 2))
        pins.pin(capture: pinned, sendToBack: true)
        await pause(0.3)
        guard let window = pins.debugWindows.last, let layer = window.contentView?.layer else { return check("pin window", false, "none") }
        check("pin border on by default", layer.borderWidth > 0, "\(layer.borderWidth)")
        settings.pinShowsBorder = false
        pins.refreshBorders()
        check("border turns off", layer.borderWidth == 0, "\(layer.borderWidth)")
        settings.pinShowsBorder = true
        pins.refreshBorders()
        check("border turns back on", layer.borderWidth > 0, "\(layer.borderWidth)")
        let menuEvent = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let border = window.contentView?.menu(for: menuEvent)?.items.first { $0.title == "Show Border" }
        check("pin menu toggles the border", border?.state == .on, "")

        pins.applyDebug(scale: nil, opacity: nil, locked: false, hover: true, label: false)
        await pause(0.4)
        func tips(_ view: NSView) -> [String] { [view.toolTip].compactMap { $0 } + view.subviews.flatMap(tips) }
        let bar = window.childWindows?.flatMap { $0.contentView.map(tips) ?? [] } ?? []
        info("pin bar", bar.joined(separator: " | "))
        check("pin bar has the drag button", bar.contains { $0.hasPrefix("Drag to Another App") }, "")

        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        pins.updatePins(for: pinned.id, image: pattern(width: 200, height: 360), scale: 2)
        check("pin takes the edited image's size", window.frame.size == NSSize(width: 100, height: 180), NSStringFromSize(window.frame.size))
        check("pin keeps its top-left corner", NSPoint(x: window.frame.minX, y: window.frame.maxY) == topLeft, NSStringFromRect(window.frame))
        pins.updatePins(for: UUID(), image: pattern(width: 40, height: 40), scale: 2)
        check("other captures leave it alone", window.frame.size == NSSize(width: 100, height: 180), "")

        let source = Capture(kind: .image(pattern(width: 600, height: 400), scale: 2))
        guard let editor = EditorWindowController.open(capture: source, focus: false) else { return check("editor", false, "") }
        editor.pinImage()
        await pause(0.3)
        func editorPins() -> [NSPanel] { pins.debugWindows.filter { pins.debugCapture(of: $0)?.id == source.id } }
        check("editor pins its image", editorPins().count == 1 && editorPins().first?.frame.size == NSSize(width: 300, height: 200),
              editorPins().map { NSStringFromSize($0.frame.size) }.joined(separator: ", "))
        editor.model.document.crop = CGRect(x: 0, y: 0, width: 150, height: 100)
        let followed = await waitFor(2) { editorPins().first?.frame.size == NSSize(width: 150, height: 100) ? true : nil } ?? false
        check("pin follows a crop in the editor", followed, editorPins().map { NSStringFromSize($0.frame.size) }.joined(separator: ", "))
        editor.pinImage()
        await pause(0.2)
        check("pinning again updates the same pin", editorPins().count == 1, "\(editorPins().count)")
        editor.model.document.crop = CGRect(x: 0, y: 0, width: 200, height: 120)
        _ = await waitFor(2) { editorPins().first?.frame.size == NSSize(width: 200, height: 120) ? true : nil }
        editor.window?.close()
        await pause(0.3)
        check("closing without saving puts back the last pinned image", editorPins().first?.frame.size == NSSize(width: 150, height: 100),
              editorPins().map { NSStringFromSize($0.frame.size) }.joined(separator: ", "))
        pins.closeAll()
        await pause(0.4)
    }
}
#endif
