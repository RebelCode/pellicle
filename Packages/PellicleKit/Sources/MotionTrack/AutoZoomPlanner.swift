import CoreGraphics
import Foundation

/// Turns the clicks in a recording into zoom segments: clicks close in time and place make one cluster, and
/// each cluster gets a segment that starts a little before its first click and holds a while after its last.
public enum AutoZoomPlanner {
    public struct Options: Equatable, Sendable {
        public var depth: Double
        /// Clicks further apart than this start a new cluster.
        public var clusterGap: Double
        /// How far, as a fraction of the frame, a click can be from its cluster's centre.
        public var radius: Double
        public var lead: Double
        public var hold: Double
        public var minimumLength: Double
        /// The part of the zoomed picture a cluster's clicks may spread over, so all of them stay in view.
        public var fill: Double

        public init(depth: Double = 2, clusterGap: Double = 2.5, radius: Double = 0.22, lead: Double = 0.9, hold: Double = 1.6,
                    minimumLength: Double = 2.2, fill: Double = 0.7) {
            self.depth = depth
            self.clusterGap = clusterGap
            self.radius = radius
            self.lead = lead
            self.hold = hold
            self.minimumLength = minimumLength
            self.fill = fill
        }
    }

    public static func segments(clicks: [CursorClick], duration: Double, options: Options = Options()) -> [ZoomSegment] {
        guard duration > 0 else { return [] }
        let clusters = cluster(clicks.filter { $0.time >= 0 && $0.time <= duration && (0...1).contains($0.x) && (0...1).contains($0.y) }
            .sorted { $0.time < $1.time }, options: options)
        var segments: [ZoomSegment] = []
        for (index, cluster) in clusters.enumerated() {
            let first = cluster[0].time, last = cluster[cluster.count - 1].time
            var start = first - options.lead
            var end = last + options.hold
            if end - start < options.minimumLength {
                let pad = (options.minimumLength - (end - start)) / 2
                start -= pad
                end += pad
            }
            // Neighbouring clusters split the time between them at the midpoint of the quiet stretch.
            if index > 0, let previous = clusters[index - 1].last {
                start = max(start, (previous.time + first) / 2)
            }
            if index + 1 < clusters.count {
                end = min(end, (last + clusters[index + 1][0].time) / 2)
            }
            start = max(0, start)
            end = min(duration, end)
            guard end - start >= 0.4 else { continue }
            let xs = cluster.map(\.x), ys = cluster.map(\.y)
            let spread = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
            let fit = spread > 0 ? options.fill / spread : options.depth
            let depth = min(max(min(options.depth, fit), ZoomSegment.depthRange.lowerBound), ZoomSegment.depthRange.upperBound)
            let focus = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
            segments.append(ZoomSegment(start: start, end: end, depth: depth, focus: focus, isAuto: true))
        }
        return segments
    }

    static func cluster(_ clicks: [CursorClick], options: Options) -> [[CursorClick]] {
        var clusters: [[CursorClick]] = []
        for click in clicks {
            if var current = clusters.last, let last = current.last, click.time - last.time <= options.clusterGap {
                let centerX = current.map(\.x).reduce(0, +) / Double(current.count)
                let centerY = current.map(\.y).reduce(0, +) / Double(current.count)
                if hypot(click.x - centerX, click.y - centerY) <= options.radius {
                    current.append(click)
                    clusters[clusters.count - 1] = current
                    continue
                }
            }
            clusters.append([click])
        }
        return clusters
    }
}
