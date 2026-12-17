import Annotation
import AppKit
import Observation

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, text, highlighter, pen, counter, pixelate, blur, spotlight, crop

    var id: String { rawValue }

    var kind: AnnotationItem.Kind? {
        switch self {
        case .select, .crop: nil
        case .arrow: .arrow
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        case .text: .text
        case .highlighter: .highlighter
        case .pen: .pen
        case .counter: .counter
        case .pixelate: .pixelate
        case .blur: .blur
        case .spotlight: .spotlight
        }
    }

    var shortcut: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .text: "t"
        case .highlighter: "h"
        case .pen: "p"
        case .counter: "n"
        case .pixelate: "x"
        case .blur: "b"
        case .spotlight: "s"
        case .crop: "c"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .highlighter: "highlighter"
        case .pen: "scribble.variable"
        case .counter: "1.circle"
        case .pixelate: "checkerboard.rectangle"
        case .blur: "drop.halffull"
        case .spotlight: "flashlight.on.fill"
        case .crop: "crop"
        }
    }

    var title: String {
        switch self {
        case .select: "Select"
        case .arrow: "Arrow"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .highlighter: "Highlighter"
        case .pen: "Pen"
        case .counter: "Counter"
        case .pixelate: "Pixelate"
        case .blur: "Blur"
        case .spotlight: "Spotlight"
        case .crop: "Crop"
        }
    }

    static func forShortcut(_ character: Character) -> EditorTool? {
        allCases.first { $0.shortcut == character }
    }
}

struct PaletteColor: Identifiable {
    let name: String
    let color: RGBAColor
    var id: String { name }

    static let presets: [PaletteColor] = [
        PaletteColor(name: "Coral", color: RGBAColor(hex: 0xF2464B)),
        PaletteColor(name: "Tangerine", color: RGBAColor(hex: 0xFF8B2B)),
        PaletteColor(name: "Sunflower", color: RGBAColor(hex: 0xFFCE2E)),
        PaletteColor(name: "Fern", color: RGBAColor(hex: 0x34C26B)),
        PaletteColor(name: "Lagoon", color: RGBAColor(hex: 0x22A6E8)),
        PaletteColor(name: "Indigo", color: RGBAColor(hex: 0x5B5BE6)),
        PaletteColor(name: "Orchid", color: RGBAColor(hex: 0xD14BD8)),
        PaletteColor(name: "Snow", color: RGBAColor(hex: 0xFFFFFF)),
        PaletteColor(name: "Ink", color: RGBAColor(hex: 0x1D1F24)),
    ]
}

@Observable
final class EditorModel {
    static let strokeWidths: [CGFloat] = [2, 4, 7, 11]

    let capture: Capture
    let baseImage: CGImage

    var document: AnnotationDocument {
        didSet {
            guard document != oldValue else { return }
            renderedImage = nil
            if let selectedID, !document.items.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
            onCanvasChange?()
        }
    }

    var tool: EditorTool = .arrow {
        didSet {
            guard tool != oldValue else { return }
            if tool != .select && tool != .crop { selectedID = nil }
            onToolChange?(oldValue)
            onCanvasChange?()
        }
    }

