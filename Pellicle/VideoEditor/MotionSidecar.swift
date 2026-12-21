import AVFoundation
import Foundation
import MotionTrack
import OSLog
import Trimming

/// Beside a recording "Name.mp4" sits a folder "Name.mp4.motion" with the cursor track it logged. When the
/// recording got its cursor drawn in, the folder also keeps the cursor-free original, which is what the
/// editor plays and exports from, and the style the cursor was drawn with.
nonisolated enum MotionSidecar {
    struct Contents {
        var track: CursorTrack
        /// The cursor-free original, when the recording itself has the cursor drawn in.
        var clean: URL?
        /// How the cursor in the recording itself was drawn; nil when it has none.
        var baked: CursorStyle?
    }

    static func folder(for video: URL) -> URL {
        video.appendingPathExtension("motion")
    }

    private static func trackURL(for video: URL) -> URL { folder(for: video).appendingPathComponent("track.json") }
    private static func cleanURL(for video: URL) -> URL { folder(for: video).appendingPathComponent("clean.mp4") }
    private static func bakedURL(for video: URL) -> URL { folder(for: video).appendingPathComponent("baked.json") }

    /// What sits beside the video; nil for a recording made without one, or one whose files can't be trusted.
    static func load(for video: URL) -> Contents? {
        guard let data = read(trackURL(for: video), limit: CursorTrack.maxFileBytes), let track = CursorTrack.decode(data) else { return nil }
        let clean = cleanURL(for: video)
        guard FileManager.default.fileExists(atPath: clean.path) else { return Contents(track: track) }
        // Without the style the recording was drawn with, the editor can't tell its cursor apart from one it would add.
        guard let data = read(bakedURL(for: video), limit: 64 * 1024),
              let baked = try? JSONDecoder().decode(CursorStyle.self, from: data), baked.isValid else { return nil }
        return Contents(track: track, clean: clean, baked: baked)
    }

    /// The file's contents, or nil when it's missing or bigger than limit, which is checked before anything is read.
    private static func read(_ url: URL, limit: Int) -> Data? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= limit else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Copies the folder that sits beside `source` to sit beside `destination`, when there is one.
    static func copy(from source: URL, to destination: URL) {
        let from = folder(for: source), to = folder(for: destination)
        guard FileManager.default.fileExists(atPath: from.path) else { return }
        try? FileManager.default.removeItem(at: to)
        do {
            try FileManager.default.copyItem(at: from, to: to)
        } catch {
            Logger.pellicle.error("Copying the cursor track failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Saves the track beside a finished recording. With a style, the recording is redrawn with that cursor
    /// and the original moves into the folder; if drawing fails the recording stays as it was, still editable.
    @MainActor static func attach(_ track: CursorTrack, to video: URL, drawing style: CursorStyle?, codec: AVVideoCodecType, frameRate: Double) async {
        let fileManager = FileManager.default
        let folder = folder(for: video)
        do {
            try? fileManager.removeItem(at: folder)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try track.encoded().write(to: trackURL(for: video), options: .atomic)
        } catch {
            Logger.pellicle.error("Saving the cursor track failed: \(error.localizedDescription, privacy: .public)")
            try? fileManager.removeItem(at: folder)
            return
        }
        guard let style, style.isVisible, !track.isEmpty else { return }
        let clean = cleanURL(for: video)
        let started = Date()
        do {
            try fileManager.moveItem(at: video, to: clean)
            let asset = AVURLAsset(url: clean)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw VideoExporter.ExportError.noVideo }
            let (size, duration) = (try await videoTrack.load(.naturalSize), try await asset.load(.duration).seconds)
            let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            let scene = MotionRenderer.Scene(track: track, sourceSize: size, arrow: MotionRenderer.systemArrow, rippleColor: MotionRenderer.accentColor)
            let renderer = MotionRenderer(scene: scene, style: style, zooms: [])
            let width = Int(size.width), height = Int(size.height)
            let settings = VideoExportSettings(
                range: 0...duration, codec: codec, width: width, height: height, frameRate: frameRate,
                bitRate: ExportSizing.bitRate(width: width, height: height, frameRate: min(frameRate, 60), bitsPerPixel: VideoQuality.high.bitsPerPixel(hevc: codec == .hevc)),
                includeAudio: hasAudio, volume: 1,
                pipeline: VideoFramePipeline(outputSize: size, motion: MotionRenderer.Box(renderer)), copiesAudio: true
            )
            try await VideoExporter.exportMP4(from: clean, to: video, settings: settings) { _ in }
            try JSONEncoder().encode(style).write(to: bakedURL(for: video), options: .atomic)
            Logger.pellicle.info("Cursor drawn into the recording in \(String(format: "%.2f", Date().timeIntervalSince(started)), privacy: .public)s")
        } catch {
            Logger.pellicle.error("Drawing the cursor failed: \(error.localizedDescription, privacy: .public)")
            if fileManager.fileExists(atPath: clean.path) {
                try? fileManager.removeItem(at: video)
                try? fileManager.moveItem(at: clean, to: video)
            }
            try? fileManager.removeItem(at: bakedURL(for: video))
        }
    }
}
