import CoreAudio
import Recording
import Testing

struct AudioPeakTests {
    private static let int = kAudioFormatFlagIsSignedInteger
    private static let packed = kAudioFormatFlagIsPacked

    private func peak(_ bytes: [UInt8], bits: UInt32, sampleBytes: UInt32, channels: UInt32 = 2, flags: AudioFormatFlags) -> Float? {
        let format = AudioStreamBasicDescription(
            mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags, mBytesPerPacket: sampleBytes * channels,
            mFramesPerPacket: 1, mBytesPerFrame: sampleBytes * channels, mChannelsPerFrame: channels, mBitsPerChannel: bits, mReserved: 0
        )
        var bytes = bytes
        return bytes.withUnsafeMutableBytes { raw in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
            return withUnsafeMutablePointer(to: &list) { AudioPeak.peak(of: UnsafeMutableAudioBufferListPointer($0), format: format) }
        }
    }

    private func little<T: FixedWidthInteger>(_ values: [T], bytes: Int) -> [UInt8] {
        values.flatMap { value in (0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    }

    @Test func readsPacked24BitFromAWirelessReceiver() throws {
        let level = try #require(peak(little([Int32(0), 2_097_152, -4_194_304, 12], bytes: 3), bits: 24, sampleBytes: 3, flags: Self.int | Self.packed))
        #expect(abs(level - 0.5) < 0.0001)
    }

    @Test func quiet24BitSpeechIsAboveTheSilenceThreshold() throws {
        let speech = try #require(peak(little([Int32(83_886), -80_000], bytes: 3), bits: 24, sampleBytes: 3, flags: Self.int | Self.packed))
        #expect(speech > SilenceDetector.threshold)
        let muted = try #require(peak([UInt8](repeating: 0, count: 600), bits: 24, sampleBytes: 3, flags: Self.int | Self.packed))
        #expect(muted == 0)
    }

    @Test func reads24BitInFourByteContainers() throws {
        let low = try #require(peak(little([Int32(-4_194_304), 0], bytes: 4), bits: 24, sampleBytes: 4, flags: Self.int))
        let high = try #require(peak(little([Int32(-1_073_741_824), 0], bytes: 4), bits: 24, sampleBytes: 4, flags: Self.int | kAudioFormatFlagIsAlignedHigh))
        #expect(abs(low - 0.5) < 0.0001)
        #expect(abs(high - 0.5) < 0.0001)
    }

    @Test func reads16And32BitIntegers() throws {
        let short = try #require(peak(little([Int16(16384), -8192], bytes: 2), bits: 16, sampleBytes: 2, flags: Self.int | Self.packed))
        let long = try #require(peak(little([Int32.min, 0], bytes: 4), bits: 32, sampleBytes: 4, flags: Self.int | Self.packed))
        #expect(abs(short - 0.5) < 0.0001)
        #expect(long == 1)
    }

    @Test func readsFloats() throws {
        let single = try #require(peak(little([Float(-0.25).bitPattern, Float(0.1).bitPattern], bytes: 4), bits: 32, sampleBytes: 4, flags: kAudioFormatFlagIsFloat | Self.packed))
        #expect(single == 0.25)
    }

    @Test func aFormatItCannotReadIsNotSilence() {
        #expect(peak([1, 2, 3, 4], bits: 20, sampleBytes: 2, flags: Self.int) == nil)
        #expect(peak([1, 2, 3, 4, 5, 6], bits: 24, sampleBytes: 3, flags: Self.int | Self.packed | kAudioFormatFlagIsBigEndian) == nil)
    }
}
