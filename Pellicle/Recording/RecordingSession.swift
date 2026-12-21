import AVFoundation
import Foundation
import MotionTrack
import OSLog
import Recording
import ScreenCaptureKit

enum RecordingError: LocalizedError {
    case noDisplay
    case emptyArea
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .noDisplay: "No display found for that area."
        case .emptyArea: "The selected area is too small to record."
        case .emptyFile: "The recording came out empty."
        }
    }
}

/// One SCStream feeding a StreamRecorder. The file is written in fragments in its own folder under Unfinished
/// Recordings, with a manifest beside it, and once it's complete is copied to `url` as a standard MP4. A crash leaves the folder for
/// RecordingRecovery to find at the next launch.
final class RecordingSession: NSObject, SCStreamDelegate {
    let url: URL
    var onUnexpectedStop: (() -> Void)?
    /// Logs the pointer alongside the frames; it starts and stops with the stream.
    var cursor: CursorRecorder?
    /// Called with true when macOS Presenter Overlay starts compositing the camera into the stream, false when it stops.
    var onPresenterOverlay: ((Bool) -> Void)?

    private let workFolder: URL
    private let recorder: StreamRecorder
    private var stream: SCStream?
    private var finalTimeline: PauseTimeline?
    private var endTime: CMTime?

    init(url: URL, options: StreamRecorder.Options, gif: Bool, onLevel: (@MainActor @Sendable (Float) -> Void)?) throws {
        self.url = url
        workFolder = RecordingRecovery.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let manifest = UnfinishedRecording(fileName: url.lastPathComponent, startedAt: Date(), processID: getpid(), gif: gif)
        try JSONEncoder().encode(manifest).write(to: workFolder.appendingPathComponent(UnfinishedRecording.manifestName), options: .atomic)
        do {
            recorder = try StreamRecorder(url: workFolder.appendingPathComponent(url.lastPathComponent), options: options, onLevel: onLevel)
        } catch {
            try? FileManager.default.removeItem(at: workFolder)
            throw error
        }
    }

    func start(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
        if configuration.capturesAudio {
            try stream.addStreamOutput(recorder, type: .audio, sampleHandlerQueue: recorder.queue)
        }
        if configuration.captureMicrophone {
            try stream.addStreamOutput(recorder, type: .microphone, sampleHandlerQueue: recorder.queue)
        }
        self.stream = stream
        try await stream.startCapture()
    }

    func pause() {
        recorder.pause(at: StreamRecorder.now())
    }

    func resume() {
        recorder.resume(at: StreamRecorder.now())
    }

    func restart() async throws {
        try await recorder.restart()
        cursor?.reset()
    }

    func beginAfterRestart() {
        recorder.begin(at: StreamRecorder.now())
    }

    /// Stops the stream and closes the file; nil when nothing was recorded.
    func stop() async -> URL? {
        let end = StreamRecorder.now()
        cursor?.stop()
        await stopStream()
        endTime = end
        finalTimeline = await recorder.timeline()
        defer { try? FileManager.default.removeItem(at: workFolder) }
        guard let written = await recorder.finish(at: end) else { return nil }
        do {
            try await MovieRemux.standardize(written, to: url)
            return url
        } catch {
            // The fragmented file still plays everywhere AVFoundation does, so it's kept rather than lost.
            Logger.pellicle.error("Remuxing the recording failed, keeping it fragmented: \(error.localizedDescription, privacy: .public)")
        }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: written, to: url)
            return url
        } catch {
            Logger.pellicle.error("Moving the recording failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The pointer's path on the finished recording; nil before stop() or when nothing logged it.
    func cursorTrack(cursorShown: Bool) -> CursorTrack? {
        guard let cursor, let timeline = finalTimeline, let end = endTime?.seconds else { return nil }
        return cursor.track(cursorShown: cursorShown) { host in
            guard host <= end else { return nil }
            return timeline.map(CMTime(seconds: host, preferredTimescale: 1_000_000_000))?.seconds
        }
    }

    /// Where a host-clock moment lands on the finished recording; nil when it wasn't recorded, or before stop().
    func recordingTime(host: Double) -> Double? {
        guard let timeline = finalTimeline, let end = endTime?.seconds, host <= end else { return nil }
        return timeline.map(CMTime(seconds: host, preferredTimescale: 1_000_000_000))?.seconds
    }

    /// Like recordingTime, but a moment inside a pause lands where the pause is, one before the start at zero and
    /// one after the end at the end.
    func recordingPosition(host: Double) -> Double {
        guard let timeline = finalTimeline, let end = endTime else { return 0 }
        return timeline.duration(at: CMTimeMinimum(CMTime(seconds: host, preferredTimescale: 1_000_000_000), end)).seconds
    }

    func discard() async {
        cursor?.stop()
        await stopStream()
        await recorder.cancel()
        try? FileManager.default.removeItem(at: workFolder)
    }

    private func stopStream() async {
        do {
            try await stream?.stopCapture()
        } catch {
            Logger.pellicle.error("stopCapture: \(error.localizedDescription, privacy: .public)")
        }
        stream = nil
    }

    #if DEBUG
    var debugRecorder: StreamRecorder { recorder }
    var debugWorkFolder: URL { workFolder }

    /// Stops the stream and walks away from the writer without closing the file, as a crash would.
    func debugAbandon() async {
        await stopStream()
        await recorder.debugAbandon()
    }
    #endif

    nonisolated func outputVideoEffectDidStart(for stream: SCStream) {
        Task { @MainActor in self.onPresenterOverlay?(true) }
    }

    nonisolated func outputVideoEffectDidStop(for stream: SCStream) {
        Task { @MainActor in self.onPresenterOverlay?(false) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            Logger.pellicle.error("Stream stopped: \(error.localizedDescription, privacy: .public)")
            self.onUnexpectedStop?()
        }
    }
}
