import AVFoundation
import Foundation
import OSLog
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

/// One SCStream writing straight to an mp4 through SCRecordingOutput.
final class RecordingSession: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    let url: URL
    var onUnexpectedStop: (() -> Void)?

    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var finishResult: Result<Void, Error>?
    private var waiter: CheckedContinuation<Void, Error>?

    init(url: URL) {
        self.url = url
    }

    func start(filter: SCContentFilter, configuration: SCStreamConfiguration, recording: SCRecordingOutputConfiguration) async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        let output = SCRecordingOutput(configuration: recording, delegate: self)
        try stream.addRecordingOutput(output)
        self.stream = stream
        self.output = output
        try await stream.startCapture()
    }

    func stop() async throws {
        do {
            try await stream?.stopCapture()
        } catch {
            Logger.pellicle.error("stopCapture: \(error.localizedDescription, privacy: .public)")
        }
        try await waitForFinish()
    }

    private func waitForFinish() async throws {
        if let finishResult { return try finishResult.get() }
        try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
            Task {
                try? await Task.sleep(for: .seconds(8))
                if self.finishResult == nil {
                    Logger.pellicle.error("Recording output never reported it finished")
                    self.finished(.success(()))
                }
            }
        }
    }

    private func finished(_ result: Result<Void, Error>) {
        guard finishResult == nil else { return }
        finishResult = result
        waiter?.resume(with: result)
        waiter = nil
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finished(.success(())) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in self.finished(.failure(error)) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            Logger.pellicle.error("Stream stopped: \(error.localizedDescription, privacy: .public)")
            self.onUnexpectedStop?()
        }
    }
}
