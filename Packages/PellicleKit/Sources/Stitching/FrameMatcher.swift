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
        /// Rows at the top left out of the search (sticky headers).
        public var topBand: Int
        /// Rows at the bottom left out of the search (sticky footers).
        public var bottomBand: Int
    }

    /// `scrollHint` is how many rows the scroll events say the content moved. It decides when the
    /// pixels can't: a new frame that is blank in its moving band, or a match tied between several
    /// offsets (the tied offset nearest to the hint wins).
    ///
    /// `offset(d)` means row `r` of `next` shows what row `r + d` of `previous` showed, so the
    /// content moved up by `d` rows and `next` reveals `d` new rows above its bottom band.
    ///
    /// Rows that look the same at the same place in both frames are taken as sticky bands and left
    /// out of the search. Plain rows (a solid page footer, say) also look the same while moving, so
    /// `knownBands` (what earlier frames showed) caps the bands, and a failed search is retried with
    /// plain rows trimmed off the inner edges of the bands.
    public static func match(
        _ previous: FrameSignature, _ next: FrameSignature,
        knownBands: (top: Int, bottom: Int)? = nil, scrollHint: Int? = nil, options: Options = Options()
    ) -> Match {
        guard previous.rows == next.rows, previous.columns == next.columns else {
            return Match(result: .noMatch, topBand: 0, bottomBand: 0)
        }
        return previous.values.withUnsafeBufferPointer { a in
            next.values.withUnsafeBufferPointer { b in
                Pair(a: a, b: b, rows: previous.rows, columns: previous.columns, options: options).match(knownBands: knownBands, scrollHint: scrollHint)
            }
        }
    }

    private struct Pair {
        let a: UnsafeBufferPointer<UInt8>
        let b: UnsafeBufferPointer<UInt8>
        let rows: Int
        let columns: Int
        let options: Options

        private var tolerance: Int { Int(options.rowTolerance * Double(columns)) }

        func match(knownBands: (top: Int, bottom: Int)?, scrollHint: Int?) -> Match {
            var top = 0
            while top < rows, same(top, top) { top += 1 }
            var bottom = 0
            while bottom < rows - top, same(rows - 1 - bottom, rows - 1 - bottom) { bottom += 1 }
            if let hinted = blankFrameMatch(scrollHint, bands: knownBands ?? (top, bottom)) { return hinted }
            guard rows - top - bottom >= max(8, rows / 20) else {
                return Match(result: .duplicate, topBand: top, bottomBand: bottom)
            }
            if let knownBands {
                top = min(top, knownBands.top)
                bottom = min(bottom, knownBands.bottom)
            }

            let first = search(top: top, bottom: bottom, scrollHint: scrollHint)
            switch first.result {
            case .offset, .duplicate: return first
            case .noMatch, .ambiguous: break
            }
            var trimmedTop = top
            while trimmedTop > 0, plain(trimmedTop - 1) { trimmedTop -= 1 }
            var trimmedBottom = bottom
            while trimmedBottom > 0, plain(rows - trimmedBottom) { trimmedBottom -= 1 }
            guard trimmedTop != top || trimmedBottom != bottom else { return first }
            let second = search(top: trimmedTop, bottom: trimmedBottom, scrollHint: scrollHint)
            if case .offset = second.result { return second }
            return first
        }

        /// A blank band has nothing to match, so the scroll events are all there is to go on.
        private func blankFrameMatch(_ hint: Int?, bands: (top: Int, bottom: Int)) -> Match? {
            guard let hint, hint > 0 else { return nil }
            var (top, bottom) = bands
            if top + bottom >= rows - 1 { (top, bottom) = (0, 0) }
            var low = UInt8.max
            var high = UInt8.min
            for row in top..<(rows - bottom) {
                for column in 0..<columns {
                    low = min(low, b[row * columns + column])
                    high = max(high, b[row * columns + column])
                }
            }
            guard Int(high) - Int(low) <= 6 else { return nil }
            return Match(result: .offset(min(hint, rows - top - bottom - 1)), topBand: top, bottomBand: bottom)
        }

        private func search(top: Int, bottom: Int, scrollHint: Int?) -> Match {
            let moving = rows - top - bottom
            let minimumOverlap = max(8, Int(Double(moving) * options.minimumOverlap))
            guard moving > minimumOverlap else { return Match(result: .noMatch, topBand: top, bottomBand: bottom) }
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
            var runnerUp = 1.0
            for offset in shares.indices where abs(offset - best) > window {
                runnerUp = min(runnerUp, shares[offset])
            }
            guard runnerUp - shares[best] >= options.ambiguityMargin else {
                let tied = shares.indices.filter { $0 > 0 && shares[$0] <= min(options.matchThreshold, shares[best] + options.ambiguityMargin) }
                if let scrollHint, scrollHint > 0, let nearest = tied.min(by: { abs($0 - scrollHint) < abs($1 - scrollHint) }) {
                    return match(.offset(nearest))
                }
                return match(.ambiguous)
            }
            return match(.offset(best))
        }

        private func same(_ rowA: Int, _ rowB: Int) -> Bool {
            var sum = 0
            let baseA = rowA * columns
            let baseB = rowB * columns
            for column in 0..<columns {
                sum += abs(Int(a[baseA + column]) - Int(b[baseB + column]))
                if sum > tolerance { return false }
            }
            return true
        }

        private func plain(_ row: Int) -> Bool {
            let base = row * columns
            var low = a[base]
            var high = a[base]
            for column in 0..<columns {
                low = min(low, a[base + column])
                high = max(high, a[base + column])
            }
            return Int(high) - Int(low) <= 6
        }
    }
}
