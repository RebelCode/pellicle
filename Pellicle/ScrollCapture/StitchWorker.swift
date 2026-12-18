import CoreGraphics
import Stitching

nonisolated struct StitchUpdate: Sendable {
    let outcome: ScrollStitcher.Outcome
    let frames: Int
    /// Stitched pixels along the scrolling direction.
    let length: Int
    let axis: ScrollStitcher.Axis?
    let preview: CGImage?
}

/// Runs frame matching and composition off the main thread, one frame at a time.
actor StitchWorker {
    private var stitcher = ScrollStitcher()

    /// The preview fills `previewBreadth` pixels across the scrolling direction.
    func add(_ frame: CGImage, previewBreadth: Int, scrollHint: Int? = nil, hintAxis: ScrollStitcher.Axis = .vertical) -> StitchUpdate {
        let outcome = stitcher.add(frame, scrollHint: scrollHint, hintAxis: hintAxis)
        var preview: CGImage?
        if outcome.isAccepted, stitcher.frameWidth > 0 {
            let breadth = stitcher.axis == .horizontal ? stitcher.frameHeight : stitcher.frameWidth
            preview = stitcher.compose(scale: min(1, CGFloat(previewBreadth) / CGFloat(breadth)))
        }
        return StitchUpdate(outcome: outcome, frames: stitcher.frameCount, length: stitcher.length, axis: stitcher.axis, preview: preview)
    }

    func compose() -> CGImage? {
        stitcher.compose()
    }
}