    var color = PaletteColor.presets[0].color
    var strokeWidth: CGFloat = 4
    var filled = false
    var roundedCorners = true
    var textBackground = false
    var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue else { return }
            history.endCoalescing()
            onCanvasChange?()
        }
    }
    /// Item hidden from the rendered canvas while its text is being edited in place.
    var editingID: UUID? { didSet { if editingID != oldValue { renderedImage = nil; onCanvasChange?() } } }
    var showsBeautify = false {
        didSet { if !showsBeautify && colorPanelTarget == .background { colorPanelTarget = nil } }
    }
    /// What the shared colour panel edits while this editor is in front; nil leaves it disconnected.
    @ObservationIgnored var colorPanelTarget: ColorPanelTarget?
    var zoom: CGFloat = 1

    @ObservationIgnored var onCanvasChange: (() -> Void)?
    @ObservationIgnored var onToolChange: ((EditorTool) -> Void)?
    @ObservationIgnored private var renderedImage: CGImage?
    @ObservationIgnored private var renderedForCrop = false

    private(set) var history = UndoHistory<AnnotationDocument>()

    init?(capture: Capture) {
        guard let image = capture.image else { return nil }
        self.capture = capture
        baseImage = image
        document = AnnotationDocument(image: image, scale: capture.scale, baseImageURL: capture.fileURL)
    }

    var selectedItem: AnnotationItem? {
        guard let selectedID else { return nil }
        return document.items.first { $0.id == selectedID }
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    // MARK: Undo

    func checkpoint() {
        history.checkpoint(document)
    }

    /// Drops the last checkpoint, and keeps redo, when nothing changed since it was taken.
    func discardCheckpointIfUnchanged() {
        history.discardCheckpointIfUnchanged(document)
    }

    func undo() {
        guard let previous = history.undo(from: document) else { return }
        document = previous
    }

    func redo() {
        guard let next = history.redo(from: document) else { return }
        document = next
    }

    // MARK: Items

    func index(of id: UUID) -> Int? {
        document.items.firstIndex { $0.id == id }
    }

    func updateItem(_ id: UUID, _ change: (inout AnnotationItem) -> Void) {
        guard let index = index(of: id) else { return }
        change(&document.items[index])
    }

    func deleteSelected() {
        guard let selectedID, let index = index(of: selectedID) else { return }
        checkpoint()
        document.items.remove(at: index)
    }

    /// Coalescing keeps a run of live colour-panel changes to one undo step.
    func setColor(_ newColor: RGBAColor, coalescing: Bool = false) {
        color = newColor
        let key = selectedID.map { "color-\($0)" }
        if coalescing, let key, key == history.coalescingKey, let selectedID {
            updateItem(selectedID) { $0.color = newColor }
            return
        }
        if applyToSelection({ $0.color = newColor }), coalescing, let key {
            history.beginCoalescing(key)
        }
    }

    /// Live colour-panel changes to the beautify background, one undo step per run.
    func setBackgroundColor(_ newColor: RGBAColor) {
        let continuing = history.coalescingKey == "background"
        if updateStyle(checkpointFirst: !continuing, { $0.background = .solid(newColor) }), !continuing {
            history.beginCoalescing("background")
        }
    }

    func setStrokeWidth(_ width: CGFloat) {
        strokeWidth = width
        applyToSelection {
            $0.lineWidth = width
            $0.fontSize = Self.fontSize(forStrokeWidth: width)
        }
    }

    func setFilled(_ value: Bool) {
        filled = value
        applyToSelection { if $0.kind == .rectangle || $0.kind == .ellipse { $0.filled = value } }
    }

    func setRoundedCorners(_ value: Bool) {
        roundedCorners = value
        applyToSelection { if $0.kind == .rectangle { $0.cornerRadius = value ? Self.cornerRadius : 0 } }
    }

    func setTextBackground(_ value: Bool) {
        textBackground = value
        applyToSelection { if $0.kind == .text { $0.textBackground = value } }
    }

    @discardableResult
    private func applyToSelection(_ change: (inout AnnotationItem) -> Void) -> Bool {
        guard let selectedID, let index = index(of: selectedID) else { return false }
        var item = document.items[index]
        change(&item)
        guard item != document.items[index] else { return false }
        checkpoint()
        document.items[index] = item
        return true
    }

    /// A new item carrying the current style.
    func makeItem(_ kind: AnnotationItem.Kind, at point: CGPoint) -> AnnotationItem {
        AnnotationItem(
            kind: kind, start: point, end: point, points: kind.isFreehand ? [point] : [],
            color: color, lineWidth: strokeWidth, filled: filled && (kind == .rectangle || kind == .ellipse),
            cornerRadius: kind == .rectangle && roundedCorners ? Self.cornerRadius : (kind.isBox && kind != .rectangle ? 6 : 0),
            fontSize: Self.fontSize(forStrokeWidth: strokeWidth), textBackground: textBackground
        )
    }

    static let cornerRadius: CGFloat = 8

    static func fontSize(forStrokeWidth width: CGFloat) -> CGFloat {
        switch width {
        case ..<3: 16
        case ..<5: 24
        case ..<9: 34
        default: 48
        }
    }

    // MARK: Style

    @discardableResult
    func updateStyle(checkpointFirst: Bool = true, _ change: (inout BeautifyStyle) -> Void) -> Bool {
        var style = document.style
        change(&style)
        guard style != document.style else { return false }
        if checkpointFirst { checkpoint() }
        style.enabled = true
        document.style = style
        return true
    }

    // MARK: Rendering

    /// The document as the canvas shows it: without the item being edited, and uncropped while cropping.
    var displayDocument: AnnotationDocument {
        var display = document
        if let editingID { display.items.removeAll { $0.id == editingID } }
        if tool == .crop {
            display.crop = nil
            display.style.enabled = false
        }
        return display
    }

    func canvasImage() -> CGImage? {
        let forCrop = tool == .crop
        if let renderedImage, renderedForCrop == forCrop { return renderedImage }
        renderedImage = AnnotationRenderer.render(displayDocument, baseImage: baseImage)
        renderedForCrop = forCrop
        return renderedImage
    }

    func exportImage() -> CGImage? {
        AnnotationRenderer.render(document, baseImage: baseImage)
    }

    func exportCapture() -> Capture? {
        guard let image = exportImage() else { return nil }
        return Capture(kind: .image(image, scale: document.scale))
    }
}
