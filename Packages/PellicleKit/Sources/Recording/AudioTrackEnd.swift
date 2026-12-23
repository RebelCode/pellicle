import CoreMedia

/// Places audio buffers on a movie track one after the other. AVAssetWriter plays audio buffers back to back whatever
/// their stamps say, so a hole left in the track pulls everything after it ahead of the picture.
///
/// Consecutive stamps rarely add up exactly: rounding to nanoseconds or to ticks of the host clock puts many a hair
/// before the end of the previous buffer. Anything within half a buffer of the end therefore follows on from it.
public struct AudioTrackEnd: Sendable {
    public struct Placement: Equatable, Sendable {
        public var time: CMTime
        /// How much silence has to be written before the buffer to keep it in step with the picture.
        public var silence: CMTime
    }

    public private(set) var time: CMTime?

    public init() {}

    /// Where a buffer goes, or nil when most of it is already covered, which happens right after a resume.
    public func place(_ start: CMTime, duration: CMTime) -> Placement? {
        guard let time else { return Placement(time: start, silence: .zero) }
        let gap = start - time
        let tolerance = CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2)
        if gap < .zero - tolerance { return nil }
        if gap <= tolerance { return Placement(time: time, silence: .zero) }
        return Placement(time: start, silence: gap)
    }

    /// Call once audio has been written up to this time.
    public mutating func advance(to time: CMTime) {
        self.time = time
    }
}
