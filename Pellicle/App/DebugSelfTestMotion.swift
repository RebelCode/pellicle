#if DEBUG
import AppKit
import ApplicationServices
import AVFoundation
import MotionTrack

/// Suite `motion`: the cursor log, drawing the cursor into a finished recording, automatic and hand-made zooms,
/// MP4 and GIF export with both, the zoom lane's clicks and drags, and recordings that have no cursor track.
extension DebugSelfTest {
    private static let motionSeconds = 4.0
    private static let motionSize = CGSize(width: 1280, height: 800)

    static func motion() async {
        cursorLogMapsOntoTheRecording()
        mouseMonitorsNeedNoAccess()
        guard let video = await bakedRecording() else { return }
        await editorOnBakedRecording(video)
        await recordingWithoutTrack()
        await damagedSidecarsFallBack()
        await liveRecordingLogsTheCursor()
    }

    // MARK: Cursor log

    private static func cursorLogMapsOntoTheRecording() {
        let area = CGRect(x: 100, y: 100, width: 400, height: 300)
        let recorder = CursorRecorder(globalArea: area, fps: 60)
        let screen = recorder.area
        var step = 0
        recorder.location = {
            let fraction = Double(step) / 60
            return NSPoint(x: screen.minX + screen.width * fraction, y: screen.maxY - screen.height / 2)
        }
        recorder.currentShape = { nil }
        for index in 0...60 {
            step = index
            recorder.sample(at: 100 + Double(index) / 60)
        }
        recorder.click(hostTime: 100.5)
        // A pause from 100.25 to 100.5 cuts a quarter second out of the recording.
        let track = recorder.track(cursorShown: true) { host in
            host < 100 ? nil : host < 100.25 ? host - 100 : host < 100.5 ? nil : host - 100.25
        }
        check("cursor log keeps recorded samples", track.times.count == 46, "\(track.times.count) of 61 samples, 15 fall in the pause")
        check("cursor log normalises to the area", abs((track.xs.last ?? 0) - 1) < 0.001 && abs((track.ys.first ?? 0) - 0.5) < 0.001,
              "last x \(track.xs.last ?? -1), first y \(track.ys.first ?? -1)")
        check("cursor log places clicks on the recording", track.clicks.count == 1 && abs((track.clicks.first?.time ?? -1) - 0.25) < 0.001,
              "clicks \(track.clicks.map(\.time))")
    }

    /// The pointer position and mouse-down monitors are the only inputs; neither may need Input Monitoring or Accessibility.
    private static func mouseMonitorsNeedNoAccess() {
        let listenBefore = CGPreflightListenEventAccess(), trustedBefore = AXIsProcessTrusted()
        let recorder = CursorRecorder(globalArea: cornerRect(width: 200, height: 150), fps: 30)
        recorder.start()
        let monitors = recorder.debugMonitorCount
        recorder.stop()
        let listenAfter = CGPreflightListenEventAccess(), trustedAfter = AXIsProcessTrusted()
        check("mouse monitors install without access", monitors == 2, "\(monitors) monitors (global and local)")
        check("access unchanged by the monitors", listenBefore == listenAfter && trustedBefore == trustedAfter,
              "Input Monitoring \(listenBefore)→\(listenAfter), Accessibility \(trustedBefore)→\(trustedAfter)")
        info("motion monitor window", "\(Date().timeIntervalSince1970)")
    }

    // MARK: Drawing the cursor in

