import CoreGraphics

/// A grayscale summary of a frame: every row keeps its full vertical resolution, but its pixels
/// are averaged into a few column bins. Comparing two signatures row by row is far cheaper than
/// comparing pixels and still pins down vertical offsets to the exact row.
public struct FrameSignature: Sendable {
    public let rows: Int
    public let columns: Int
    let values: [UInt8]

    public init?(image: CGImage, columns requested: Int = 32, ignoredTrailingFraction: Double = 0.03) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        var gray = [UInt8](repeating: 0, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Overlay scroll bars sit at the trailing edge and move while scrolling; leave them out.
        let usable = max(1, width - Int(Double(width) * ignoredTrailingFraction))
        let columns = max(1, min(requested, usable))
        let bounds = (0...columns).map { $0 * usable / columns }
        var values = [UInt8](repeating: 0, count: columns * height)
        gray.withUnsafeBufferPointer { source in
            values.withUnsafeMutableBufferPointer { target in
                for row in 0..<height {
                    let base = row * width
                    for column in 0..<columns {
                        var sum = 0
                        for x in bounds[column]..<bounds[column + 1] {
                            sum += Int(source[base + x])
                        }
                        target[row * columns + column] = UInt8(sum / (bounds[column + 1] - bounds[column]))
                    }
                }
            }
        }
        self.rows = height
        self.columns = columns
        self.values = values
    }
}
