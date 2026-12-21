import CoreGraphics

/// Where a capture's picture sits in a fixed preview tile, such as the Recent Captures menu's.
public enum PreviewTile {
    /// The picture's own shape, held between portrait and a wide strip so a tall scrolling capture still reads as a
    /// picture, fitted to the tile.
    public static func shownSize(pixelWidth: Int, pixelHeight: Int, tile: CGSize, aspects: ClosedRange<CGFloat>) -> CGSize {
        guard pixelWidth > 0, pixelHeight > 0, tile.width > 0, tile.height > 0 else { return tile }
        let aspect = min(max(CGFloat(pixelWidth) / CGFloat(pixelHeight), aspects.lowerBound), aspects.upperBound)
        return aspect >= tile.width / tile.height
            ? CGSize(width: tile.width, height: (tile.width / aspect).rounded())
            : CGSize(width: (tile.height * aspect).rounded(), height: tile.height)
    }

    /// The part of a picture, in pixels from its top-left corner, that fills a shape of the given aspect: all of it
    /// when the shapes match, the top of a picture that is taller, the middle of one that is wider.
    public static func crop(pixelWidth: Int, pixelHeight: Int, to aspect: CGFloat) -> CGRect {
        let width = CGFloat(pixelWidth)
        let height = CGFloat(pixelHeight)
        guard width > 0, height > 0, aspect > 0 else { return .zero }
        if width / height > aspect {
            let cropped = (height * aspect).rounded()
            return CGRect(x: ((width - cropped) / 2).rounded(.down), y: 0, width: cropped, height: height)
        }
        return CGRect(x: 0, y: 0, width: width, height: min(height, (width / aspect).rounded()))
    }
}
