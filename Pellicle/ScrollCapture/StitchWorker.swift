import CoreGraphics
import Stitching

nonisolated struct StitchUpdate: Sendable {
    let outcome: ScrollStitcher.Outcome
    let frames: Int
    let height: Int
    let preview: CGImage?
}

/// Runs frame matching and composition off the main thread, one frame at a time.
actor StitchWorker {
    private var stitcher = ScrollStitcher()

    func add(_ frame: CGImage, previewWidth: Int, scrollHint: Int? = nil) -> StitchUpdate {
        let outcome = stitcher.add(frame, scrollHint: scrollHint)
        var preview: CGImage?
        if outcome.isAccepted, stitcher.frameWidth > 0 {
            preview = stitcher.compose(scale: min(1, CGFloat(previewWidth) / CGFloat(stitcher.frameWidth)))
        }
        return StitchUpdate(outcome: outcome, frames: stitcher.frameCount, height: stitcher.height, preview: preview)
    }

    func compose() -> CGImage? {
        stitcher.compose()
    }
}
