/// Turns a run of sampled frames, some of which failed to decode, into a gapless sequence: a miss repeats
/// the frame before it, and misses before the first good frame are filled with that first frame.
public struct FrameGapFiller<Frame> {
    private var pendingLeading = 0
    private var last: Frame?

    public init() {}

    /// The frames to write for this sample, in order. Empty only while every sample so far has failed.
    public mutating func next(_ frame: Frame?) -> [Frame] {
        guard let frame else {
            guard let last else {
                pendingLeading += 1
                return []
            }
            return [last]
        }
        let frames = Array(repeating: frame, count: pendingLeading + 1)
        pendingLeading = 0
        last = frame
        return frames
    }
}
