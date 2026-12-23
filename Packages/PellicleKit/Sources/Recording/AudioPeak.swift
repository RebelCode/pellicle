import CoreAudio

public enum AudioPeak {
    /// The loudest sample as a linear level from 0 to 1, or nil when the format can't be read. An unreadable
    /// format isn't silence, so callers must not treat nil as 0.
    public static func peak(of buffers: UnsafeMutableAudioBufferListPointer, format: AudioStreamBasicDescription) -> Float? {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 else { return nil }
        let isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let bytes = Int(format.mBytesPerFrame) / (isInterleaved ? max(1, Int(format.mChannelsPerFrame)) : 1)
        let bits = Int(format.mBitsPerChannel)
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        guard isFloat || format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 else { return nil }
        // A sample narrower than its container sits at the top or the bottom of it.
        let isHighAligned = bits == bytes * 8 || format.mFormatFlags & kAudioFormatFlagIsAlignedHigh != 0

        var peak: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let count = bytes > 0 ? Int(buffer.mDataByteSize) / bytes : 0
            switch (isFloat, bytes, bits) {
            case (true, 4, 32):
                for index in 0..<count { peak = max(peak, abs(data.loadUnaligned(fromByteOffset: index * 4, as: Float.self))) }
            case (true, 8, 64):
                for index in 0..<count { peak = max(peak, Float(abs(data.loadUnaligned(fromByteOffset: index * 8, as: Double.self)))) }
            case (false, 2, 16):
                for index in 0..<count { peak = max(peak, abs(Float(data.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 0x1p15) }
            case (false, 3, 24):
                let raw = data.assumingMemoryBound(to: UInt8.self)
                for index in 0..<count {
                    let sample = Int32(raw[index * 3]) | Int32(raw[index * 3 + 1]) << 8 | Int32(Int8(bitPattern: raw[index * 3 + 2])) << 16
                    peak = max(peak, abs(Float(sample)) / 0x1p23)
                }
            case (false, 4, 24), (false, 4, 32):
                let scale: Float = isHighAligned ? 0x1p31 : 0x1p23
                for index in 0..<count { peak = max(peak, abs(Float(data.loadUnaligned(fromByteOffset: index * 4, as: Int32.self))) / scale) }
            default:
                return nil
            }
        }
        return min(1, peak)
    }
}
