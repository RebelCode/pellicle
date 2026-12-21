import CoreGraphics

/// How a capture sits on paper: turned to match its shape, at its on-screen size, shrunk only when it doesn't fit.
public enum PrintLayout {
    public enum Orientation: Equatable, Sendable {
        case portrait, landscape
    }

    /// Landscape for images wider than tall, so a wide screenshot fills the page instead of a strip across its top.
    public static func orientation(pixelWidth: Int, pixelHeight: Int) -> Orientation {
        pixelWidth > pixelHeight ? .landscape : .portrait
    }

    /// The printed size in points: the image's point size (pixels over scale), scaled down to fit the printable area
    /// at its own aspect ratio and never scaled up.
    public static func printedSize(pixelWidth: Int, pixelHeight: Int, scale: CGFloat, printable: CGSize) -> CGSize {
        guard pixelWidth > 0, pixelHeight > 0 else { return .zero }
        let scale = scale.isFinite && scale > 0 ? scale : 1
        let natural = CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
        guard printable.width > 0, printable.height > 0 else { return natural }
        let fit = min(1, printable.width / natural.width, printable.height / natural.height)
        return CGSize(width: (natural.width * fit).rounded(.down), height: (natural.height * fit).rounded(.down))
    }
}
