#if DEBUG
import AppKit
import AVFoundation
import Recording
import ScreenCaptureKit

/// Self-tests for the recording options: frame rate, resolution cap, mono audio, dimming while paused, the silent-mic
/// warning, the camera filling the area, and recovering a recording a crash cut short.
extension DebugSelfTest {
    static func recordOptions() async {
        let controller = RecordingController.shared
        let settings = SettingsStore.shared
        settings.recordingCountdown = 0
        let rect = cornerRect(width: 240, height: 160)
        let scale = Displays.screen(mostlyContaining: Displays.appKitRect(fromGlobal: rect))?.backingScaleFactor ?? 1
        info("display scale", "\(scale)")

        settings.recordingFPS = 24
        settings.recordingResolution = .oneX
        settings.recordingSystemAudio = true
        settings.recordingMonoAudio = true
        guard let mono = await recordBriefly(rect: rect, seconds: 2) else { return }
        let interval = controller.debugLastConfiguration?.minimumFrameInterval
        check("frame rate reaches the stream", interval.map { $0.value == 1 && $0.timescale == 24 } ?? false, "interval \(interval.map { "\($0.value)/\($0.timescale)" } ?? "none")")
        check("frame rate reaches the encoder", controller.debugLastOptions?.fps == 24, "\(controller.debugLastOptions?.fps ?? -1)")
        let monoSize = await videoSize(mono) ?? .zero
        check("1x records a pixel per point", monoSize == CGSize(width: 240, height: 160), "\(Int(monoSize.width))x\(Int(monoSize.height)) for a 240x160 pt area")
        let monoChannels = await audioChannels(mono)
        check("mono writes one channel", monoChannels == [1], "channels per audio track \(monoChannels)")

        settings.recordingFPS = 30
        settings.recordingResolution = .native
        settings.recordingMonoAudio = false
        guard let stereo = await recordBriefly(rect: rect, seconds: 2) else { return }
        let stereoSize = await videoSize(stereo) ?? .zero
        let expected = CGSize(width: 240 * scale, height: 160 * scale)
        check("control: native keeps the display's pixels", stereoSize == expected, "\(Int(stereoSize.width))x\(Int(stereoSize.height)), expected \(Int(expected.width))x\(Int(expected.height))")
        let stereoChannels = await audioChannels(stereo)
        check("control: stereo stays two channels", stereoChannels == [2], "channels per audio track \(stereoChannels)")
        let audioLength = await audioDuration(mono)
        check("mono audio runs the length of the recording", audioLength > 1.2, String(format: "%.2fs", audioLength))

        settings.recordingSystemAudio = false
        settings.recordingResolution = .p720
        let wide = Displays.appKitRect(fromGlobal: cornerRect(width: 800, height: 500))
        let capped = settings.recordingResolution.outputSize(points: wide.size, scale: scale)
        info("720p cap for 800x500 pt", "\(capped.width)x\(capped.height)")
        settings.recordingResolution = .native

        let frame = RecordingFrameWindow(globalRect: rect)
        settings.recordingDimWhilePaused = true
        frame.apply(.paused, animated: false)
        check("paused dims the screen", frame.debugDimOpacity == 1, "dim opacity \(frame.debugDimOpacity)")
        frame.apply(.recording, animated: false)
        check("control: recording doesn't dim", frame.debugDimOpacity == 0, "dim opacity \(frame.debugDimOpacity)")
        settings.recordingDimWhilePaused = false
        frame.apply(.paused, animated: false)
        check("dimming can be turned off", frame.debugDimOpacity == 0, "dim opacity \(frame.debugDimOpacity)")
        settings.recordingDimWhilePaused = true
        frame.orderOut(nil)
        // The controls bar fades out after a stop, so give it the moment the other suites give it.
        _ = await waitFor(2) { strayRecordingWindows().isEmpty ? true : nil }
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    /// Records the whole main display with system audio and a real microphone and checks that no sound goes missing: every
    /// track must run as long as the picture, across any number of pauses. `name` is part of a microphone's name.
    static func recordAudio(microphone name: String?, seconds: Double, pauses: Int, mono: Bool) async {
        let controller = RecordingController.shared
        let settings = SettingsStore.shared
        guard let microphone = name.flatMap({ name in Microphones.all.first { $0.name.localizedCaseInsensitiveContains(name) } }) else {
            check("microphone given", false, "pass mic=<part of its name>, one of \(Microphones.all.map(\.name))")
            return
        }
        settings.recordingCountdown = 0
        settings.recordingFPS = 30
        settings.recordingResolution = .native
        settings.recordingSystemAudio = true
        settings.recordingMonoAudio = mono
        settings.recordingMicrophone = true
        settings.recordingMicrophoneID = microphone.id
        controller.debugRecord(rect: Displays.globalRect(fromAppKit: NSScreen.screens[0].frame), seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording(), let recorder = controller.debugRecorder else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return
        }
        info("microphone", controller.debugLastOptions?.microphone == true ? "\(microphone.name), \(controller.debugLastOptions?.microphoneChannels ?? 0) channels" : "not recorded")
        for index in 0...pauses {
            if index > 0 {
                controller.pause()
                await pause(0.3)
                controller.resume()
            }
            await pause(seconds / Double(pauses + 1))
        }
        let counts = recorder.debugAudioCounts()
        controller.stop()
        guard let video = await recordedVideo(within: 60) else {
            check("recording delivered", false, "no card")
            return
        }
        for (track, count) in [("system audio", counts.system), ("microphone", counts.microphone)] {
            let outcomes = count?.outcomes ?? [:]
            check("\(track): nothing dropped while recording", outcomes[.written, default: 0] > 100 && outcomes[.overlapping, default: 0] <= pauses
                  && outcomes[.notReady] == nil && outcomes[.failed] == nil,
                  outcomes.map { "\($0.key.rawValue) \($0.value)" }.sorted().joined(separator: ", ")
                  + String(format: ", stamps %.3f to %.3f ms from the previous end", (count?.earliest ?? 0) * 1_000, (count?.latest ?? 0) * 1_000))
        }
        let asset = AVURLAsset(url: video)
        let picture = (try? await asset.loadTracks(withMediaType: .video).first?.load(.timeRange).duration.seconds) ?? 0
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        check("two audio tracks", tracks.count == 2, "\(tracks.count)")
        for (index, track) in tracks.enumerated() {
            let range = try? await track.load(.timeRange)
            let length = range?.duration.seconds ?? 0
            check("audio track \(index + 1) runs as long as the picture", picture > seconds - 1 && abs(picture - length) < 0.15,
                  String(format: "video %.3fs, audio %.3fs from %.3fs", picture, length, range?.start.seconds ?? 0))
        }
        info("video", video.path)
    }

    static func recordMicWarning() async {
        let controller = RecordingController.shared
        let rect = cornerRect(width: 520, height: 300, inset: 80)
        controller.debugFakeRecording(seconds: 12, rect: rect, microphone: "Studio Mic")
        guard let controls = controller.debugControls else {
            check("controls shown", false, "no controls")
            return
        }
        let width = controls.frame.width
        controller.debugWatchSilence(startedSecondsAgo: 2)
        check("quiet for a moment: no warning", !controls.isMicrophoneSilent, "")
        controller.debugWatchSilence(startedSecondsAgo: 6)
        check("silent for the window: warning", controls.isMicrophoneSilent, "")
        let grown = controls.frame.width
        check("the bar makes room for it", grown > width, "\(Int(width)) then \(Int(grown)) pt")
        controller.debugHear(0.2)
        check("sound clears it", !controls.isMicrophoneSilent, "")
        check("bar back to its width", controls.frame.width == width, "\(Int(controls.frame.width)) pt")
        controller.debugWatchSilence(startedSecondsAgo: 6)
        controller.debugHear(0.0002)
        check("control: digital silence doesn't count as sound", controls.isMicrophoneSilent, "")
        controller.debugHear(0.001)
        check("room noise counts as sound", !controls.isMicrophoneSilent, "")
        controller.stop()
    }

    static func recordCameraFullFrame() async {
        let controller = RecordingController.shared
        let settings = SettingsStore.shared
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        guard !locked else {
            check("screen unlocked", false, "the lock screen covers every window; run again once unlocked")
            return
        }
        settings.recordingCountdown = 0
        settings.recordingCamera = true
        settings.recordingCameraShape = .circle
        settings.recordingCameraSize = .small
        settings.recordingCameraAnchor = nil
        settings.recordingKeystrokes = false
        controller.debugCameraTestPattern = true
        controller.debugOnlyKeptWindows = QuietMode.isOn
        defer {
            controller.debugCameraTestPattern = false
            controller.debugOnlyKeptWindows = false
        }
        let rect = cornerRect(width: 480, height: 300)
        let area = Displays.appKitRect(fromGlobal: rect)
        let removeBackdrop = recordingBackdrop(area)
        defer { removeBackdrop() }
        controller.debugRecord(rect: rect, seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording(), let bubble = controller.debugBubble else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            controller.stop()
            return
        }
        let started = Date()
        await pause(1.2)
        let bubbleFrame = bubble.frame
        controller.toggleCameraFullFrame()
        await pause(0.8)
        check("camera fills the area", bubble.isFullFrame && bubble.frame == area, "frame \(NSStringFromRect(bubble.frame)) area \(NSStringFromRect(area))")
        check("no edge while filling", bubble.debugEdgeOpacity == 0, "edge \(bubble.debugEdgeOpacity)")
        await pause(1.2)
        let switchedAt = 1.2
        let elapsed = Date().timeIntervalSince(started)
        controller.toggleCameraFullFrame()
        await pause(0.6)
        check("back in its bubble", !bubble.isFullFrame && bubble.frame == bubbleFrame, "frame \(NSStringFromRect(bubble.frame)) was \(NSStringFromRect(bubbleFrame))")
        controller.stop()
        guard let video = await recordedVideo(within: 30) else {
            check("recording delivered", false, "no card")
            return
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        guard let before = try? await generator.image(at: CMTime(seconds: 0.6, preferredTimescale: 600)).image,
              let filled = try? await generator.image(at: CMTime(seconds: min(elapsed - 0.3, switchedAt + 1.4), preferredTimescale: 600)).image else {
            check("frames read", false, "couldn't decode frames")
            return
        }
        let scale = CGFloat(filled.width) / area.width
        func pixels(_ rect: NSRect) -> CGRect {
            CGRect(x: (rect.minX - area.minX) * scale, y: (area.maxY - rect.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
        }
        func isCamera(_ colour: (r: Double, g: Double, b: Double)) -> Bool {
            colour.r > 170 && colour.g < 130 && colour.b < 150 && colour.r - colour.g > 90
        }
        let corner = NSRect(x: area.minX + 12, y: area.maxY - 28, width: 16, height: 16)
        let beforeCorner = Bitmap(before).average(in: pixels(corner))
        let filledCorner = Bitmap(filled).average(in: pixels(corner))
        check("control: the corner isn't camera before", !isCamera(beforeCorner), "rgb \(beforeCorner)")
        check("the corner is camera once it fills the area", isCamera(filledCorner), "rgb \(filledCorner)")
        check("no stray recording windows", strayRecordingWindows().isEmpty, "\(strayRecordingWindows())")
    }

    static func recordRecover() async {
        let controller = RecordingController.shared
        let settings = SettingsStore.shared
        settings.recordingCountdown = 0
        let unfinished = RecordingRecovery.directory

        guard let finished = await recordBriefly(rect: cornerRect(width: 240, height: 160), seconds: 1.5) else { return }
        info("finished", finished.lastPathComponent)
        check("control: a finished recording leaves nothing unfinished", folders(in: unfinished).isEmpty, "\(folders(in: unfinished))")

        controller.debugRecord(rect: cornerRect(width: 240, height: 160), seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return
        }
        await pause(3.5)
        guard let folder = await controller.debugAbandon() else {
            check("abandoned", false, "state \(controller.state)")
            return
        }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        check("the crash leaves the movie and its manifest", contents.contains(UnfinishedRecording.manifestName) && contents.contains { $0.hasSuffix(".mp4") }, "\(contents)")

        let noManifest = unfinished.appendingPathComponent("no-manifest", isDirectory: true)
        try? FileManager.default.createDirectory(at: noManifest, withIntermediateDirectories: true)
        try? Data("not a movie".utf8).write(to: noManifest.appendingPathComponent("x.mp4"))
        let running = unfinished.appendingPathComponent("still-running", isDirectory: true)
        try? FileManager.default.createDirectory(at: running, withIntermediateDirectories: true)
        let live = UnfinishedRecording(fileName: "live.mp4", startedAt: Date(), processID: 99_999, gif: false)
        try? JSONEncoder().encode(live).write(to: running.appendingPathComponent(UnfinishedRecording.manifestName))
        try? Data("in progress".utf8).write(to: running.appendingPathComponent("live.mp4"))

        quickAccessPanels.forEach { $0.dismiss(animated: false) }
        let recovered = await RecordingRecovery.recoverAll(isRunning: { $0 == 99_999 })
        check("one recording recovered", recovered.count == 1, "\(recovered.map(\.lastPathComponent))")
        if let url = recovered.first {
            let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            check("it holds what was recorded", duration >= 2 && duration <= 4, String(format: "%.2fs of about 3.5s", duration))
            check("it's whole, not fragments", (try? Data(contentsOf: url))?.range(of: Data("moof".utf8)) == nil, url.lastPathComponent)
        }
        let card = await waitFor(5) { quickAccessPanels.first { $0.capture.isVideo } }
        check("shown in Quick Access", card != nil, "cards \(quickAccessPanels.count)")
        check("said so", HUD.debugMessages.contains("Recovered an unfinished recording"), "\(HUD.debugMessages.suffix(3))")
        let left = folders(in: unfinished)
        check("abandoned and empty folders cleared, a running one kept", left == ["still-running"], "\(left)")
        try? FileManager.default.removeItem(at: running)
        card?.dismiss(animated: false)
    }

    /// Recovers from a folder another process left, such as a copy killed mid-recording.
    static func recordRecoverFolder(_ folder: URL?) async {
        guard let folder else {
            check("dir given", false, "pass dir=<Unfinished Recordings folder>")
            return
        }
        let before = folders(in: folder)
        info("folders", "\(before)")
        check("something to recover", !before.isEmpty, folder.path)
        let recovered = await RecordingRecovery.recoverAll(in: folder)
        check("recovered", recovered.count == before.count, "\(recovered.map(\.lastPathComponent))")
        for url in recovered {
            let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            info("recovered", String(format: "%@ %.2fs", url.lastPathComponent, duration))
            check("it plays", duration > 1, String(format: "%.2fs", duration))
        }
        check("folder cleared", folders(in: folder).isEmpty, "\(folders(in: folder))")
    }

    /// A two-minute 1080p movie with sound, written in fragments as a recording is, then finished the way stopping
    /// finishes one: the result must be a standard MP4 of the same length and tracks, made in a few seconds.
    static func recordFinalize(out: URL?) async {
        let folder = out ?? FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-finalize-\(getpid())", isDirectory: true)
        let fragmented = folder.appendingPathComponent("fragmented.mp4")
        let finished = folder.appendingPathComponent("finished.mp4")
        let seconds = 120.0
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: seconds, to: fragmented, fps: 30, size: CGSize(width: 1920, height: 1080), audio: true, fragmented: true, bitRate: 12_000_000)
        } catch {
            check("synthetic movie written", false, "\(error)")
            return
        }
        let source = (try? Data(contentsOf: fragmented, options: .mappedIfSafe)) ?? Data()
        let sourceBoxes = topLevelBoxes(source)
        // The writer folds its fragments together when it closes normally, but leaves the index at the end.
        let sourceIndexFirst = (sourceBoxes.firstIndex(of: "moov") ?? .max) < (sourceBoxes.firstIndex(of: "mdat") ?? .max)
        check("control: as written, the index comes after the media", !sourceIndexFirst, "\(source.count / 1_000_000) MB, boxes \(sourceBoxes.prefix(6))")
        let started = Date()
        do {
            try await MovieRemux.standardize(fragmented, to: finished)
        } catch {
            check("remuxed", false, "\(error)")
            return
        }
        let took = Date().timeIntervalSince(started)
        check("finishing a two-minute recording is quick", took < 5, String(format: "%.2fs for %d MB", took, source.count / 1_000_000))
        let result = (try? Data(contentsOf: finished, options: .mappedIfSafe)) ?? Data()
        let boxes = topLevelBoxes(result)
        check("finished file has no fragments", !boxes.isEmpty && !boxes.contains("moof"), "\(result.count / 1_000_000) MB, boxes \(boxes)")
        let moov = boxes.firstIndex(of: "moov") ?? .max
        let mdat = boxes.firstIndex(of: "mdat") ?? .max
        check("index before the media", moov < mdat, "\(boxes)")
        for (name, url) in [("source", fragmented), ("finished", finished)] {
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            let video = (try? await asset.loadTracks(withMediaType: .video).count) ?? 0
            let audio = (try? await asset.loadTracks(withMediaType: .audio).count) ?? 0
            info(name, String(format: "%.3fs, %d video, %d audio", duration, video, audio))
        }
        let sourceDuration = (try? await AVURLAsset(url: fragmented).load(.duration).seconds) ?? 0
        let finishedDuration = (try? await AVURLAsset(url: finished).load(.duration).seconds) ?? 0
        check("same length", abs(sourceDuration - finishedDuration) < 0.05 && abs(finishedDuration - seconds) < 0.2,
              String(format: "%.3fs then %.3fs", sourceDuration, finishedDuration))
        let tracks = (try? await AVURLAsset(url: finished).loadTracks(withMediaType: .video).count) ?? 0
        let sounds = (try? await AVURLAsset(url: finished).loadTracks(withMediaType: .audio).count) ?? 0
        check("same tracks", tracks == 1 && sounds == 1, "\(tracks) video, \(sounds) audio")
        info("files", folder.path)
    }

    /// The kinds of an MP4's top-level boxes in file order.
    static func topLevelBoxes(_ data: Data) -> [String] {
        var boxes: [String] = []
        var offset = 0
        while offset + 8 <= data.count {
            let size32 = data[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let kind = String(decoding: data[offset + 4..<offset + 8], as: UTF8.self)
            var size = size32
            if size32 == 1, offset + 16 <= data.count { size = data[offset + 8..<offset + 16].reduce(0) { $0 << 8 | Int($1) } }
            if size32 == 0 { size = data.count - offset }
            guard size >= 8 else { break }
            boxes.append(kind)
            offset += size
        }
        return boxes
    }

    private static func recordBriefly(rect: CGRect, seconds: Double) async -> URL? {
        let controller = RecordingController.shared
        controller.debugRecord(rect: rect, seconds: 600, gif: false, out: nil)
        guard await waitUntilRecording() else {
            check("recording started", false, controller.debugLastStartError ?? "state \(controller.state)")
            return nil
        }
        await pause(seconds)
        controller.stop()
        guard let video = await recordedVideo(within: 30) else {
            check("recording delivered", false, "no card")
            return nil
        }
        _ = await waitFor(5) { controller.state == .idle ? true : nil }
        return video
    }

    private static func audioChannels(_ url: URL) async -> [Int] {
        let tracks = (try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)) ?? []
        var channels: [Int] = []
        for track in tracks {
            let formats = (try? await track.load(.formatDescriptions)) ?? []
            channels += formats.compactMap { $0.audioStreamBasicDescription.map { Int($0.mChannelsPerFrame) } }
        }
        return channels
    }

    private static func audioDuration(_ url: URL) async -> Double {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first,
              let range = try? await track.load(.timeRange) else { return 0 }
        return range.duration.seconds
    }

    private static func folders(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
}
#endif
