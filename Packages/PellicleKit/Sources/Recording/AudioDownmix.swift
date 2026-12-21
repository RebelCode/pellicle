/// Folds several audio channels into one by averaging them, so a voice that reaches only one input of an
/// interface plays in both ears and stereo music doesn't clip.
public enum AudioDownmix {
    /// Samples laid out frame by frame: L R L R ...
    public static func mono(interleaved samples: [Float], channels: Int) -> [Float] {
        guard channels > 1 else { return samples }
        let frames = samples.count / channels
        var mono = [Float](repeating: 0, count: frames)
        let scale = 1 / Float(channels)
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels { sum += samples[frame * channels + channel] }
            mono[frame] = sum * scale
        }
        return mono
    }

    /// One array of samples per channel.
    public static func mono(planar channels: [[Float]]) -> [Float] {
        guard let first = channels.first else { return [] }
        guard channels.count > 1 else { return first }
        let frames = channels.map(\.count).min() ?? 0
        let scale = 1 / Float(channels.count)
        return (0..<frames).map { frame in
            channels.reduce(Float(0)) { $0 + $1[frame] } * scale
        }
    }
}
