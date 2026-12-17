/// Finds how far the content moved between two frames of the same scrolling area.
public enum FrameMatcher {
    public struct Options: Sendable {
        /// Largest mean difference per sample (0–255) for two rows to count as the same.
        public var rowTolerance: Double = 2
        /// Share of overlapping rows that may differ at the chosen offset.
        public var matchThreshold: Double = 0.05
        /// How much worse (as a share of rows) any other offset must be for the match to be trusted.
        public var ambiguityMargin: Double = 0.02
        /// Rows that must still overlap, as a share of the moving band.
        public var minimumOverlap: Double = 0.1
        /// Offsets whose mismatch share passes this are not scored any further.
        public var giveUpShare: Double = 0.2

        public init() {}
    }

    public enum Result: Sendable, Equatable {
        case offset(Int)
        case duplicate
        case noMatch
        case ambiguous
    }

    public struct Match: Sendable, Equatable {
        public var result: Result
        /// Rows at the top that were identical in both frames (sticky headers).
        public var topBand: Int
        /// Rows at the bottom that were identical in both frames (sticky footers).
        public var bottomBand: Int
    }

    /// `offset(d)` means row `r` of `next` shows what row `r + d` of `previous` showed, so the
    /// content moved up by `d` rows and `next` reveals `d` new rows above its bottom band.
    public static func match(_ previous: FrameSignature, _ next: FrameSignature, options: Options = Options()) -> Match {
        guard previous.rows == next.rows, previous.columns == next.columns else {
            return Match(result: .noMatch, topBand: 0, bottomBand: 0)
        }
        let rows = previous.rows
        let columns = previous.columns
        let tolerance = Int(options.rowTolerance * Double(columns))

        return previous.values.withUnsafeBufferPointer { a in
            next.values.withUnsafeBufferPointer { b in
                func same(_ rowA: Int, _ rowB: Int) -> Bool {
                    var sum = 0
                    let baseA = rowA * columns
                    let baseB = rowB * columns
                    for column in 0..<columns {
                        sum += abs(Int(a[baseA + column]) - Int(b[baseB + column]))
                        if sum > tolerance { return false }
                    }
                    return true
                }

                var top = 0
                while top < rows, same(top, top) { top += 1 }
                var bottom = 0
                while bottom < rows - top, same(rows - 1 - bottom, rows - 1 - bottom) { bottom += 1 }

                let moving = rows - top - bottom
                guard moving >= max(8, rows / 20) else {
                    return Match(result: .duplicate, topBand: top, bottomBand: bottom)
                }

                let minimumOverlap = max(8, Int(Double(moving) * options.minimumOverlap))
                let maxOffset = moving - minimumOverlap
                var shares = [Double](repeating: 1, count: maxOffset + 1)
                for offset in 0...maxOffset {
                    let overlap = moving - offset
                    let giveUp = Int(Double(overlap) * options.giveUpShare)
                    var mismatches = 0
                    for row in 0..<overlap where !same(top + offset + row, top + row) {
                        mismatches += 1
                        if mismatches > giveUp { break }
                    }
                    shares[offset] = Double(mismatches) / Double(overlap)
                }

                var best = 0
                for offset in shares.indices where shares[offset] < shares[best] { best = offset }
                let match = { (result: Result) in Match(result: result, topBand: top, bottomBand: bottom) }
                guard shares[best] <= options.matchThreshold else { return match(.noMatch) }
                if best == 0 { return match(.duplicate) }

                let window = max(2, moving / 100)
                let runnerUp = shares.indices
                    .filter { abs($0 - best) > window }
                    .map { shares[$0] }
                    .min() ?? 1
                guard runnerUp - shares[best] >= options.ambiguityMargin else { return match(.ambiguous) }
                return match(.offset(best))
            }
        }
    }
}
