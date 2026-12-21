import AppKit

/// The text capture sound: two soft, rising glass notes, set apart from the shutter so a text grab is heard as one.
/// It's synthesised once as a short WAV, so there's no sound file to ship.
enum TextCaptureSound {
    static let sampleRate = 44_100
    /// Each note's pitch in hertz, start in seconds and length in seconds.
    static let notes: [(frequency: Double, start: Double, length: Double)] = [(1318.5, 0, 0.12), (1975.5, 0.07, 0.2)]

    static var duration: Double { notes.map { $0.start + $0.length }.max() ?? 0 }

    static func make() -> NSSound? {
        NSSound(data: wav())
    }

    static func samples() -> [Int16] {
        let count = Int(duration * Double(sampleRate))
        var mix = [Double](repeating: 0, count: count)
        for note in notes {
            let first = Int(note.start * Double(sampleRate))
            let length = Int(note.length * Double(sampleRate))
            for index in 0..<length where first + index < count {
                let t = Double(index) / Double(sampleRate)
                // A 4 ms attack, then an exponential fade; a quiet octave above gives the glassy edge.
                let envelope = min(1, t / 0.004) * exp(-t * 24)
                let tone = sin(2 * .pi * note.frequency * t) + 0.22 * sin(4 * .pi * note.frequency * t)
                mix[first + index] += tone * envelope
            }
        }
        let peak = mix.map(abs).max() ?? 1
        let gain = 0.32 / max(peak, 0.0001)
        return mix.map { Int16(max(-1, min(1, $0 * gain)) * Double(Int16.max)) }
    }

    /// 16-bit mono PCM in a RIFF container.
    static func wav() -> Data {
        let pcm = samples()
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(pcm.count * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(bytes)
        for sample in pcm { append(sample) }
        return data
    }
}
