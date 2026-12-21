import AppKit
import AVFoundation
import Naming
import OSLog
import Recording

/// Finds recordings a crash cut short and saves what they hold. Each runs in its own folder with a manifest;
/// a folder whose writer is no longer running is turned back into a normal movie, added to History and shown
/// in Quick Access, so nothing that was recorded is lost and nothing interrupts the person at launch.
enum RecordingRecovery {
    static var directory: URL {
        OutputService.shared.cacheDirectory.appendingPathComponent("Unfinished Recordings", isDirectory: true)
    }

    /// Recovers every abandoned recording in the folder. `isRunning` says whether a process ID still belongs to
    /// a running Pellicle; by default any running process with Pellicle's bundle identifier counts.
    @discardableResult
    static func recoverAll(in folder: URL = directory, isRunning: ((Int32) -> Bool)? = nil, deliver: Bool = true) async -> [URL] {
        let running = isRunning ?? Self.isPellicle
        let folders = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var recovered: [URL] = []
        for work in folders {
            let manifest = (try? Data(contentsOf: work.appendingPathComponent(UnfinishedRecording.manifestName)))
                .flatMap { try? JSONDecoder().decode(UnfinishedRecording.self, from: $0) }
            let movie = manifest.map { work.appendingPathComponent($0.fileName) }
            let exists = movie.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            switch UnfinishedRecording.verdict(manifest: manifest, movieExists: exists, isRunning: running) {
            case .inProgress:
                continue
            case .remove:
                try? FileManager.default.removeItem(at: work)
            case .recover:
                guard let manifest, let movie else { continue }
                if let url = await rebuild(movie, named: manifest.fileName) {
                    recovered.append(url)
                    if deliver { self.deliver(url, manifest: manifest) }
                } else {
                    Logger.pellicle.error("Unfinished recording \(work.lastPathComponent, privacy: .public) held nothing playable")
                }
                try? FileManager.default.removeItem(at: work)
            }
        }
        if !recovered.isEmpty {
            HUD.show(recovered.count == 1 ? "Recovered an unfinished recording" : "Recovered \(recovered.count) unfinished recordings", symbol: "arrow.counterclockwise.circle")
        }
        return recovered
    }

    /// Copies the fragments that made it to disk into a whole movie in the Recordings folder; nil when none did.
    private static func rebuild(_ movie: URL, named name: String) async -> URL? {
        let asset = AVURLAsset(url: movie)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return nil }
        let folder = RecordingController.recordingsDirectory
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let base = (name as NSString).deletingPathExtension
            let unique = FilenameTemplate.uniqueFileName(base: base, fileExtension: "mp4") {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
            let destination = folder.appendingPathComponent(unique)
            try await export.export(to: destination, as: .mp4)
            Logger.pellicle.info("Recovered \(String(format: "%.1f", duration.seconds), privacy: .public)s into \(destination.lastPathComponent, privacy: .public)")
            return destination
        } catch {
            Logger.pellicle.error("Recovering a recording failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func deliver(_ url: URL, manifest: UnfinishedRecording) {
        let capture = Capture(kind: .video(url, gifURL: nil), createdAt: manifest.startedAt)
        HistoryStore.shared.add(capture)
        QuickAccessController.shared.show(capture)
    }

    private static func isPellicle(_ processID: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: processID) else { return false }
        return app.bundleIdentifier == Bundle.main.bundleIdentifier
    }
}
