import Foundation

/// What's written next to a recording while it runs, so one cut short by a crash can be found and saved
/// at the next launch. A finished or discarded recording takes its folder with it.
public struct UnfinishedRecording: Codable, Equatable, Sendable {
    public static let manifestName = "recording.json"

    public var fileName: String
    public var startedAt: Date
    public var processID: Int32
    public var gif: Bool

    public init(fileName: String, startedAt: Date, processID: Int32, gif: Bool) {
        self.fileName = fileName
        self.startedAt = startedAt
        self.processID = processID
        self.gif = gif
    }

    public enum Verdict: Equatable, Sendable {
        /// The process that wrote it is still running, so it's a recording in progress.
        case inProgress
        /// Its writer is gone: try to save what's there.
        case recover
        /// Nothing to save: no manifest, or no movie next to it.
        case remove
    }

    /// What to do with one folder, from its manifest (nil when missing or unreadable), whether its movie exists,
    /// and whether a process ID still belongs to a running copy of the app.
    public static func verdict(manifest: UnfinishedRecording?, movieExists: Bool, isRunning: (Int32) -> Bool) -> Verdict {
        guard let manifest else { return .remove }
        if isRunning(manifest.processID) { return .inProgress }
        return movieExists ? .recover : .remove
    }
}
