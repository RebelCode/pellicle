import CoreGraphics

/// Fits a straight highlighter stroke to the line of text it was drawn over: the band takes the line's height and sits
/// on its centre, and ends drawn near the line's edges land on them.
public enum TextLineFit {
    public struct Fit: Equatable, Sendable {
        public var points: [CGPoint]
        public var height: CGFloat
    }

    /// Band height over the text line's box, which Vision draws close around the letters.
    public static let padding: CGFloat = 1.12

    /// `stroke` is the straightened stroke, `lines` the text line boxes, both in document points with y down.
    /// Returns nil when the stroke isn't level or no line sits under it.
    public static func fit(_ stroke: [CGPoint], width: CGFloat, lines: [CGRect]) -> Fit? {
        guard let first = stroke.first, let last = stroke.last, stroke.count >= 2 else { return nil }
        let minX = min(first.x, last.x)
        let maxX = max(first.x, last.x)
        let length = maxX - minX
        guard length >= 4, abs(last.y - first.y) <= max(2, length * 0.02) else { return nil }
        let y = (first.y + last.y) / 2

        let candidates = lines.filter { line in
            guard line.width > 0, line.height > 0 else { return false }
            let overlap = min(maxX, line.maxX) - max(minX, line.minX)
            guard overlap >= min(length, line.width) * 0.3 else { return false }
            return abs(line.midY - y) <= max(line.height * 0.6, width / 2)
        }
        guard let line = candidates.min(by: { abs($0.midY - y) < abs($1.midY - y) }) else { return nil }

        let height = line.height * padding
        // Ends within a band's height of the line's edges snap to them; the round caps then reach just past the text.
        let snap = height
        var start = minX
        var end = maxX
        if abs(start - line.minX) <= snap { start = line.minX }
        if abs(end - line.maxX) <= snap { end = line.maxX }
        let leftToRight = first.x <= last.x
        let a = CGPoint(x: leftToRight ? start : end, y: line.midY)
        let b = CGPoint(x: leftToRight ? end : start, y: line.midY)
        return Fit(points: [a, b], height: height)
    }
}
