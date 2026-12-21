import CoreGraphics

/// The window edges a selection can snap to while it's drawn, resized or moved. Only the parts of each edge that
/// are on show count: a window in front hides the stretch of a back window's edge it covers.
public struct SnapGuides: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        /// A line at a fixed x, which the left and right sides of a selection snap to.
        case vertical
        /// A line at a fixed y, for the top and bottom sides.
        case horizontal
    }

    public struct Guide: Equatable, Sendable {
        public let axis: Axis
        public let position: CGFloat
        public let span: ClosedRange<CGFloat>

        public init(axis: Axis, position: CGFloat, span: ClosedRange<CGFloat>) {
            self.axis = axis
            self.position = position
            self.span = span
        }
    }

    /// Distance in points within which an edge pulls the selection onto it.
    public static let threshold: CGFloat = 8

    public let guides: [Guide]

    public init(guides: [Guide]) {
        self.guides = guides
    }

    /// `frames` in front-to-back order, as the window server lists windows. `extra` rects, such as a display's
    /// usable area under the menu bar and above the Dock, add their edges behind every window.
    public init(frontToBack frames: [CGRect], extra: [CGRect] = []) {
        var guides: [Guide] = []
        for (index, frame) in frames.enumerated() where frame.width > 0 && frame.height > 0 {
            let front = frames[..<index]
            for x in [frame.minX, frame.maxX] {
                let covers = front.filter { $0.minX < x && x < $0.maxX }.map { $0.minY...$0.maxY }
                guides += Self.visible(frame.minY...frame.maxY, minus: covers).map { Guide(axis: .vertical, position: x, span: $0) }
            }
            for y in [frame.minY, frame.maxY] {
                let covers = front.filter { $0.minY < y && y < $0.maxY }.map { $0.minX...$0.maxX }
                guides += Self.visible(frame.minX...frame.maxX, minus: covers).map { Guide(axis: .horizontal, position: y, span: $0) }
            }
        }
        for rect in extra where rect.width > 0 && rect.height > 0 {
            guides += [rect.minX, rect.maxX].map { Guide(axis: .vertical, position: $0, span: rect.minY...rect.maxY) }
            guides += [rect.minY, rect.maxY].map { Guide(axis: .horizontal, position: $0, span: rect.minX...rect.maxX) }
        }
        self.guides = guides
    }

    /// The nearest guide on `axis` within `threshold` of `value` whose span reaches `along`; the front one wins a tie.
    public func guide(near value: CGFloat, axis: Axis, along: ClosedRange<CGFloat>, threshold: CGFloat = Self.threshold) -> Guide? {
        var best: (guide: Guide, distance: CGFloat)?
        for guide in guides where guide.axis == axis {
            let distance = abs(guide.position - value)
            guard distance <= threshold, guide.span.lowerBound <= along.upperBound + threshold,
                  guide.span.upperBound >= along.lowerBound - threshold else { continue }
            if best == nil || distance < best!.distance { best = (guide, distance) }
        }
        return best?.guide
    }

    /// `point` pulled onto the nearest guides. `spanX` and `spanY` are the stretch of the selection's sides that move
    /// with the point, so an edge only snaps to a window it runs alongside. nil spans leave that coordinate alone.
    public func snap(_ point: CGPoint, spanX: ClosedRange<CGFloat>?, spanY: ClosedRange<CGFloat>?, threshold: CGFloat = Self.threshold) -> (point: CGPoint, guides: [Guide]) {
        var point = point
        var used: [Guide] = []
        if let spanY, let guide = guide(near: point.x, axis: .vertical, along: spanY, threshold: threshold) {
            point.x = guide.position
            used.append(guide)
        }
        if let spanX, let guide = guide(near: point.y, axis: .horizontal, along: spanX, threshold: threshold) {
            point.y = guide.position
            used.append(guide)
        }
        return (point, used)
    }

    /// The nudge that lines the nearest side of a moved `rect` up with a guide on each axis, and the guides it used.
    public func snapMove(_ rect: CGRect, horizontally: Bool = true, vertically: Bool = true, threshold: CGFloat = Self.threshold) -> (offset: CGVector, guides: [Guide]) {
        func nearest(_ sides: [CGFloat], axis: Axis, along: ClosedRange<CGFloat>) -> (delta: CGFloat, guide: Guide)? {
            sides.compactMap { side in guide(near: side, axis: axis, along: along, threshold: threshold).map { ($0.position - side, $0) } }
                .min { abs($0.0) < abs($1.0) }
        }
        var offset = CGVector.zero
        var used: [Guide] = []
        if horizontally, let hit = nearest([rect.minX, rect.maxX], axis: .vertical, along: rect.minY...rect.maxY) {
            offset.dx = hit.delta
            used.append(hit.guide)
        }
        if vertically, let hit = nearest([rect.minY, rect.maxY], axis: .horizontal, along: rect.minX...rect.maxX) {
            offset.dy = hit.delta
            used.append(hit.guide)
        }
        return (offset, used)
    }

    /// `full` with every covered stretch taken out, keeping pieces long enough to line anything up with.
    static func visible(_ full: ClosedRange<CGFloat>, minus covers: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        var pieces = [full]
        for cover in covers {
            pieces = pieces.flatMap { piece -> [ClosedRange<CGFloat>] in
                guard cover.lowerBound < piece.upperBound, cover.upperBound > piece.lowerBound else { return [piece] }
                var kept: [ClosedRange<CGFloat>] = []
                if cover.lowerBound > piece.lowerBound { kept.append(piece.lowerBound...cover.lowerBound) }
                if cover.upperBound < piece.upperBound { kept.append(cover.upperBound...piece.upperBound) }
                return kept
            }
        }
        return pieces.filter { $0.upperBound - $0.lowerBound >= 4 }
    }
}
