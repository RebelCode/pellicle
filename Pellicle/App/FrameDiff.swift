#if DEBUG
import CoreGraphics

/// Pixel comparison of two same-sized frames for the self-tests, where `a` should be `b` under a black dim.
enum FrameDiff {
    struct Result {
        var matches: Bool
        /// The vertical and horizontal pixel offset of `b` that fits `a` best.
        var offset: (dx: Int, dy: Int)
        var summary: String
    }

    /// Compares 16-pixel tiles outside `ignoring` (global top-left points): a tile differs when any channel is more
    /// than 24 levels off. Also looks for a better fit a few pixels across or up to 40 down or up.
    static func compare(_ a: CGImage, _ b: CGImage, dim: Double, scale: CGFloat, ignoring: [CGRect]) -> Result {
        guard a.width == b.width, a.height == b.height else {
            return Result(matches: false, offset: (0, 0), summary: "sizes \(a.width)x\(a.height) and \(b.width)x\(b.height)")
        }
        let pa = pixels(a), pb = pixels(b)
        let width = a.width, height = a.height
        let keep = 1 - dim
        func value(_ data: [UInt8], _ x: Int, _ y: Int, _ c: Int) -> Double { Double(data[(y * width + x) * 4 + c]) }

        func mean(dx: Int, dy: Int) -> Double {
            var total = 0.0, count = 0
            for y in stride(from: 48, to: height - 48, by: 5) {
                for x in stride(from: 16, to: width - 16, by: 7) {
                    for c in 0..<3 { total += abs(value(pa, x, y, c) - value(pb, x + dx, y + dy, c) * keep) }
                    count += 3
                }
            }
            return total / Double(count)
        }
        let atZero = mean(dx: 0, dy: 0)
        var best = (dx: 0, dy: 0, value: atZero)
        for dy in -40...40 where dy != 0 {
            let fit = mean(dx: 0, dy: dy)
            if fit < best.value - 0.5 { best = (0, dy, fit) }
        }
        for dx in -8...8 where dx != 0 {
            let fit = mean(dx: dx, dy: best.dy)
            if fit < best.value - 0.5 { best = (dx, best.dy, fit) }
        }

        let tile = 16
        var tiles = 0, differing: [CGRect] = []
        for ty in stride(from: 0, through: height - tile, by: tile) {
            for tx in stride(from: 0, through: width - tile, by: tile) {
                let rect = CGRect(x: CGFloat(tx) / scale, y: CGFloat(ty) / scale, width: CGFloat(tile) / scale, height: CGFloat(tile) / scale)
                guard !ignoring.contains(where: { $0.intersects(rect) }) else { continue }
                tiles += 1
                var worst = 0.0
                for y in ty..<(ty + tile) {
                    for x in tx..<(tx + tile) {
                        for c in 0..<3 { worst = max(worst, abs(value(pa, x, y, c) - value(pb, x, y, c) * keep)) }
                    }
                }
                if worst > 24 { differing.append(rect) }
            }
        }
        let boxes = merged(differing).prefix(6).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" }
        let summary = String(format: "%d of %d tiles differ; mean %.2f, best fit %.2f at dx %d dy %d px", differing.count, tiles, atZero, best.value, best.dx, best.dy)
            + (boxes.isEmpty ? "" : "; " + boxes.joined(separator: "; "))
        return Result(matches: tiles > 1000 && differing.isEmpty && best.dx == 0 && best.dy == 0, offset: (best.dx, best.dy), summary: summary)
    }

    /// `image` moved down by `pixels`, with black above it.
    static func shifted(_ image: CGImage, down pixels: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: -pixels, width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage()!
    }

    private static func pixels(_ image: CGImage) -> [UInt8] {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return data
    }

    private static func merged(_ rects: [CGRect]) -> [CGRect] {
        var boxes: [CGRect] = []
        for rect in rects {
            if let index = boxes.firstIndex(where: { $0.insetBy(dx: -9, dy: -9).intersects(rect) }) {
                boxes[index] = boxes[index].union(rect)
            } else {
                boxes.append(rect)
            }
        }
        return boxes.sorted { $0.width * $0.height > $1.width * $1.height }
    }
}
#endif
