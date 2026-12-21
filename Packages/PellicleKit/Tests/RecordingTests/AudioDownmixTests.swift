import Recording
import Testing

struct AudioDownmixTests {
    @Test func averagesInterleavedChannels() {
        let mono = AudioDownmix.mono(interleaved: [1, 0, 0.5, 0.5, -1, 1], channels: 2)
        #expect(mono == [0.5, 0.5, 0])
    }

    @Test func aVoiceOnOneInputLandsInTheMix() {
        let left: [Float] = [0.4, -0.4, 0.4]
        let mono = AudioDownmix.mono(planar: [left, [0, 0, 0]])
        #expect(mono == [0.2, -0.2, 0.2])
    }

    @Test func fullScaleStereoNeverClips() {
        let mono = AudioDownmix.mono(interleaved: [1, 1, -1, -1], channels: 2)
        #expect(mono.allSatisfy { abs($0) <= 1 })
    }

    @Test func monoInputPassesThrough() {
        #expect(AudioDownmix.mono(interleaved: [0.1, 0.2], channels: 1) == [0.1, 0.2])
        #expect(AudioDownmix.mono(planar: [[0.1, 0.2]]) == [0.1, 0.2])
        #expect(AudioDownmix.mono(planar: []).isEmpty)
    }

    @Test func ignoresATrailingPartialFrame() {
        #expect(AudioDownmix.mono(interleaved: [1, 1, 1], channels: 2) == [1])
    }
}
