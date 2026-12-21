import AVFoundation

/// Turns a movie written in fragments (crash-safe while recording) into a standard MP4 with its index at the front,
/// the kind every web uploader, chat app and older player expects. Samples are copied as they are, never re-encoded,
/// so it takes about as long as copying the file.
enum MovieRemux {
    static func standardize(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw RecordingError.emptyFile
        }
        export.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: destination)
        try await export.export(to: destination, as: .mp4)
    }
}