    private static func bakedRecording() async -> URL? {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Motion Self-Test.mp4")
        try? FileManager.default.removeItem(at: MotionSidecar.folder(for: video))
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: motionSeconds, to: video, size: motionSize, audio: true, scene: true, pointer: false)
        } catch {
            check("synthetic recording", false, "\(error)")
            return nil
        }
        let clean = await motionFrame(video, at: 1)
        let track = DebugRecording.sceneTrack(seconds: motionSeconds, size: motionSize)
        let started = Date()
        await MotionSidecar.attach(track, to: video, drawing: CursorStyle(), codec: .h264, frameRate: 30)
        let elapsed = Date().timeIntervalSince(started)
        guard let contents = MotionSidecar.load(for: video), let original = contents.clean else {
            check("cursor drawn into the recording", false, "no sidecar with an original beside \(video.lastPathComponent)")
            return nil
        }
        info("drawing the cursor in", String(format: "%.2fs for %.0fs at %.0fx%.0f, %.1fx real time", elapsed, motionSeconds, motionSize.width, motionSize.height, motionSeconds / elapsed))
        check("sidecar keeps the track", contents.track == track, "\(contents.track?.times.count ?? 0) samples, \(contents.track?.clicks.count ?? 0) clicks")
        check("sidecar keeps the drawn style", contents.baked == CursorStyle(), "\(String(describing: contents.baked))")
        let durations = (await assetDuration(video), await assetDuration(original))
        check("drawn recording keeps its length", abs(durations.0 - durations.1) < 0.05, String(format: "%.3fs vs %.3fs", durations.0, durations.1))
        let audio = (try? await AVURLAsset(url: video).loadTracks(withMediaType: .audio).count) ?? 0
        check("drawn recording keeps its audio", audio == 1, "\(audio) audio tracks")

        guard let clean, let baked = await motionFrame(video, at: 1) else {
            check("frames to compare", false, "")
            return nil
        }
        let width = Int(motionSize.width), height = Int(motionSize.height)
        let point = DebugRecording.sceneCursor(progress: CGFloat(1 / motionSeconds), size: motionSize)
        let tip = CGPoint(x: point.x * motionSize.width, y: point.y * motionSize.height)
        let arrow = CGRect(x: tip.x, y: tip.y + 6, width: 18, height: 26)
        let around = CGRect(x: tip.x - 24, y: tip.y - 24, width: 90, height: 110)
        let a = pixels(clean, width: width, height: height), b = pixels(baked, width: width, height: height)
        let inside = meanDifference(a, b, width: width, region: arrow, inside: true)
        let outside = meanDifference(a, b, width: width, region: around, inside: false)
        // Control: the same box half a frame away has no cursor in it.
        let elsewhere = meanDifference(a, b, width: width, region: arrow.offsetBy(dx: motionSize.width / 2 * (tip.x < motionSize.width / 2 ? 1 : -1), dy: 0), inside: true)
        check("cursor drawn where the pointer was", inside > 30 && elsewhere < 4, String(format: "difference %.1f at the pointer, %.1f in the control box", inside, elsewhere))
        check("nothing else changes", outside < 2.5, String(format: "mean difference %.2f outside the cursor", outside))
        return video
    }

    // MARK: Editor

    private static func editorOnBakedRecording(_ video: URL) async {
        SettingsStore.shared.videoAutoZoom = true
        SettingsStore.shared.videoZoomDepth = 2
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else {
            return check("open the editor on a drawn recording", false, "")
        }
        defer { editor.window?.close() }
        let model = editor.model
        check("editor plays the cursor-free original", model.sourceURL == MotionSidecar.folder(for: video).appendingPathComponent("clean.mp4"),
              model.sourceURL.lastPathComponent)
        check("editor starts with the drawn cursor", model.cursorStyle == model.bakedStyle && model.cursorStyle.isVisible, "\(model.cursorStyle)")
        let clickTime = Double(DebugRecording.sceneClick) * motionSeconds
        let auto = model.zooms
        check("zooms in on the click", auto.count == 1 && auto[0].isAuto && auto[0].contains(clickTime) && auto[0].start < clickTime - 0.5,
              auto.map { String(format: "%.2f–%.2f %.2f×", $0.start, $0.end, $0.depth) }.joined(separator: ", "))
        let peak = model.motion?.zoom(at: clickTime).scale ?? 0
        let before = model.motion?.zoom(at: 0.5).scale ?? 0
        check("zoom eases in to its depth", abs(peak - 2) < 0.001 && abs(before - 1) < 0.001, String(format: "%.2f× at the click, %.2f× before", peak, before))

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-motion-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: out) }

        model.setAutoZoom(false)
        check("turning auto zoom off removes its zooms", model.zooms.isEmpty, "\(model.zooms.count) zooms")
        let untouched = out.appendingPathComponent("untouched.mp4")
        let handedOver = await model.debugExport(to: untouched)
        check("unchanged drawn recording exports as itself", handedOver && fileSize(untouched) == fileSize(video), "\(fileSize(untouched)) vs \(fileSize(video)) bytes")

        model.setAutoZoom(true)
        var hidden = model.cursorStyle
        hidden.isVisible = false
        model.setCursorStyle(hidden)
        let zoomed = out.appendingPathComponent("zoomed.mp4")
        let exported = await model.debugExport(to: zoomed)
        let sampleTime = 2.6
        let crop = model.motion?.zoom(at: sampleTime).cropRect ?? .zero
        guard exported, let actual = await motionFrame(zoomed, at: sampleTime), let source = await motionFrame(model.sourceURL, at: sampleTime) else {
            return check("export with zoom", false, "export \(exported)")
        }
        let width = Int(motionSize.width), height = Int(motionSize.height)
        let actualPixels = pixels(actual, width: width, height: height)
        let expected = meanDifference(actualPixels, pixels(source, width: width, height: height, crop: crop), width: width, region: nil, inside: false)
        let unzoomed = meanDifference(actualPixels, pixels(source, width: width, height: height), width: width, region: nil, inside: false)
        check("MP4 export applies the zoom", expected < 6 && unzoomed > 15,
              String(format: "difference %.1f from the zoomed original, %.1f from the unzoomed one (crop %.2f,%.2f %.2f)", expected, unzoomed, crop.minX, crop.minY, crop.width))

        hidden.isVisible = true
        model.setCursorStyle(hidden)
        let both = out.appendingPathComponent("zoomed-cursor.mp4")
        if await model.debugExport(to: both), let withCursor = await motionFrame(both, at: sampleTime) {
            let point = DebugRecording.sceneCursor(progress: CGFloat(sampleTime / motionSeconds), size: motionSize)
            let tip = CGPoint(x: (point.x - crop.minX) / crop.width * motionSize.width, y: (point.y - crop.minY) / crop.height * motionSize.height)
            let arrow = CGRect(x: tip.x, y: tip.y + 12, width: 30, height: 44)
            let difference = meanDifference(actualPixels, pixels(withCursor, width: width, height: height), width: width, region: arrow, inside: true)
            check("MP4 export draws the cursor inside the zoom, twice the size", difference > 30, String(format: "difference %.1f at the zoomed pointer", difference))
        } else {
            check("MP4 export draws the cursor inside the zoom, twice the size", false, "export failed")
        }

        model.format = .gif
        model.gifFPS = 10
        model.gifWidth = 640
        let gif = out.appendingPathComponent("zoomed.gif")
        if await model.debugExport(to: gif), let image = gifFrame(gif, index: 26) {
            let small = pixels(image, width: 640, height: 400)
            let zoomedGIF = meanDifference(small, pixels(source, width: 640, height: 400, crop: crop), width: 640, region: nil, inside: false)
            let flatGIF = meanDifference(small, pixels(source, width: 640, height: 400), width: 640, region: nil, inside: false)
            check("GIF export applies the zoom", zoomedGIF < 10 && flatGIF > 15, String(format: "difference %.1f zoomed, %.1f unzoomed", zoomedGIF, flatGIF))
        } else {
            check("GIF export applies the zoom", false, "no GIF frame")
        }
        model.format = .mp4
        await laneEditing(editor)
    }

    private static func laneEditing(_ editor: VideoEditorWindowController) async {
        let model = editor.model, lane = editor.zoomLane
        model.setAutoZoom(false)
        try? await Task.sleep(for: .milliseconds(300))
        guard lane.bounds.width > 100 else { return check("zoom lane laid out", false, "\(lane.bounds)") }
        func send(_ type: NSEvent.EventType, at time: Double) {
            let point = lane.convert(lane.debugPoint(at: time), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: lane.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch type {
            case .leftMouseDown: lane.mouseDown(with: event)
            case .leftMouseDragged: lane.mouseDragged(with: event)
            default: lane.mouseUp(with: event)
            }
        }
        send(.leftMouseDown, at: 1)
        send(.leftMouseUp, at: 1)
        let added = model.zooms.first
        check("clicking the lane adds a zoom there", model.zooms.count == 1 && added?.start == 0 && added?.end == 2.5 && model.selectedZoomID == added?.id,
              model.zooms.map { String(format: "%.2f–%.2f", $0.start, $0.end) }.joined())
        send(.leftMouseDown, at: 1)
        send(.leftMouseDragged, at: 1.4)
        send(.leftMouseDragged, at: 1.8)
        send(.leftMouseUp, at: 1.8)
        let moved = model.zooms.first
        check("dragging a zoom moves it", abs((moved?.start ?? 0) - 0.8) < 0.03 && abs((moved?.length ?? 0) - 2.5) < 0.001,
              String(format: "%.2f–%.2f", moved?.start ?? -1, moved?.end ?? -1))
        let end = moved?.end ?? 0
        send(.leftMouseDown, at: end)
        send(.leftMouseDragged, at: end + 0.5)
        send(.leftMouseUp, at: end + 0.5)
        let resized = model.zooms.first
        check("dragging an end resizes it", abs((resized?.end ?? 0) - 3.8) < 0.03 && abs((resized?.start ?? 0) - 0.8) < 0.03,
              String(format: "%.2f–%.2f", resized?.start ?? -1, resized?.end ?? -1))
        model.undo()
        let undone = model.zooms.first
        model.undo()
        check("undo steps back through zoom drags", abs((undone?.end ?? 0) - 3.3) < 0.03 && model.zooms.first?.start == 0,
              String(format: "%.2f–%.2f then %.2f", undone?.start ?? -1, undone?.end ?? -1, model.zooms.first?.start ?? -1))
        model.redo()
        model.redo()

        let menuPoint = lane.convert(lane.debugPoint(at: 2), to: nil)
        if let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: menuPoint, modifierFlags: [], timestamp: 0, windowNumber: lane.window?.windowNumber ?? 0,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
           let menu = lane.menu(for: rightClick), let index = menu.items.firstIndex(where: { $0.title == "3×" }) {
            menu.performActionForItem(at: index)
            check("the zoom menu sets the depth", model.zooms.first?.depth == 3, "\(menu.items.map(\.title))")
        } else {
            check("the zoom menu sets the depth", false, "no menu")
        }

        func key(_ characters: String, _ code: UInt16) {
            guard let window = editor.window, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            window.sendEvent(event)
        }
        key("\u{7F}", 51)
        check("Delete removes the selected zoom", model.zooms.isEmpty, "\(model.zooms.count) zooms")
        model.seek(to: 3)
        key("z", 6)
        check("Z adds a zoom at the playhead", model.zooms.count == 1 && model.zooms.first.map { $0.contains(3) } == true,
              model.zooms.map { String(format: "%.2f–%.2f", $0.start, $0.end) }.joined())
    }

    // MARK: Recordings from before

    private static func recordingWithoutTrack() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Motion Self-Test Plain.mp4")
        try? FileManager.default.removeItem(at: MotionSidecar.folder(for: video))
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 3, to: video, size: CGSize(width: 960, height: 600), audio: true, scene: true)
        } catch {
            return check("plain synthetic recording", false, "\(error)")
        }
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else { return check("open a recording with no track", false, "") }
        defer { editor.window?.close() }
        let model = editor.model
        check("a recording with no track opens as before", model.track == nil && model.zooms.isEmpty && model.motion == nil && model.sourceURL == video,
              "track \(model.track != nil), zooms \(model.zooms.count), source \(model.sourceURL.lastPathComponent)")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-plain-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let same = out.appendingPathComponent("same.mp4")
        let handed = await model.debugExport(to: same)
        check("unchanged plain recording exports as itself", handed && fileSize(same) == fileSize(video), "\(fileSize(same)) vs \(fileSize(video)) bytes")
        model.setTrimStart(0.5)
        model.setTrimEnd(2.5)
        let trimmed = out.appendingPathComponent("trimmed.mp4")
        let trimOK = await model.debugExport(to: trimmed)
        let length = await assetDuration(trimmed)
        check("plain recording still trims", trimOK && abs(length - 2) < 0.1, String(format: "%.2fs", length))
        model.addZoom(at: 1.5)
        let zoomed = out.appendingPathComponent("zoomed.mp4")
        let zoomOK = await model.debugExport(to: zoomed)
        let zoomedLength = await assetDuration(zoomed)
        check("a zoom added by hand exports on a plain recording", zoomOK && abs(zoomedLength - 2) < 0.1 && model.motion != nil, String(format: "%.2fs", zoomedLength))
        model.format = .gif
        let gif = out.appendingPathComponent("plain.gif")
        let gifOK = await model.debugExport(to: gif)
        let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
        check("plain recording still exports a GIF", gifOK && frames > 10, "\(frames) frames")
        model.format = .mp4
    }

    /// Edited or broken files beside a recording leave it opening and exporting as a plain one.
    private static func damagedSidecarsFallBack() async {
        let video = RecordingController.recordingsDirectory.appendingPathComponent("Motion Self-Test Damaged.mp4")
        let folder = MotionSidecar.folder(for: video)
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 3, to: video, size: CGSize(width: 640, height: 400), audio: false, scene: true)
        } catch {
            return check("damaged-sidecar synthetic recording", false, "\(error)")
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let huge = #"{"areaHeight":200,"areaWidth":320,"clicks":[{"time":1e308,"x":0,"y":0}],"cursorShown":true,"shapeIndices":[-1,-1],"shapes":[],"times":[0,1e308],"version":1,"xs":[0,1e308],"ys":[0,0]}"#
        let late = #"{"areaHeight":200,"areaWidth":320,"clicks":[{"time":50,"x":0.5,"y":0.5}],"cursorShown":true,"shapeIndices":[-1,-1],"shapes":[],"times":[0,60],"version":1,"xs":[0,1],"ys":[0,1]}"#
        let fine = #"{"areaHeight":200,"areaWidth":320,"clicks":[],"cursorShown":true,"shapeIndices":[-1,-1],"shapes":[],"times":[0,2],"version":1,"xs":[0,1],"ys":[0,1]}"#
        let cases: [(name: String, track: String?, oversize: Bool, cleanWithoutStyle: Bool)] = [
            ("huge and endless values", huge, false, false),
            ("a track longer than the recording", late, false, false),
            ("a track file past the size cap", nil, true, false),
            ("an original with no record of the drawn cursor", fine, false, true),
        ]
        for item in cases {
            try? FileManager.default.removeItem(at: folder)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let trackFile = folder.appendingPathComponent("track.json")
                if let json = item.track { try Data(json.utf8).write(to: trackFile) }
                if item.oversize {
                    // Sparse, so it costs no disk: only the size is read before the file is refused.
                    FileManager.default.createFile(atPath: trackFile.path, contents: nil)
                    let handle = try FileHandle(forWritingTo: trackFile)
                    try handle.truncate(atOffset: UInt64(CursorTrack.maxFileBytes + 1))
                    try handle.close()
                }
                if item.cleanWithoutStyle { try FileManager.default.copyItem(at: video, to: folder.appendingPathComponent("clean.mp4")) }
            } catch {
                check("damaged sidecar: \(item.name)", false, "couldn't write it: \(error)")
                continue
            }
            guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else {
                check("damaged sidecar: \(item.name)", false, "the recording didn't open")
                continue
            }
            let model = editor.model
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-damaged-\(UUID().uuidString).mp4")
            let handed = await model.debugExport(to: out)
            let same = fileSize(out) == fileSize(video)
            try? FileManager.default.removeItem(at: out)
            check("damaged sidecar: \(item.name) opens as a plain recording",
                  model.track == nil && model.zooms.isEmpty && model.motion == nil && model.sourceURL == video && handed && same,
                  "track \(model.track != nil), zooms \(model.zooms.count), source \(model.sourceURL.lastPathComponent), export \(handed) same \(same)")
            editor.window?.close()
        }
        // The control: the same writer with a track that fits is read, so the cases above failed on their content.
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(fine.utf8).write(to: folder.appendingPathComponent("track.json"))
        let control = MotionSidecar.load(for: video)
        check("damaged sidecar control: a good track beside it is read", control?.track?.times.count == 2, "\(control?.track?.times.count ?? -1) samples")
    }

    // MARK: Live recording

    /// Records for real with a scripted pointer, pausing once, and checks the track the recording keeps.
    private static func liveRecordingLogsTheCursor() async {
        guard CGPreflightScreenCaptureAccess() else {
            return info("live recording", "skipped: no screen recording access for this build, and asking would show a prompt")
        }
        let controller = RecordingController.shared
        controller.debugCursorPath = { seconds in CGPoint(x: 0.5 + 0.3 * cos(seconds * 2), y: 0.5 + 0.3 * sin(seconds * 2)) }
        defer { controller.debugCursorPath = nil }
        let started = Date()
        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 60, gif: false, out: nil)
        guard await waitFor(10, { controller.isCapturing ? true : nil }) != nil else { return check("live recording started", false, controller.debugLastStartError ?? "") }
        try? await Task.sleep(for: .seconds(1))
        controller.debugCursor?.click()
        controller.pause()
        try? await Task.sleep(for: .seconds(1))
        controller.resume()
        try? await Task.sleep(for: .seconds(1))
        controller.stop()
        let panel = await waitFor(40) { quickAccessPanels.first { $0.capture.isVideo && $0.capture.createdAt >= started } }
        guard let panel, case .video(let video, _) = panel.capture.kind else { return check("live recording delivered", false, "no card") }
        let duration = await assetDuration(video)
        // History keeps the track once it has its own copy; the card's file finds it there.
        guard let contents = MotionSidecar.locate(for: video).flatMap(MotionSidecar.load(folder:)), let track = contents.track else {
            return check("live recording keeps a cursor track", false, video.lastPathComponent)
        }
        let gaps = zip(track.times, track.times.dropFirst()).map { $1 - $0 }.max() ?? 99
        // The monitor hears every click on the screen, so a real one made elsewhere while the test runs lands outside the area.
        let inside = track.clicks.filter { (0...1).contains($0.x) && (0...1).contains($0.y) }
        check("live recording keeps a cursor track", track.times.count > 40 && inside.count == 1 && contents.clean != nil,
              "\(track.times.count) samples, \(inside.count) clicks in the area (\(track.clicks.count) on screen), original kept \(contents.clean != nil)")
        check("the pause leaves no hole in the track", gaps < 0.25 && (track.times.last ?? 99) <= duration + 0.1,
              String(format: "largest step %.3fs, last sample %.2fs of %.2fs", gaps, track.times.last ?? -1, duration))
        panel.close()
    }

    // MARK: Pixels

    private static func motionFrame(_ url: URL, at time: Double) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    private static func gifFrame(_ url: URL, index: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), index < CGImageSourceGetCount(source) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, index, nil)
    }

    private static func assetDuration(_ url: URL) async -> Double {
        (try? await AVURLAsset(url: url).load(.duration).seconds) ?? -1
    }

    private static func fileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    /// RGBA bytes, top row first; with a crop (fractions from the top-left) only that part, scaled up to fill.
    private static func pixels(_ image: CGImage, width: Int, height: Int, crop: CGRect? = nil) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let crop = crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .high
            let full = CGSize(width: CGFloat(width) / crop.width, height: CGFloat(height) / crop.height)
            context.draw(image, in: CGRect(x: -crop.minX * full.width, y: -(1 - crop.maxY) * full.height, width: full.width, height: full.height))
        }
        return bytes
    }

    /// Mean absolute difference per channel, over a region (in pixels from the top-left) or everything outside it.
    private static func meanDifference(_ a: [UInt8], _ b: [UInt8], width: Int, region: CGRect?, inside: Bool) -> Double {
        guard a.count == b.count, width > 0 else { return 999 }
        let height = a.count / 4 / width
        var total = 0, count = 0
        for y in 0..<height {
            for x in 0..<width {
                if let region {
                    let within = region.contains(CGPoint(x: x, y: y))
                    if within != inside { continue }
                }
                let index = (y * width + x) * 4
                total += abs(Int(a[index]) - Int(b[index])) + abs(Int(a[index + 1]) - Int(b[index + 1])) + abs(Int(a[index + 2]) - Int(b[index + 2]))
                count += 3
            }
        }
        return count > 0 ? Double(total) / Double(count) : 999
    }
}
#endif
