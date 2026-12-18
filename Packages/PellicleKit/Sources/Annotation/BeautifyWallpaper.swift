import CoreGraphics
import Foundation

/// Soft, many-coloured backgrounds drawn in code, so they stay sharp at any canvas size.
public struct BeautifyWallpaper: Sendable, Identifiable, Equatable {
    struct Glow: Sendable, Equatable {
        /// Centre in unit coordinates of the canvas, top-left origin.
        var x: CGFloat
        var y: CGFloat
        /// Radius as a fraction of the canvas's longer side.
        var radius: CGFloat
        var color: RGBAColor
        /// Horizontal stretch, for oval glows.
        var stretch: CGFloat = 1
    }

    public let id: String
    public let name: String
    let from: RGBAColor
    let to: RGBAColor
    let glows: [Glow]

    public static func named(_ id: String) -> BeautifyWallpaper? {
        all.first { $0.id == id }
    }

    /// Average of the base colours, for deciding what reads on top.
    public var luminance: Double {
        (from.luminance + to.luminance) / 2
    }

    public func draw(in context: CGContext, rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        context.saveGState()
        context.clip(to: rect)
        if let base = CGGradient(colorsSpace: space, colors: [from.cgColor, to.cgColor] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(
                base, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        let reach = max(rect.width, rect.height)
        for glow in glows {
            let alpha = glow.color.alpha
            let colors = [1.0, 0.62, 0.22, 0].map { glow.color.withAlpha(alpha * $0).cgColor }
            guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.38, 0.72, 1]) else { continue }
            context.saveGState()
            context.translateBy(x: rect.minX + glow.x * rect.width, y: rect.minY + glow.y * rect.height)
            context.scaleBy(x: glow.stretch, y: 1)
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: glow.radius * reach, options: [])
            context.restoreGState()
        }
        context.restoreGState()
    }

    /// A rendering at a pixel size, for swatches.
    public func image(width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(in: context, rect: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    public static let all: [BeautifyWallpaper] = [
        BeautifyWallpaper(id: "dawn", name: "Dawn", from: RGBAColor(hex: 0xF6C6B0), to: RGBAColor(hex: 0xD9A8E0), glows: [
            Glow(x: 0.08, y: 0.12, radius: 0.62, color: RGBAColor(hex: 0xFFB48C), stretch: 1.3),
            Glow(x: 0.92, y: 0.18, radius: 0.55, color: RGBAColor(hex: 0xB7A6FA)),
            Glow(x: 0.78, y: 0.96, radius: 0.62, color: RGBAColor(hex: 0xF58FB6), stretch: 1.4),
            Glow(x: 0.18, y: 0.92, radius: 0.48, color: RGBAColor(hex: 0xFFE2B0)),
        ]),
        BeautifyWallpaper(id: "lagoon", name: "Lagoon", from: RGBAColor(hex: 0x0F7C8C), to: RGBAColor(hex: 0x1C3F8F), glows: [
            Glow(x: 0.12, y: 0.18, radius: 0.6, color: RGBAColor(hex: 0x2FD3C2), stretch: 1.3),
            Glow(x: 0.88, y: 0.78, radius: 0.62, color: RGBAColor(hex: 0x4470F0)),
            Glow(x: 0.62, y: 0.04, radius: 0.4, color: RGBAColor(hex: 0x86F2CF, alpha: 0.85), stretch: 1.6),
        ]),
        BeautifyWallpaper(id: "ember", name: "Ember", from: RGBAColor(hex: 0x3A1030), to: RGBAColor(hex: 0x8E2230), glows: [
            Glow(x: 0.2, y: 0.88, radius: 0.66, color: RGBAColor(hex: 0xFF7A3D), stretch: 1.4),
            Glow(x: 0.86, y: 0.18, radius: 0.55, color: RGBAColor(hex: 0xD8367C)),
            Glow(x: 0.04, y: 0.36, radius: 0.38, color: RGBAColor(hex: 0xFFC25E, alpha: 0.8)),
        ]),
        BeautifyWallpaper(id: "aurora", name: "Aurora", from: RGBAColor(hex: 0x07131F), to: RGBAColor(hex: 0x0E1630), glows: [
            Glow(x: 0.3, y: 0.26, radius: 0.36, color: RGBAColor(hex: 0x3BE3A2, alpha: 0.85), stretch: 2.2),
            Glow(x: 0.78, y: 0.5, radius: 0.4, color: RGBAColor(hex: 0x8A5CFF, alpha: 0.8), stretch: 1.5),
            Glow(x: 0.42, y: 0.9, radius: 0.3, color: RGBAColor(hex: 0x22B8F0, alpha: 0.6), stretch: 2.4),
        ]),
        BeautifyWallpaper(id: "dune", name: "Dune", from: RGBAColor(hex: 0xEBCFA6), to: RGBAColor(hex: 0xC98D63), glows: [
            Glow(x: 0.16, y: 0.16, radius: 0.56, color: RGBAColor(hex: 0xF8E4C2), stretch: 1.5),
            Glow(x: 0.92, y: 0.92, radius: 0.6, color: RGBAColor(hex: 0xB45F3C), stretch: 1.3),
            Glow(x: 0.86, y: 0.22, radius: 0.42, color: RGBAColor(hex: 0xF3A86C, alpha: 0.9)),
        ]),
        BeautifyWallpaper(id: "orchard", name: "Orchard", from: RGBAColor(hex: 0xDCEFD3), to: RGBAColor(hex: 0x9FD2B6), glows: [
            Glow(x: 0.14, y: 0.86, radius: 0.58, color: RGBAColor(hex: 0xC6EE8A), stretch: 1.4),
            Glow(x: 0.88, y: 0.14, radius: 0.56, color: RGBAColor(hex: 0x62C09E)),
            Glow(x: 0.5, y: 0.46, radius: 0.36, color: RGBAColor(hex: 0xFFF2B8, alpha: 0.8), stretch: 1.6),
        ]),
        BeautifyWallpaper(id: "nocturne", name: "Nocturne", from: RGBAColor(hex: 0x10162A), to: RGBAColor(hex: 0x1F1A4D), glows: [
            Glow(x: 0.84, y: 0.18, radius: 0.62, color: RGBAColor(hex: 0x4A3FD4, alpha: 0.9), stretch: 1.2),
            Glow(x: 0.12, y: 0.92, radius: 0.56, color: RGBAColor(hex: 0x7A2FDB, alpha: 0.8), stretch: 1.4),
            Glow(x: 0.46, y: 0.5, radius: 0.4, color: RGBAColor(hex: 0x2B4CA8, alpha: 0.6), stretch: 1.8),
        ]),
        BeautifyWallpaper(id: "glacier", name: "Glacier", from: RGBAColor(hex: 0xEAF3FB), to: RGBAColor(hex: 0xC9DCF3), glows: [
            Glow(x: 0.18, y: 0.2, radius: 0.5, color: RGBAColor(hex: 0xFFFFFF), stretch: 1.5),
            Glow(x: 0.86, y: 0.82, radius: 0.6, color: RGBAColor(hex: 0x98C4F1)),
            Glow(x: 0.88, y: 0.1, radius: 0.42, color: RGBAColor(hex: 0xB9B7F6, alpha: 0.85), stretch: 1.3),
        ]),
        BeautifyWallpaper(id: "citrus", name: "Citrus", from: RGBAColor(hex: 0xFFE27A), to: RGBAColor(hex: 0xFFA552), glows: [
            Glow(x: 0.12, y: 0.16, radius: 0.55, color: RGBAColor(hex: 0xD4F27A), stretch: 1.4),
            Glow(x: 0.9, y: 0.88, radius: 0.6, color: RGBAColor(hex: 0xFF7A45), stretch: 1.3),
            Glow(x: 0.88, y: 0.14, radius: 0.36, color: RGBAColor(hex: 0xFF8FB0, alpha: 0.75)),
            Glow(x: 0.3, y: 0.9, radius: 0.4, color: RGBAColor(hex: 0xFFF3B0, alpha: 0.8), stretch: 1.6),
        ]),
        BeautifyWallpaper(id: "graphite", name: "Graphite", from: RGBAColor(hex: 0x2A2D34), to: RGBAColor(hex: 0x454A57), glows: [
            Glow(x: 0.18, y: 0.14, radius: 0.58, color: RGBAColor(hex: 0x6E7584, alpha: 0.85), stretch: 1.5),
            Glow(x: 0.86, y: 0.9, radius: 0.66, color: RGBAColor(hex: 0x1C1F25)),
            Glow(x: 0.9, y: 0.2, radius: 0.34, color: RGBAColor(hex: 0xA3AAB8, alpha: 0.5)),
        ]),
    ]
}
