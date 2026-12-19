import CoreMedia

/// Maps stream timestamps onto a recording's own timeline, which starts at zero and leaves out every pause.
/// A sample stamped inside a pause, or before the start, has no place on it, even when it arrives late.
/// A pause asked for before the first frame holds from the start until it is resumed.
public struct PauseTimeline: Sendable {
    private struct Pause: Sendable {
        var start: CMTime
        var end: CMTime?
    }

    public private(set) var start: CMTime?
    private var pauses: [Pause] = []
    private var pausedBeforeStart = false

    public init() {}

    public var isPaused: Bool { pausedBeforeStart || (pauses.last.map { $0.end == nil } ?? false) }

    /// Starts the timeline at a stream time; later calls do nothing.
    public mutating func begin(at time: CMTime) {
        guard start == nil else { return }
        start = time
        if pausedBeforeStart {
            pausedBeforeStart = false
            pauses.append(Pause(start: time))
        }
    }

    public mutating func pause(at time: CMTime) {
        guard !isPaused else { return }
        guard let start else {
            pausedBeforeStart = true
            return
        }
        pauses.append(Pause(start: CMTimeMaximum(time, start)))
    }

    public mutating func resume(at time: CMTime) {
        if pausedBeforeStart {
            pausedBeforeStart = false
            return
        }
        guard let last = pauses.last, last.end == nil else { return }
        pauses[pauses.count - 1].end = CMTimeMaximum(time, last.start)
    }

    /// Where a stream time lands on the recording, or nil when it was never recorded.
    public func map(_ time: CMTime) -> CMTime? {
        guard let start, time.isNumeric, time >= start else { return nil }
        var removed = CMTime.zero
        for pause in pauses {
            guard time >= pause.start else { break }
            guard let end = pause.end, time >= end else { return nil }
            removed = removed + (end - pause.start)
        }
        return time - start - removed
    }

    /// Length of the recording if it stopped at this stream time; a paused recording ends where it paused.
    public func duration(at time: CMTime) -> CMTime {
        guard let start else { return .zero }
        var end = CMTimeMaximum(time, start)
        var removed = CMTime.zero
        for pause in pauses {
            guard end > pause.start else { break }
            guard let pauseEnd = pause.end, end >= pauseEnd else {
                end = pause.start
                break
            }
            removed = removed + (pauseEnd - pause.start)
        }
        return end - start - removed
    }
}
