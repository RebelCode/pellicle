#if DEBUG
import Annotation
import CoreGraphics

/// One of each annotation kind laid out over the image, with beautify on, for screenshots and render checks.
enum EditorDemo {
    static func document(from base: AnnotationDocument) -> AnnotationDocument {
        var document = base
        let w = base.size.width
        let h = base.size.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
        let presets = PaletteColor.presets.map(\.color)
        let coral = presets[0], sunflower = presets[2], fern = presets[3], lagoon = presets[4], indigo = presets[5]
        let width = max(4, (min(w, h) / 160).rounded())
        let font = max(20, (min(w, h) / 18).rounded())

        let check = [p(0.185, 0.17), p(0.195, 0.19), p(0.202, 0.2), p(0.215, 0.17), p(0.23, 0.13)]
        let marker = stride(from: 0.0, through: 1.0, by: 0.1).map { t in p(0.28 + 0.18 * t, 0.183 + 0.003 * sin(t * 9)) }

        document.items = [
            AnnotationItem(kind: .spotlight, start: p(0.255, 0.125), end: p(0.82, 0.31), cornerRadius: 10),
            AnnotationItem(kind: .blur, start: p(0.425, 0.49), end: p(0.645, 0.645), lineWidth: width, cornerRadius: 6),
            AnnotationItem(kind: .pixelate, start: p(0.425, 0.755), end: p(0.645, 0.9), lineWidth: width, cornerRadius: 6),
            AnnotationItem(kind: .highlighter, points: marker, color: sunflower, lineWidth: width),
            AnnotationItem(kind: .rectangle, start: p(0.665, 0.315), end: p(0.745, 0.385), color: lagoon, lineWidth: width, cornerRadius: EditorModel.cornerRadius),
            AnnotationItem(kind: .ellipse, start: p(0.755, 0.33), end: p(0.875, 0.67), color: fern, lineWidth: width),
            AnnotationItem(kind: .arrow, start: p(0.95, 0.9), end: p(0.865, 0.7), color: coral, lineWidth: width + 1),
            AnnotationItem(kind: .line, start: p(0.025, 0.37), end: p(0.2, 0.37), color: indigo, lineWidth: width),
            AnnotationItem(kind: .pen, points: check, color: fern, lineWidth: width + 1),
            AnnotationItem(kind: .text, start: p(0.03, 0.8), color: coral, text: "Ship it", fontSize: font, textBackground: true),
            AnnotationItem(kind: .text, start: p(0.72, 0.91), color: lagoon, text: "Best month", fontSize: font * 0.8),
            AnnotationItem(kind: .counter, start: p(0.255, 0.125), color: coral, lineWidth: width),
            AnnotationItem(kind: .counter, start: p(0.665, 0.315), color: coral, lineWidth: width),
            AnnotationItem(kind: .counter, start: p(0.425, 0.49), color: coral, lineWidth: width),
        ]
        document.style = BeautifyStyle(enabled: true, padding: (min(w, h) / 10).rounded(), background: BeautifyStyle.gradients[0], cornerRadius: 12, shadow: true)
        return document
    }
}
#endif
