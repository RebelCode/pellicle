import Foundation

public enum ExportSizing {
    /// Scales a frame down so its shorter side is at most shortSide, keeping the aspect ratio and never scaling up.
    /// Both sides come out even, which H.264 and HEVC need for 4:2:0 video.
    public static func size(width: Int, height: Int, shortSide: Int?) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        var scale = 1.0
        if let shortSide, shortSide > 0, min(width, height) > shortSide {
            scale = Double(shortSide) / Double(min(width, height))
        }
        return (even(Double(width) * scale), even(Double(height) * scale))
    }

    /// Scales a frame down to at most maxWidth pixels wide, keeping the aspect ratio. Sides needn't be even.
    public static func size(width: Int, height: Int, maxWidth: Int?) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        guard let maxWidth, maxWidth > 0, width > maxWidth else { return (width, height) }
        return (maxWidth, max(1, Int((Double(height) * Double(maxWidth) / Double(width)).rounded())))
    }

    /// Average bit rate for a target of bitsPerPixel at the frame size and rate, floored so tiny clips stay legible.
    public static func bitRate(width: Int, height: Int, frameRate: Double, bitsPerPixel: Double) -> Int {
        let pixels = Double(max(width, 0) * max(height, 0))
        let rate = pixels * max(frameRate, 1) * max(bitsPerPixel, 0)
        return max(500_000, Int(rate.rounded()))
    }

    private static func even(_ value: Double) -> Int {
        max(2, Int((value / 2).rounded()) * 2)
    }
}
