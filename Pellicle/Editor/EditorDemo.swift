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
            AnnotationItem(kind: .rectangle, start: p(0.665, 0.315), end: p(0.745, 0.385), color: lagoon, lineWidth: width, cornerRadius: 8),
            AnnotationItem(kind: .ellipse, start: p(0.755, 0.33), end: p(0.875, 0.67), color: fern, lineWidth: width),
            AnnotationItem(kind: .arrow, start: p(0.95, 0.9), end: p(0.865, 0.7), color: coral, lineWidth: width + 1),
            AnnotationItem(kind: .line, start: p(0.025, 0.37), end: p(0.2, 0.37), color: indigo, lineWidth: width),
            AnnotationItem(kind: .pen, points: check, color: fern, lineWidth: width + 1),
            AnnotationItem(kind: .text, start: p(0.03, 0.8), color: coral, text: "Ship it", fontSize: font, textStyle: .pill),
            AnnotationItem(kind: .text, start: p(0.72, 0.91), color: lagoon, text: "Best month", fontSize: font * 0.8),
            AnnotationItem(kind: .counter, start: p(0.255, 0.125), color: coral, lineWidth: width),
            AnnotationItem(kind: .counter, start: p(0.665, 0.315), color: coral, lineWidth: width),
            AnnotationItem(kind: .counter, start: p(0.425, 0.49), color: coral, lineWidth: width),
        ]
        document.style = BeautifyStyle(enabled: true, padding: (min(w, h) / 10).rounded(), background: BeautifyStyle.gradients[0], cornerRadius: 12, shadow: true)
        return document
    }

    /// The seven text styles in two columns, for checking the style picker.
    static func textStyles(from base: AnnotationDocument) -> AnnotationDocument {
        var document = base
        let w = base.size.width
        let h = base.size.height
        let presets = PaletteColor.presets.map(\.color)
        let font = max(20, (min(w, h) / 16).rounded())
        let styles: [(AnnotationItem.TextStyle, RGBAColor, String)] = [
            (.plain, presets[5], "Plain"), (.shadowed, presets[7], "Shadow"), (.outlined, presets[7], "Outlined"),
            (.pill, presets[0], "Label"), (.marker, presets[2], "Marker"), (.boxed, presets[4], "Box"), (.caption, presets[2], "Caption"),
        ]
        document.items = styles.enumerated().map { index, entry in
            let column = CGFloat(index / 4), row = CGFloat(index % 4)
            return AnnotationItem(
                kind: .text, start: CGPoint(x: w * (0.08 + column * 0.45), y: h * (0.1 + row * 0.21)),
                color: entry.1, text: entry.2, fontSize: font, textStyle: entry.0
            )
        }
        return document
    }

    /// Every arrow, text and counter style side by side, for checking the style options.
    static func styles(from base: AnnotationDocument) -> AnnotationDocument {
        var document = base
        let w = base.size.width
        let h = base.size.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
        let presets = PaletteColor.presets.map(\.color)
        let coral = presets[0], sunflower = presets[2], fern = presets[3], lagoon = presets[4], indigo = presets[5], snow = presets[7], ink = presets[8]
        let width = max(4, (min(w, h) / 160).rounded())
        let font = max(20, (min(w, h) / 20).rounded())

        document.items = [
            AnnotationItem(kind: .highlighter, points: [p(0.05, 0.08), p(0.3, 0.08)], color: sunflower, lineWidth: width),
            AnnotationItem(kind: .arrow, start: p(0.05, 0.2), end: p(0.3, 0.2), color: coral, lineWidth: width + 1),
            AnnotationItem(kind: .arrow, start: p(0.05, 0.3), end: p(0.3, 0.3), color: coral, lineWidth: width, arrowStyle: .filled),
            AnnotationItem(kind: .arrow, start: p(0.05, 0.4), end: p(0.3, 0.4), color: coral, lineWidth: width, arrowStyle: .double),
            AnnotationItem(kind: .arrow, start: p(0.05, 0.5), end: p(0.3, 0.5), color: coral, lineWidth: width, arrowStyle: .dot, dash: .dashed),
            AnnotationItem(kind: .arrow, start: p(0.05, 0.85), end: p(0.32, 0.62), color: indigo, lineWidth: width + 1, control: p(0.08, 0.6)),
            AnnotationItem(kind: .arrow, start: p(0.36, 0.9), end: p(0.52, 0.7), color: fern, lineWidth: width, arrowStyle: .filled, control: p(0.48, 0.92), dash: .dotted),
            AnnotationItem(kind: .rectangle, start: p(0.38, 0.06), end: p(0.6, 0.26), color: lagoon, lineWidth: width, cornerRadius: 16, dash: .dashed),
            AnnotationItem(kind: .ellipse, start: p(0.64, 0.06), end: p(0.94, 0.26), color: fern, lineWidth: width, dash: .dotted),
            AnnotationItem(kind: .blackout, start: p(0.38, 0.32), end: p(0.6, 0.38), color: ink, cornerRadius: 4),
            AnnotationItem(kind: .text, start: p(0.66, 0.44), color: coral, text: "Label", fontSize: font, textStyle: .pill),
            AnnotationItem(kind: .text, start: p(0.66, 0.58), color: sunflower, text: "Shadow\ncentered", fontSize: font * 0.8, textStyle: .shadowed, fontWeight: .medium, textAlignment: .center),
            AnnotationItem(kind: .text, start: p(0.38, 0.58), color: lagoon, text: "Plain", fontSize: font, textStyle: .plain, fontWeight: .regular),
            AnnotationItem(kind: .text, start: p(0.38, 0.44), color: snow, text: "Outlined", fontSize: font, textStyle: .outlined, fontWeight: .heavy),
            AnnotationItem(kind: .counter, start: p(0.66, 0.84), color: coral, lineWidth: width),
            AnnotationItem(kind: .counter, start: p(0.74, 0.84), color: coral, lineWidth: width, counterStyle: .outlined),
            AnnotationItem(kind: .counter, start: p(0.82, 0.84), color: indigo, lineWidth: width, counterFormat: .letters),
            AnnotationItem(kind: .counter, start: p(0.9, 0.84), color: indigo, lineWidth: width, counterStyle: .outlined, counterFormat: .letters),
        ]
        return document
    }
}
#endif
