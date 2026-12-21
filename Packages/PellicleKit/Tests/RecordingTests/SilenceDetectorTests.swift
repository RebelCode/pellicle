import Recording
import Testing

struct SilenceDetectorTests {
    @Test func warnsAfterTheWindowOfSilence() {
        var detector = SilenceDetector(window: 5)
        detector.start(at: 0)
        detector.hear(0, at: 1)
        #expect(!detector.isSilent(at: 4.9))
        #expect(detector.isSilent(at: 5))
    }

    @Test func roomNoiseKeepsTheWarningAway() {
        var detector = SilenceDetector(window: 5)
        detector.start(at: 0)
        for tick in 1...20 { detector.hear(0.002, at: Double(tick) * 0.5) }
        #expect(!detector.isSilent(at: 12))
    }

    @Test func soundClearsTheWarning() {
        var detector = SilenceDetector(window: 5)
        detector.start(at: 0)
        #expect(detector.isSilent(at: 6))
        detector.hear(0.3, at: 6)
        #expect(!detector.isSilent(at: 6.5))
        #expect(detector.isSilent(at: 11))
    }

    @Test func noBuffersAtAllCountsAsSilence() {
        var detector = SilenceDetector(window: 5)
        detector.start(at: 10)
        #expect(detector.isSilent(at: 15.1))
    }

    @Test func pauseStopsTheCountAndResumeStartsOver() {
        var detector = SilenceDetector(window: 5)
        detector.start(at: 0)
        detector.pause()
        #expect(!detector.isSilent(at: 30))
        detector.hear(1, at: 30)
        detector.start(at: 40)
        #expect(!detector.isSilent(at: 44))
        #expect(detector.isSilent(at: 45))
    }

    @Test func neverStartedNeverWarns() {
        #expect(!SilenceDetector().isSilent(at: 1000))
    }
}
