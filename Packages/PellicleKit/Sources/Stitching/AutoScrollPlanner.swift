/// Decides each step of an automatic scrolling capture from what the stitcher made of the last
/// frame: how far to scroll and which way, when to give lazy content a moment to load, and when
/// to stop. It never touches the screen, so every decision can be checked without scrolling anything.
public struct AutoScrollPlanner: Sendable {
    public enum Stop: Sendable, Equatable {
        /// The content stopped moving after it had moved: the end was reached.
        case reachedEnd
        /// Nothing moved in either direction, so there was nothing to scroll.
        case noProgress
        /// Frames kept arriving that couldn't be placed, even after backing up.
        case lostTrack
        /// The capture reached its length limit.
        case limit
    }

    public enum Step: Sendable, Equatable {
        /// Scroll by `points` along `axis` (negative backs up), wait `settle` seconds, then grab a frame.
        case scroll(axis: ScrollStitcher.Axis, points: Double, settle: Double)
        case stop(Stop)
    }

    public static let settle = 0.12
    public static let loadingWait = 0.6
    static let minimumStep = 40.0
    static let maximumSteps = 600

    private let viewport: (width: Double, height: Double)
    private var axis: ScrollStitcher.Axis
    private var axisKnown: Bool
    private var step: Double
    /// Points scrolled since the last frame that was placed.
    private var sinceAccepted = 0.0
    private var moved = false
    private var unchanged = 0
    private var lost = 0
    private var steps = 0

    /// `viewport` is the scrolling area in points. `axis` is the direction already known from frames
    /// the person scrolled by hand; without one, down is tried first, then right.
    public init(viewport width: Double, _ height: Double, axis: ScrollStitcher.Axis? = nil) {
        viewport = (width, height)
        self.axis = axis ?? .vertical
        axisKnown = axis != nil
        step = Self.stride(for: self.axis, in: (width, height))
    }

    public var currentAxis: ScrollStitcher.Axis { axis }

    /// Just over half the visible extent: frames overlap well, and few steps cover the page.
    private static func stride(for axis: ScrollStitcher.Axis, in viewport: (width: Double, height: Double)) -> Double {
        max(minimumStep, ((axis == .vertical ? viewport.height : viewport.width) * 0.55).rounded())
    }

    /// The first step, before any frame after the first has been grabbed.
    public mutating func start() -> Step {
        scroll(step, settle: Self.settle)
    }

    /// The next step after a frame was grabbed. `length` is the stitched length in pixels and
    /// `limit` the longest capture allowed.
    public mutating func next(after outcome: ScrollStitcher.Outcome, length: Int, limit: Int, stitcherAxis: ScrollStitcher.Axis?) -> Step {
        if length >= limit { return .stop(.limit) }
        steps += 1
        if steps >= Self.maximumSteps { return .stop(moved ? .reachedEnd : .noProgress) }
        if let stitcherAxis, !axisKnown {
            axisKnown = true
            if stitcherAxis != axis {
                axis = stitcherAxis
                step = Self.stride(for: axis, in: viewport)
            }
        }

        switch outcome {
        case .appended, .started:
            sinceAccepted = 0
            moved = true
            unchanged = 0
            lost = 0
            return scroll(step, settle: Self.settle)
        case .duplicate:
            unchanged += 1
            lost = 0
            // One more try after a pause, for pages that load more content as the end comes into view.
            if unchanged == 1 { return scroll(step, settle: Self.loadingWait) }
            if !moved, !axisKnown, axis == .vertical {
                axis = .horizontal
                step = Self.stride(for: axis, in: viewport)
                unchanged = 0
                return scroll(step, settle: Self.settle)
            }
            return .stop(moved ? .reachedEnd : .noProgress)
        case .noMatch, .ambiguous:
            lost += 1
            unchanged = 0
            if lost > 3 || step <= Self.minimumStep { return .stop(.lostTrack) }
            // The last step went past what the previous frame overlaps; back up half of it and go on in smaller steps.
            let back = -(sinceAccepted / 2).rounded()
            step = max(Self.minimumStep, (step / 2).rounded())
            return scroll(back, settle: Self.settle)
        case .sizeMismatch, .unreadable:
            return .stop(.lostTrack)
        }
    }

    private mutating func scroll(_ points: Double, settle: Double) -> Step {
        sinceAccepted += points
        return .scroll(axis: axis, points: points, settle: settle)
    }
}
