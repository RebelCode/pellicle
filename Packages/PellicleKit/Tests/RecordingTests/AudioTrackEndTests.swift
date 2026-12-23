import CoreMedia
import Recording
import Testing

private func ns(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 1_000_000_000) }
private func samples(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 48_000) }

/// Feeds buffers through the track the way the recorder does.
private func write(_ starts: [CMTime], duration: CMTime) -> (written: Int, silence: Double, end: Double, worstOffset: Double) {
    var track = AudioTrackEnd()
    var written = 0
    var silence = 0.0
    var worst = 0.0
    for start in starts {
        guard let placement = track.place(start, duration: duration) else { continue }
        written += 1
        silence += placement.silence.seconds
        worst = max(worst, abs((placement.time - start).seconds))
        track.advance(to: placement.time + duration)
    }
    return (written, silence, track.time?.seconds ?? 0, worst)
}

/// The rule this replaced: skip any buffer stamped before the end of the one before it.
private func writtenByStrictRule(_ starts: [CMTime], duration: CMTime) -> Int {
    var end: CMTime?
    var written = 0
    for start in starts {
        if let end, start < end { continue }
        written += 1
        end = start + duration
    }
    return written
}

@Suite struct AudioTrackEndTests {
    /// A 48 kHz microphone on a timeline that starts at a nanosecond stamp, as recorded.
    @Test func keepsBuffersAnHourOfRoundingApart() {
        var timeline = PauseTimeline()
        timeline.begin(at: ns(11_905_443_511_708))
        let starts = (0..<337_500).compactMap { timeline.map(samples(571_464_533 + Int64($0) * 512)) }
        #expect(starts.count == 337_500)
        let result = write(starts, duration: samples(512))
        #expect(result.written == 337_500)
        #expect(result.silence == 0)
        #expect(abs(result.end - starts[0].seconds - 3_600) < 0.001)
        #expect(result.worstOffset < 0.001)
        let strict = writtenByStrictRule(starts, duration: samples(512))
        #expect(strict == 225_000, "control: the old rule loses a third, kept \(strict)")
    }

    /// System audio stamps wobble by one tick of the 24 MHz host clock.
    @Test func keepsBuffersStampedATickEarly() {
        let starts = (0..<500).map { ns(6_179_958 + Int64($0) * 20_000_000 - ($0 % 4 == 3 ? 41 : 0)) }
        let result = write(starts, duration: samples(960))
        #expect(result.written == 500)
        #expect(result.silence == 0)
        let strict = writtenByStrictRule(starts, duration: samples(960))
        #expect(strict == 375, "control: the old rule loses one in four, kept \(strict)")
    }

    @Test func skipsTheOverlapAfterAResume() throws {
        var track = AudioTrackEnd()
        track.advance(to: samples(960))
        #expect(track.place(samples(100), duration: samples(960)) == nil)
        let next = try #require(track.place(samples(1_060), duration: samples(960)))
        #expect(next.time == samples(960) && next.silence == .zero)
    }

    @Test func fillsARealGap() throws {
        var track = AudioTrackEnd()
        track.advance(to: samples(960))
        let placement = try #require(track.place(samples(2_880), duration: samples(960)))
        #expect(placement.time == samples(2_880) && placement.silence == samples(1_920))
    }

    @Test func manyPausesNeverDriftPastHalfABuffer() {
        var timeline = PauseTimeline()
        timeline.begin(at: ns(100_000_000_000))
        for index in 0..<200 {
            let at = 101_000_000_000 + Int64(index) * 1_003_700_000
            timeline.pause(at: ns(at))
            timeline.resume(at: ns(at + 317_300_000))
        }
        let starts = (0..<15_000).compactMap { timeline.map(ns(100_000_000_000 + Int64($0) * 20_000_000)) }
        let result = write(starts, duration: samples(960))
        #expect(result.written > 10_000 && result.written < starts.count)
        #expect(result.worstOffset <= 0.01)
        #expect(abs(result.end - (starts.last?.seconds ?? 0)) < 0.031)
    }

    @Test func startsWhereTheFirstBufferIs() throws {
        let placement = try #require(AudioTrackEnd().place(samples(77), duration: samples(960)))
        #expect(placement.time == samples(77) && placement.silence == .zero)
    }
}
