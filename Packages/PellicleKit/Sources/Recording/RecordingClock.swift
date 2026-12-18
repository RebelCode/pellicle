import Foundation

/// Time spent recording, leaving out every pause.
public struct RecordingClock: Equatable, Sendable {
    public private(set) var accumulated: TimeInterval = 0
    public private(set) var runningSince: Date?

    public init() {}

    public var isRunning: Bool { runningSince != nil }

    /// Starts or resumes; does nothing while already running.
    public mutating func run(at date: Date) {
        guard runningSince == nil else { return }
        runningSince = date
    }

    public mutating func pause(at date: Date) {
        guard let runningSince else { return }
        accumulated += max(0, date.timeIntervalSince(runningSince))
        self.runningSince = nil
    }

    public func elapsed(at date: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    /// "0:07", "12:34", or "1:02:03" past the hour.
    public static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = total / 60 % 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
