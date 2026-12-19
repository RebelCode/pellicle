import CoreGraphics

/// Size labels. Anything that describes a file (Quick Access, editor, History, the menu) shows pixels;
/// anything that describes live screen area (selection overlay, recording setup) shows points.
public enum Dimensions {
    /// A file's size, from its pixel width and height: "1280 × 800".
    public static func pixels(_ width: Int, _ height: Int) -> String {
        "\(width) × \(height)"
    }

    /// A screen area, rounded to whole points: "640 × 400".
    public static func points(_ size: CGSize) -> String {
        pixels(Int(size.width.rounded()), Int(size.height.rounded()))
    }

    /// "@2x" when a file holds a whole number of pixels per point above one, so a 1280 × 800 capture of a
    /// 640 × 400 selection explains itself. Nil at 1x or a fractional scale.
    public static func scaleSuffix(pixelWidth: Int, pointWidth: CGFloat) -> String? {
        guard pointWidth > 0 else { return nil }
        let scale = CGFloat(pixelWidth) / pointWidth
        let whole = scale.rounded()
        guard whole >= 2, abs(scale - whole) < 0.01 else { return nil }
        return "@\(Int(whole))x"
    }
}
