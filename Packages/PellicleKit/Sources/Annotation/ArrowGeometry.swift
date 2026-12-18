import CoreGraphics

/// Geometry of an arrow's quadratic curve: start, control and end. A straight arrow uses its midpoint as the control.
public enum ArrowGeometry {
    /// The control point that bends an arrow out by about a seventh of its length, to the left of its direction.
    public static func defaultControl(start: CGPoint, end: CGPoint) -> CGPoint {
        let mid = midpoint(start, end)
        let dx = end.x - start.x
        let dy = end.y - start.y
        return CGPoint(x: mid.x + dy * 0.3, y: mid.y - dx * 0.3)
    }

    /// The control point whose curve passes through point halfway along it.
    public static func control(through point: CGPoint, start: CGPoint, end: CGPoint) -> CGPoint {
        let mid = midpoint(start, end)
        return CGPoint(x: 2 * point.x - mid.x, y: 2 * point.y - mid.y)
    }

    /// The point on the curve halfway along it, where the bend handle sits.
    public static func curveMidpoint(_ item: AnnotationItem) -> CGPoint {
        point(at: 0.5, start: item.start, control: control(of: item), end: item.end)
    }

    /// Carries a control point along when an end moves, so the bend keeps its shape relative to the arrow.
    public static func remap(_ control: CGPoint, from old: (CGPoint, CGPoint), to new: (CGPoint, CGPoint)) -> CGPoint {
        let oldVector = CGPoint(x: old.1.x - old.0.x, y: old.1.y - old.0.y)
        let newVector = CGPoint(x: new.1.x - new.0.x, y: new.1.y - new.0.y)
        let oldLengthSquared = oldVector.x * oldVector.x + oldVector.y * oldVector.y
        guard oldLengthSquared > 0 else { return control }
        let relative = CGPoint(x: control.x - old.0.x, y: control.y - old.0.y)
        let along = (relative.x * oldVector.x + relative.y * oldVector.y) / oldLengthSquared
        let across = (relative.y * oldVector.x - relative.x * oldVector.y) / oldLengthSquared
        return CGPoint(
            x: new.0.x + along * newVector.x - across * newVector.y,
            y: new.0.y + along * newVector.y + across * newVector.x
        )
    }

    public static func control(of item: AnnotationItem) -> CGPoint {
        item.control ?? midpoint(item.start, item.end)
    }

    /// Points along the arrow, two for a straight one.
    public static func spine(_ item: AnnotationItem, samples: Int = 32) -> [CGPoint] {
        guard let control = item.control else { return [item.start, item.end] }
        return (0...samples).map { point(at: CGFloat($0) / CGFloat(samples), start: item.start, control: control, end: item.end) }
    }

    static func point(at t: CGFloat, start: CGPoint, control: CGPoint, end: CGPoint) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
        )
    }

    /// Unit direction of travel at t, falling back to the chord where the curve has none.
    static func tangent(at t: CGFloat, start: CGPoint, control: CGPoint, end: CGPoint) -> CGPoint {
        let a = CGPoint(x: control.x - start.x, y: control.y - start.y)
        let b = CGPoint(x: end.x - control.x, y: end.y - control.y)
        var direction = CGPoint(x: 2 * ((1 - t) * a.x + t * b.x), y: 2 * ((1 - t) * a.y + t * b.y))
        if hypot(direction.x, direction.y) < 0.0001 { direction = CGPoint(x: end.x - start.x, y: end.y - start.y) }
        let length = max(hypot(direction.x, direction.y), 0.0001)
        return CGPoint(x: direction.x / length, y: direction.y / length)
    }

    /// The part of the curve between t0 and t1 as a path.
    static func segment(from t0: CGFloat, to t1: CGFloat, start: CGPoint, control: CGPoint, end: CGPoint) -> CGPath {
        func blossom(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            let w0 = (1 - a) * (1 - b), w1 = (1 - a) * b + a * (1 - b), w2 = a * b
            return CGPoint(x: w0 * start.x + w1 * control.x + w2 * end.x, y: w0 * start.y + w1 * control.y + w2 * end.y)
        }
        let path = CGMutablePath()
        path.move(to: blossom(t0, t0))
        path.addQuadCurve(to: blossom(t1, t1), control: blossom(t0, t1))
        return path
    }

    /// Cumulative lengths along evenly spaced samples, for finding t at a distance.
    static func arcLengths(start: CGPoint, control: CGPoint, end: CGPoint, samples: Int = 48) -> [CGFloat] {
        var lengths: [CGFloat] = [0]
        var previous = start
        for index in 1...samples {
            let next = point(at: CGFloat(index) / CGFloat(samples), start: start, control: control, end: end)
            lengths.append(lengths[index - 1] + hypot(next.x - previous.x, next.y - previous.y))
            previous = next
        }
        return lengths
    }

    /// The t that lies the given distance along the curve, from a table made by arcLengths.
    static func t(atDistance distance: CGFloat, in lengths: [CGFloat]) -> CGFloat {
        guard let total = lengths.last, total > 0 else { return 0 }
        let target = min(max(distance, 0), total)
        let samples = lengths.count - 1
        var index = 1
        while index < samples && lengths[index] < target { index += 1 }
        let span = lengths[index] - lengths[index - 1]
        let fraction = span > 0 ? (target - lengths[index - 1]) / span : 0
        return (CGFloat(index - 1) + fraction) / CGFloat(samples)
    }

    static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}

/// Turns a highlighter drag that runs nearly level into one straight horizontal stroke.
public enum HighlighterSnap {
    /// The two ends of the straightened stroke, or nil when the drag isn't level enough to read as a straight line.
    public static func straightened(_ points: [CGPoint], width: CGFloat) -> [CGPoint]? {
        guard points.count >= 2, let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y, sumY: CGFloat = 0
        for point in points {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
            sumY += point.y
        }
        let span = maxX - minX
        let spread = maxY - minY
        guard span >= max(24, width * 1.5), spread <= max(10, width * 0.9), spread <= span * 0.2 else { return nil }
        let y = sumY / CGFloat(points.count)
        let leftToRight = (points.last?.x ?? maxX) >= first.x
        return leftToRight ? [CGPoint(x: minX, y: y), CGPoint(x: maxX, y: y)] : [CGPoint(x: maxX, y: y), CGPoint(x: minX, y: y)]
    }
}

/// Colours picked outside the palette, newest first.
public enum RecentColors {
    public static func adding(_ color: RGBAColor, to list: [RGBAColor], excluding fixed: [RGBAColor] = [], limit: Int = 8) -> [RGBAColor] {
        let opaque = color.withAlpha(1)
        guard !fixed.contains(where: { $0.withAlpha(1).isClose(to: opaque) }) else { return list }
        return Array(([opaque] + list.filter { !$0.isClose(to: opaque) }).prefix(limit))
    }
}

extension RGBAColor {
    /// Same colour to the nearest 8-bit step, ignoring alpha.
    public func isClose(to other: RGBAColor) -> Bool {
        func step(_ value: Double) -> Int { Int((value * 255).rounded()) }
        return step(red) == step(other.red) && step(green) == step(other.green) && step(blue) == step(other.blue)
    }
}
