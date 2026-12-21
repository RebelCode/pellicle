import Foundation

/// Notices a microphone that hears nothing: no level above the threshold for `window` seconds of running
/// recording. A muted or unplugged mic sends digital silence, far below even a quiet room, so the threshold
/// sits low enough that room noise alone keeps the warning away.
public struct SilenceDetector: Sendable {
    /// About -66 dBFS.
    public static let threshold: Float = 0.0005
    public static let defaultWindow: TimeInterval = 5

    public let window: TimeInterval
    private var heardAt: TimeInterval?
    private var running = false

    public init(window: TimeInterval = defaultWindow) {
        self.window = window
    }

    /// Starts counting, as when recording starts or picks up again after a pause.
    public mutating func start(at time: TimeInterval) {
        running = true
        heardAt = time
    }

    /// Stops counting while paused, so a pause never ends in a warning.
    public mutating func pause() {
        running = false
    }

    public mutating func hear(_ peak: Float, at time: TimeInterval) {
        guard running, peak >= Self.threshold else { return }
        heardAt = time
    }

    public func isSilent(at time: TimeInterval) -> Bool {
        guard running, let heardAt else { return false }
        return time - heardAt >= window
    }
}
