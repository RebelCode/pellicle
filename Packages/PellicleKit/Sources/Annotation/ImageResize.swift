import CoreGraphics

/// The editor's Resize: the exported image scaled to a size typed in pixels or picked as a percentage.
public enum ImageResize {
    /// From a twentieth of the size to eight times it.
    public static let scaleRange: ClosedRange<CGFloat> = 0.05...8
    /// The largest side an export may be resized to.
    public static let maxSide: CGFloat = 16_384

    public static let percentages: [Int] = [25, 50, 75, 100, 150, 200]

    /// The pixel size an image of `base` pixels comes out at, never under one pixel.
    public static func pixels(base: CGSize, scale: CGSize) -> CGSize {
        CGSize(width: max(1, (base.width * scale.width).rounded()), height: max(1, (base.height * scale.height).rounded()))
    }

    /// The scale that gives a typed width; with the aspect kept, the height follows it.
    public static func scale(width: CGFloat, base: CGSize, current: CGSize, keepsAspect: Bool) -> CGSize {
        guard base.width > 0, width.isFinite else { return current }
        let x = clamp(min(max(width, 1), maxSide) / base.width)
        return keepsAspect ? uniform(x, base: base) : CGSize(width: x, height: current.height)
    }

    /// The scale that gives a typed height; with the aspect kept, the width follows it.
    public static func scale(height: CGFloat, base: CGSize, current: CGSize, keepsAspect: Bool) -> CGSize {
        guard base.height > 0, height.isFinite else { return current }
        let y = clamp(min(max(height, 1), maxSide) / base.height)
        return keepsAspect ? uniform(y, base: base) : CGSize(width: current.width, height: y)
    }

    public static func scale(percent: Int) -> CGSize {
        let factor = clamp(CGFloat(percent) / 100)
        return CGSize(width: factor, height: factor)
    }

    /// The scale that brings a Retina image down to one pixel per point.
    public static func standardResolution(pixelsPerPoint: CGFloat) -> CGSize {
        let factor = clamp(1 / max(pixelsPerPoint, 1))
        return CGSize(width: factor, height: factor)
    }

    /// The percentage a uniform scale reads as, or nil when the sides are scaled apart.
    public static func percent(of scale: CGSize) -> Int? {
        guard abs(scale.width - scale.height) < 0.0005 else { return nil }
        return Int((scale.width * 100).rounded())
    }

    private static func uniform(_ factor: CGFloat, base: CGSize) -> CGSize {
        // Neither side may pass the largest size, and both stay at least a pixel.
        let longest = max(base.width, base.height)
        let capped = longest * factor > maxSide ? maxSide / longest : factor
        let factor = clamp(capped)
        return CGSize(width: factor, height: factor)
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, scaleRange.lowerBound), scaleRange.upperBound)
    }
}
