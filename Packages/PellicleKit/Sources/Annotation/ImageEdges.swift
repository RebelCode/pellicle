import CoreGraphics

/// Straight edges in an image, the borders of windows, panels and sections, that a crop box can snap to.
public struct ImageEdges: Equatable, Sendable {
    /// x positions of vertical edges, in pixels from the left: an edge at x falls between columns x - 1 and x.
    public var vertical: [CGFloat]
    /// y positions of horizontal edges, in pixels from the top.
    public var horizontal: [CGFloat]

    public init(vertical: [CGFloat] = [], horizontal: [CGFloat] = []) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    /// The edges in points, for an image drawn at scale pixels per point.
    public func inPoints(scale: CGFloat) -> ImageEdges {
        let scale = max(scale, 0.01)
        return ImageEdges(vertical: vertical.map { $0 / scale }, horizontal: horizontal.map { $0 / scale })
    }

    /// Luminance steps of at least this much, out of 255, count as an edge.
    public static let contrast = 22

    /// Finds edges that run unbroken for at least `minimumRun` pixels, by default a twentieth of the image's
    /// shorter side and never under 20. Neighbouring edges within two pixels merge into the strongest.
    public static func detect(in image: CGImage, minimumRun: Int? = nil) -> ImageEdges {
        let width = image.width
        let height = image.height
        guard width >= 3, height >= 3, let gray = grayscale(image) else { return ImageEdges() }
        let run = minimumRun ?? max(20, min(width, height) / 20)

        // Columns: for each boundary x, the longest run of rows with a strong step across it.
        var columnBest = [Int](repeating: 0, count: width)
        var columnRun = [Int](repeating: 0, count: width)
        // Rows: for each boundary y, the longest run of columns with a strong step across it.
        var rowBest = [Int](repeating: 0, count: height)
        gray.withUnsafeBufferPointer { pixels in
            for y in 0..<height {
                let row = y * width
                var across = 0
                for x in 1..<width {
                    if abs(Int(pixels[row + x]) - Int(pixels[row + x - 1])) >= contrast {
                        columnRun[x] += 1
                        if columnRun[x] > columnBest[x] { columnBest[x] = columnRun[x] }
                    } else {
                        columnRun[x] = 0
                    }
                }
                guard y > 0 else { continue }
                let above = row - width
                var best = 0
                for x in 0..<width {
                    if abs(Int(pixels[row + x]) - Int(pixels[above + x])) >= contrast {
                        across += 1
                        if across > best { best = across }
                    } else {
                        across = 0
                    }
                }
                rowBest[y] = best
            }
        }
        return ImageEdges(vertical: strongest(columnBest, minimum: run), horizontal: strongest(rowBest, minimum: run))
    }

    /// Positions whose score reaches the minimum, keeping the best of any cluster within two pixels.
    static func strongest(_ scores: [Int], minimum: Int) -> [CGFloat] {
        var picked: [(position: Int, score: Int)] = []
        for (position, score) in scores.enumerated() where score >= minimum {
            if let last = picked.last, position - last.position <= 2 {
                if score > last.score { picked[picked.count - 1] = (position, score) }
            } else {
                picked.append((position, score))
            }
        }
        return picked.map { CGFloat($0.position) }
    }

    private static func grayscale(_ image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// Pulls a dragged edge onto the nearest guide within reach.
public enum EdgeSnap {
    /// The guide nearest to value, if one is within distance.
    public static func nearest(_ value: CGFloat, in guides: [CGFloat], within distance: CGFloat) -> CGFloat? {
        var best: CGFloat?
        for guide in guides where abs(guide - value) <= distance {
            if best.map({ abs(guide - value) < abs($0 - value) }) ?? true { best = guide }
        }
        return best
    }

    /// How far to shift a span from low to high so whichever of its ends is nearer a guide lands on it.
    public static func shift(low: CGFloat, high: CGFloat, guides: [CGFloat], within distance: CGFloat) -> (offset: CGFloat, guide: CGFloat)? {
        let lowSnap = nearest(low, in: guides, within: distance).map { (offset: $0 - low, guide: $0) }
        let highSnap = nearest(high, in: guides, within: distance).map { (offset: $0 - high, guide: $0) }
        switch (lowSnap, highSnap) {
        case let (low?, high?): return abs(low.offset) <= abs(high.offset) ? low : high
        case let (low?, nil): return low
        case let (nil, high?): return high
        case (nil, nil): return nil
        }
    }
}
