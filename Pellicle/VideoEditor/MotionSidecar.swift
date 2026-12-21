import AVFoundation
import Foundation
import MotionTrack
import OSLog
import Recording
import Trimming

/// Beside a recording "Name.mp4" sits a folder "Name.mp4.motion" with what the recording logged besides its picture:
/// the cursor track, the keystrokes the overlay showed, and the camera as a movie of its own with where its bubble sat.
/// When the recording got any of these drawn in, the folder also keeps the original without them, which is what the
/// editor plays and exports from, and says how they were drawn. Once History has its own copy, the folder lives
/// beside that copy only, and the editor finds it from any file the recording was delivered as.
nonisolated enum MotionSidecar {
    struct Contents {
        var folder: URL
        /// Where the pointer went and clicked; nil for a recording made without one.
        var track: CursorTrack?
        /// The original, when the recording itself has the cursor, keystrokes or camera drawn in.
        var clean: URL?
        /// How the cursor in the recording itself was drawn; nil when it has none.
        var baked: CursorStyle?
        var keystrokes: KeystrokeTrack?
        var camera: CameraTrack?
        var cameraMovie: URL?
        /// How the keystrokes and camera in the recording itself were drawn.
        var bakedOverlays: BakedOverlays?
    }

    /// The keystroke and camera looks drawn into a recording; nil for a part it doesn't show.
    struct BakedOverlays: Codable, Equatable {
        var keystrokes: KeystrokeLook?
        var camera: CameraLayout?
    }

    /// What a finished recording logged, to keep beside it.
    struct Extras {
        var track: CursorTrack?
        var keystrokes: KeystrokeTrack?
        /// The camera's placements and its movie, which attach moves into the folder.
        var camera: (track: CameraTrack, movie: URL)?

        var isEmpty: Bool { track == nil && keystrokes == nil && camera == nil }
    }

    static func folder(for video: URL) -> URL {
        video.appendingPathExtension("motion")
    }

    private static func trackURL(in folder: URL) -> URL { folder.appendingPathComponent("track.json") }
    private static func cleanURL(in folder: URL) -> URL { folder.appendingPathComponent("clean.mp4") }
    private static func bakedURL(in folder: URL) -> URL { folder.appendingPathComponent("baked.json") }
    private static func overlaysURL(in folder: URL) -> URL { folder.appendingPathComponent("overlays.json") }
    private static func keystrokesURL(in folder: URL) -> URL { folder.appendingPathComponent("keystrokes.json") }
    private static func cameraURL(in folder: URL) -> URL { folder.appendingPathComponent("camera.json") }
    static func cameraMovieURL(in folder: URL) -> URL { folder.appendingPathComponent("camera.mp4") }

    /// What sits beside the video; nil for a recording made without one, or one whose files can't be trusted.
    static func load(for video: URL) -> Contents? {
        load(folder: folder(for: video))
    }

    /// The folder beside the video, or else the one History keeps for the recording this file was delivered as.
    @MainActor static func locate(for video: URL) -> URL? {
        let beside = folder(for: video)
        if FileManager.default.fileExists(atPath: beside.path) { return beside }
        return HistoryStore.shared.sidecarFolder(forCopy: video)
    }

    static func load(folder: URL) -> Contents? {
        var contents = Contents(folder: folder)
        let trackFile = trackURL(in: folder)
        if FileManager.default.fileExists(atPath: trackFile.path) {
            guard let data = read(trackFile, limit: CursorTrack.maxFileBytes), let track = CursorTrack.decode(data) else { return nil }
            contents.track = track
        }
        let keysFile = keystrokesURL(in: folder)
        if FileManager.default.fileExists(atPath: keysFile.path) {
            guard let data = read(keysFile, limit: KeystrokeTrack.maxFileBytes), let keys = KeystrokeTrack.decode(data) else { return nil }
            contents.keystrokes = keys
        }
        let cameraFile = cameraURL(in: folder), movie = cameraMovieURL(in: folder)
        if FileManager.default.fileExists(atPath: cameraFile.path) {
            guard let data = read(cameraFile, limit: CameraTrack.maxFileBytes), let camera = CameraTrack.decode(data),
                  FileManager.default.fileExists(atPath: movie.path) else { return nil }
            contents.camera = camera
            contents.cameraMovie = movie
        }
        guard contents.track != nil || contents.keystrokes != nil || contents.camera != nil else { return nil }
        let clean = cleanURL(in: folder)
        guard FileManager.default.fileExists(atPath: clean.path) else { return contents }
        // Without what the recording was drawn with, the editor can't tell its overlays apart from ones it would add.
        guard let data = read(bakedURL(in: folder), limit: 64 * 1024),
              let baked = try? JSONDecoder().decode(CursorStyle.self, from: data), baked.isValid else { return nil }
        contents.clean = clean
        contents.baked = baked.isVisible ? baked : nil
        if let data = read(overlaysURL(in: folder), limit: 64 * 1024) {
            guard let overlays = try? JSONDecoder().decode(BakedOverlays.self, from: data), overlays.camera?.isValid ?? true else { return nil }
            contents.bakedOverlays = overlays
        }
        return contents
    }

    /// The file's contents, or nil when it's missing or bigger than limit, which is checked before anything is read.
    private static func read(_ url: URL, limit: Int) -> Data? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= limit else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Copies the folder that sits beside source to sit beside destination, when there is one. On the same volume
    /// the copy is a clone, so the original inside takes no extra space.
    @discardableResult
    static func copy(from source: URL, to destination: URL) -> Bool {
        let from = folder(for: source), to = folder(for: destination)
        guard FileManager.default.fileExists(atPath: from.path) else { return false }
        try? FileManager.default.removeItem(at: to)
        do {
            try FileManager.default.copyItem(at: from, to: to)
            return true
        } catch {
            Logger.pellicle.error("Copying the motion folder failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    @MainActor static func attach(_ track: CursorTrack, to video: URL, drawing style: CursorStyle?, codec: AVVideoCodecType, frameRate: Double) async {
        await attach(Extras(track: track), to: video, drawing: style, codec: codec, frameRate: frameRate)
    }

    /// Saves what the recording logged beside it. When there's something to show (a cursor in style, keystrokes or a
    /// camera) the recording is redrawn with it as it looked while recording, and the original moves into the folder;
    /// if drawing fails the recording stays as it was, still editable.
    @MainActor static func attach(_ extras: Extras, to video: URL, drawing style: CursorStyle?, codec: AVVideoCodecType, frameRate: Double) async {
        let fileManager = FileManager.default
        let folder = folder(for: video)
        guard !extras.isEmpty else { return }
        do {
            try? fileManager.removeItem(at: folder)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            if let track = extras.track { try track.encoded().write(to: trackURL(in: folder), options: .atomic) }
            if let keystrokes = extras.keystrokes { try keystrokes.encoded().write(to: keystrokesURL(in: folder), options: .atomic) }
            if let camera = extras.camera {
                try fileManager.moveItem(at: camera.movie, to: cameraMovieURL(in: folder))
                try camera.track.encoded().write(to: cameraURL(in: folder), options: .atomic)
            }
        } catch {
            Logger.pellicle.error("Saving the motion folder failed: \(error.localizedDescription, privacy: .public)")
            try? fileManager.removeItem(at: folder)
            return
        }
        let cursor = style.flatMap { style in style.isVisible && !(extras.track?.isEmpty ?? true) ? style : nil }
        let keys = extras.keystrokes.flatMap { $0.isEmpty ? nil : $0.recordedLook }
        let camera = extras.camera?.track.initialLayout
        guard cursor != nil || keys != nil || camera != nil else { return }
        let clean = cleanURL(in: folder)
        let started = Date()
        do {
            try fileManager.moveItem(at: video, to: clean)
            let asset = AVURLAsset(url: clean)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw VideoExporter.ExportError.noVideo }
            let (size, duration) = (try await videoTrack.load(.naturalSize), try await asset.load(.duration).seconds)
            let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            var motion: MotionRenderer.Box?
            if let cursor, let track = extras.track {
                let scene = MotionRenderer.Scene(track: track, sourceSize: size, arrow: MotionRenderer.systemArrow, rippleColor: MotionRenderer.accentColor)
                motion = MotionRenderer.Box(MotionRenderer(scene: scene, style: cursor, zooms: [], frameRate: frameRate))
            }
            var overlays: OverlayRenderer.Box?
            if keys != nil || camera != nil {
                var cameraParts: (track: CameraTrack, clip: CameraClip)?
                if let track = extras.camera?.track, let clip = await CameraClip.load(cameraMovieURL(in: folder)) { cameraParts = (track, clip) }
                let renderer = OverlayRenderer(
                    keystrokes: extras.keystrokes, keystrokeLook: keys ?? KeystrokeLook(isVisible: false),
                    camera: cameraParts, cameraLayout: camera ?? CameraLayout(isVisible: false), sourceSize: size
                )
                overlays = OverlayRenderer.Box(renderer)
            }
            let width = Int(size.width), height = Int(size.height)
            let settings = VideoExportSettings(
                range: 0...duration, codec: codec, width: width, height: height, frameRate: frameRate,
                bitRate: ExportSizing.bitRate(width: width, height: height, frameRate: min(frameRate, 60), bitsPerPixel: VideoQuality.high.bitsPerPixel(hevc: codec == .hevc)),
                includeAudio: hasAudio, volume: 1,
                pipeline: VideoFramePipeline(outputSize: size, motion: motion, overlays: overlays), copiesAudio: true
            )
            try await VideoExporter.exportMP4(from: clean, to: video, settings: settings) { _ in }
            try JSONEncoder().encode(cursor ?? CursorStyle(isVisible: false)).write(to: bakedURL(in: folder), options: .atomic)
            if keys != nil || camera != nil {
                try JSONEncoder().encode(BakedOverlays(keystrokes: keys, camera: camera)).write(to: overlaysURL(in: folder), options: .atomic)
            }
            Logger.pellicle.info("Extras drawn into the recording in \(String(format: "%.2f", Date().timeIntervalSince(started)), privacy: .public)s")
        } catch {
            Logger.pellicle.error("Drawing the extras failed: \(error.localizedDescription, privacy: .public)")
            if fileManager.fileExists(atPath: clean.path) {
                try? fileManager.removeItem(at: video)
                try? fileManager.moveItem(at: clean, to: video)
            }
            try? fileManager.removeItem(at: bakedURL(in: folder))
            try? fileManager.removeItem(at: overlaysURL(in: folder))
        }
    }
}
