import Annotation
import AppKit
import Observation
import Utilities

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, text, highlighter, pen, counter, pixelate, blur, spotlight, blackout, crop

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
        case .blackout: .blackout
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
        case .blackout: "k"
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
        case .spotlight: "camera.metering.spot"
        case .blackout: "rectangle.inset.filled"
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
        case .blackout: "Redact"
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

enum CropAspect: Hashable {
    case free
    case original
    case ratio(AspectRatio)

    static let all: [CropAspect] = [.free, .original] + AspectRatio.presets.map(CropAspect.ratio)

    var title: String {
        switch self {
        case .free: "Free"
        case .original: "Original"
        case .ratio(let ratio): ratio.label
        }
    }
}

enum EditorSidebar {
    case inspector, beautify
}

enum ZoomCommand {
    case zoomIn, zoomOut, fit, actualSize, level(CGFloat)
}

@Observable
final class EditorModel {
    static let strokeWidths: [CGFloat] = [2, 4, 7, 11]
    static let pasteboardType = NSPasteboard.PasteboardType((Bundle.main.bundleIdentifier ?? "Pellicle") + ".annotations")

    let capture: Capture
    let baseImage: CGImage
    /// The name the window and the document chip show.
    var name: String
    /// The .pellicle file this editor saves to, once it was opened from one or saved as one.
    var documentURL: URL?

    var document: AnnotationDocument {
        didSet {
            guard document != oldValue else { return }
            renderedImage = nil
            let existing = selectedIDs.filter { id in document.items.contains { $0.id == id } }
            if existing != selectedIDs { selectedIDs = existing }
            onCanvasChange?()
        }
    }

    var tool: EditorTool = .arrow {
        didSet {
            guard tool != oldValue else { return }
            if tool != .select && tool != .crop { selectedIDs = [] }
            if tool == .highlighter && fitsHighlighterToText { prepareTextLines() }
            if tool == .crop { prepareImageEdges() }
            onToolChange?(oldValue)
            onCanvasChange?()
        }
    }

    var color = PaletteColor.presets[0].color
    /// Redaction boxes keep their own colour, so they stay ink when the pen colour changes.
    var blackoutColor = PaletteColor.presets[8].color
    var strokeWidth: CGFloat = 4
    var fontSize: CGFloat = 24
    var filled = false
    var cornerRadius: CGFloat = 8
    var dash: AnnotationItem.LineDash = .solid
    var arrowStyle: AnnotationItem.ArrowStyle = .standard
    var curvedArrows = false
    var textStyle: AnnotationItem.TextStyle = .shadowed
    var fontWeight: AnnotationItem.TextWeight = .bold
    var textAlignment: AnnotationItem.TextAlignment = .left
    var counterStyle: AnnotationItem.CounterStyle = .filled
    var counterFormat: AnnotationItem.CounterFormat = .numbers
    var straightensHighlighter = true
    /// A level highlighter stroke over text takes the line's height and sits on it.
    var fitsHighlighterToText = true {
        didSet { if fitsHighlighterToText && tool == .highlighter { prepareTextLines() } }
    }
    /// New pixelate and blur boxes start secure: the export keeps nothing of what's under them.
    var filterMode: AnnotationItem.FilterMode = .secure
    /// Lines of text in the base image as stored, in points, once they've been found.
    @ObservationIgnored private var storedTextLines: [CGRect]?
    /// Edges in the base image as stored, in points, once they've been found.
    @ObservationIgnored private var storedImageEdges: ImageEdges?

    /// Lines of text in the picture as it shows, turned, in document points.
    var textLines: [CGRect]? {
        let transform = document.orientation.transform(for: document.size)
        return storedTextLines?.map { $0.applying(transform) }
    }

    /// Edges in the picture as it shows, turned, in document points. A quarter turn makes columns into rows.
    var imageEdges: ImageEdges? {
        guard let stored = storedImageEdges else { return nil }
        let orientation = document.orientation
        let transform = orientation.transform(for: document.size)
        let columns = stored.vertical.map { CGPoint(x: $0, y: 0).applying(transform) }
        let rows = stored.horizontal.map { CGPoint(x: 0, y: $0).applying(transform) }
        return orientation.swapsAxes
            ? ImageEdges(vertical: rows.map(\.x), horizontal: columns.map(\.y))
            : ImageEdges(vertical: columns.map(\.x), horizontal: rows.map(\.y))
    }
    @ObservationIgnored private var textLineTask: Task<Void, Never>?
    @ObservationIgnored private var edgeTask: Task<Void, Never>?
    /// Colours picked outside the palette, newest first, shared by every editor.
    var recentColors: [RGBAColor] = SettingsStore.shared.recentAnnotationColors {
        didSet { SettingsStore.shared.recentAnnotationColors = recentColors }
    }
    /// Colours kept in the colour popover, in the order they were saved, shared by every editor.
    var savedColors: [RGBAColor] = SettingsStore.shared.savedAnnotationColors {
        didSet { SettingsStore.shared.savedAnnotationColors = savedColors }
    }
    /// The colour popover and the canvas popover, open or closed.
    var showsColorPopover = false
    var showsCanvasPopover = false
    var selectedIDs: Set<UUID> = [] {
        didSet {
            guard selectedIDs != oldValue else { return }
            history.endCoalescing()
            // A drawing tool stays lit only over the item it just drew.
            if let kind = tool.kind, selectedItems.contains(where: { $0.kind != kind }) { tool = .select }
            if let item = selectedItem { adoptStyle(of: item) }
            onCanvasChange?()
        }
    }
    /// The shape the crop box keeps while the crop tool is out.
    var cropAspect: CropAspect = .free
    /// Item hidden from the rendered canvas while its text is being edited in place.
    var editingID: UUID? { didSet { if editingID != oldValue { renderedImage = nil; onCanvasChange?() } } }
    /// The Resize popover is open.
    var showsResize = false
    /// The beautify preset whose name is being edited in place.
    var renamingPresetID: UUID?
    /// The preset library as it was before the last delete, offered back for a few seconds.
    var presetUndo: PresetUndo?

    struct PresetUndo {
        let id = UUID()
        let name: String
        let before: BeautifyPresetLibrary
        let after: BeautifyPresetLibrary
    }
    #if DEBUG
    /// Opens the beautify panel scrolled to its end, for screenshots.
    @ObservationIgnored var debugScrollsBeautifyToEnd = false
    #endif
    var sidebar: EditorSidebar? {
        didSet { if sidebar != .beautify && colorPanelTarget == .background { colorPanelTarget = nil } }
    }
    /// What the shared colour panel edits while this editor is in front; nil leaves it disconnected.
    @ObservationIgnored var colorPanelTarget: ColorPanelTarget?
    /// The zoom the canvas is drawn at, for display; the canvas owns the viewport.
    var zoom: CGFloat = 1
    var zoomsToFit = true
    /// The document as last copied, saved or dragged out; edits after it count as unsaved.
    @ObservationIgnored var exportedDocument: AnnotationDocument
    @ObservationIgnored private var pasteCount = 0
    @ObservationIgnored var pasteboard = NSPasteboard.general

    @ObservationIgnored var onCanvasChange: (() -> Void)?
    @ObservationIgnored var onToolChange: ((EditorTool) -> Void)?
    @ObservationIgnored private var renderedImage: CGImage?
    @ObservationIgnored private var renderedForCrop = false

    private(set) var history = UndoHistory<AnnotationDocument>()

    /// A restoration brings back the annotations saved for the capture, on the image they were drawn on. A capture
    /// with a preset rendered into it opens on the image as taken, with the preset as its style.
    init?(capture: Capture, name: String, restoring restoration: EditableDocuments.Restoration? = nil, documentURL: URL? = nil) {
        guard let image = restoration?.baseImage ?? capture.unstyled?.image ?? capture.image else { return nil }
        self.capture = capture
        self.name = name
        self.documentURL = documentURL
        baseImage = image
        var document = restoration?.document ?? AnnotationDocument(image: image, scale: capture.scale)
        document.baseImageURL = capture.fileURL
        if restoration == nil, let style = capture.unstyled?.style ?? SettingsStore.shared.autoBeautifyStyle(for: capture) {
            document.style = style
            document.style.enabled = true
        }
        self.document = document
        exportedDocument = document
    }

    var showsBeautify: Bool {
        get { sidebar == .beautify }
        set { sidebar = newValue ? .beautify : (sidebar == .beautify ? nil : sidebar) }
    }

    /// The one selected item; nil when nothing or several are selected.
    var selectedID: UUID? {
        get { selectedIDs.count == 1 ? selectedIDs.first : nil }
        set { selectedIDs = newValue.map { [$0] } ?? [] }
    }

    var selectedItem: AnnotationItem? {
        guard let selectedID else { return nil }
        return document.items.first { $0.id == selectedID }
    }

    var selectedItems: [AnnotationItem] { document.items(withIDs: selectedIDs) }

    /// The kind the style controls describe: the selection's when it shares one kind, else the tool's.
    var styleKind: AnnotationItem.Kind? {
        let kinds = Set(selectedItems.map(\.kind))
        if kinds.count == 1 { return kinds.first }
        return selectedIDs.isEmpty ? tool.kind : nil
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var hasUnexportedChanges: Bool { document != exportedDocument }

    var pixelSize: CGSize { AnnotationRenderer.outputPixelSize(for: document) }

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
        guard !selectedIDs.isEmpty else { return }
        checkpoint()
        document.remove(selectedIDs)
    }

    func selectAll() {
        if tool != .select { tool = .select }
        selectedIDs = Set(document.items.map(\.id))
    }

    func duplicateSelection() {
        guard !selectedIDs.isEmpty else { return }
        checkpoint()
        let step = CGVector(dx: 12, dy: 12)
        let offset = document.pasteOffset(for: selectedItems, step: step)
        selectedIDs = Set(document.duplicate(selectedIDs, offsetBy: offset))
    }

    /// Copies sit in place on top of their originals, for an Option-drag to carry away.
    func duplicateSelectionInPlace() {
        selectedIDs = Set(document.duplicate(selectedIDs, offsetBy: .zero))
    }

    /// Held arrow keys repeat; a run of repeats is one undo step.
    func nudgeSelection(by delta: CGVector, continuing: Bool) {
        guard !selectedIDs.isEmpty else { return }
        if continuing, history.coalescingKey == "nudge" {
            document.move(selectedIDs, by: delta)
            return
        }
        checkpoint()
        document.move(selectedIDs, by: delta)
        history.beginCoalescing("nudge")
    }

    func arrangeSelection(_ arrangement: Arrangement) {
        guard !selectedIDs.isEmpty else { return }
        var arranged = document
        arranged.arrange(selectedIDs, arrangement)
        guard arranged != document else { return }
        checkpoint()
        document = arranged
    }

    func canArrange(_ arrangement: Arrangement) -> Bool {
        guard !selectedIDs.isEmpty else { return false }
        var arranged = document
        arranged.arrange(selectedIDs, arrangement)
        return arranged != document
    }

    // MARK: Clipboard

    var canPaste: Bool {
        pasteboard.availableType(from: [Self.pasteboardType]) != nil || LayerPictures.canRead(pasteboard)
    }

    func copySelection() {
        let items = selectedItems
        guard !items.isEmpty, let data = try? JSONEncoder().encode(items) else { return }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.pasteboardType)
        pasteCount = 0
    }

    func cutSelection() {
        copySelection()
        deleteSelected()
        pasteCount = -1
    }

    /// Annotations copied in this editor paste as items; a picture on the pasteboard lands as an image layer.
    @discardableResult
    func paste() -> Bool {
        if pasteboard.availableType(from: [Self.pasteboardType]) == nil, LayerPictures.canRead(pasteboard) {
            LayerPictures.importImages(from: pasteboard) { [weak self] imported in
                guard let self, !imported.isEmpty else { return }
                self.insertImageLayers(imported, at: nil)
            }
            return true
        }
        guard let data = pasteboard.data(forType: Self.pasteboardType),
              let decoded = try? JSONDecoder().decode([AnnotationItem].self, from: data) else { return false }
        let items = document.pastable(decoded, layersInside: LayerPictures.directory)
        guard !items.isEmpty else { return false }
        pasteCount += 1
        let step = CGFloat(pasteCount) * 12
        let offset = document.pasteOffset(for: items, step: CGVector(dx: step, dy: step))
        checkpoint()
        if tool != .select { tool = .select }
        selectedIDs = Set(document.insertCopies(of: items, offsetBy: offset))
        return true
    }

    // MARK: Image layers and canvas

    /// Lays each picture on the canvas as an image layer, centred on point (or the middle of what shows), each one a
    /// step down from the last. One undo step, and the new layers come out selected.
    func insertImageLayers(_ pictures: [LayerPictures.Imported], at point: CGPoint?) {
        guard !pictures.isEmpty else { return }
        let area = document.visibleRect
        let center = point ?? CGPoint(x: area.midX, y: area.midY)
        checkpoint()
        if tool != .select { tool = .select }
        var ids: Set<UUID> = []
        for (index, picture) in pictures.enumerated() {
            let step = CGFloat(index) * 16
            let rect = LayerImages.placement(
                pixelSize: picture.pixelSize, scale: picture.scale, at: CGPoint(x: center.x + step, y: center.y + step), within: area
            )
            let item = AnnotationItem(kind: .image, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY), imageURL: picture.url)
            document.items.append(item)
            ids.insert(item.id)
        }
        selectedIDs = ids
    }

    /// Turns or mirrors the whole picture with everything on it.
    func turn(_ turn: CanvasTurn) {
        checkpoint()
        document = document.turned(turn)
    }

    /// A run of live changes, such as dragging the padding slider, is one undo step.
    func setCanvasPadding(_ padding: CanvasPadding, live: Bool = false) {
        let padding = padding.sanitized()
        guard padding != document.canvasPadding else { return }
        if !(live && history.coalescingKey == "canvas") {
            checkpoint()
            if live { history.beginCoalescing("canvas") }
        }
        document.canvasPadding = padding
    }

    /// Ends a run of live changes, so the next one is its own undo step.
    func endLiveChange() {
        history.endCoalescing()
    }

    func setCanvasFill(_ fill: RGBAColor?) {
        guard fill != document.canvasFill else { return }
        checkpoint()
        document.canvasFill = fill
    }

    // MARK: Saved colours

    func saveColor(_ color: RGBAColor) {
        savedColors = SavedColors.adding(color, to: savedColors)
    }

    func removeSavedColor(_ color: RGBAColor) {
        savedColors = SavedColors.removing(color, from: savedColors)
    }

    // MARK: Style

    private func adoptStyle(of item: AnnotationItem) {
        if item.kind.hasCorners { cornerRadius = item.cornerRadius }
        if item.kind.hasDash { dash = item.dash }
        switch item.kind {
        case .pixelate, .blur:
            strokeWidth = item.lineWidth
            filterMode = item.filterMode
            return
        case .spotlight, .image:
            return
        case .blackout:
            blackoutColor = item.color
            return
        case .text:
            fontSize = item.fontSize
            textStyle = item.textStyle
            fontWeight = item.fontWeight
            textAlignment = item.textAlignment
        case .arrow:
            strokeWidth = item.lineWidth
            arrowStyle = item.arrowStyle
            curvedArrows = item.control != nil
        case .counter:
            strokeWidth = item.lineWidth
            counterStyle = item.counterStyle
            counterFormat = item.counterFormat
        case .rectangle, .ellipse:
            strokeWidth = item.lineWidth
            filled = item.filled
        case .highlighter:
            strokeWidth = item.lineWidth
            if item.bandHeight != nil { fitsHighlighterToText = true }
        case .line, .pen:
            strokeWidth = item.lineWidth
        }
        color = item.color
    }

    /// The colour the colour controls show and set: the redaction colour while redaction is in play.
    var displayColor: RGBAColor { styleKind == .blackout ? blackoutColor : color }

    /// Coalescing keeps a run of live colour-panel changes to one undo step.
    func setColor(_ newColor: RGBAColor, coalescing: Bool = false) {
        if styleKind == .blackout {
            blackoutColor = newColor.withAlpha(1)
        } else {
            color = newColor
        }
        let key = selectedIDs.isEmpty ? nil : "color-" + selectedIDs.map(\.uuidString).sorted().joined()
        if coalescing, let key, key == history.coalescingKey {
            applyToSelection(checkpointFirst: false) { $0.color = newColor }
            return
        }
        if applyToSelection({ $0.color = newColor }), coalescing, let key {
            history.beginCoalescing(key)
        }
    }

    /// A palette pick changes the hue and keeps the current opacity.
    func pickPreset(_ preset: RGBAColor) {
        setColor(preset.withAlpha(color.alpha))
    }

    /// Puts a colour from outside the palette at the front of the recent colours. A live colour panel passes the colour
    /// it added last, so one session with the panel leaves one entry.
    func noteRecentColor(_ custom: RGBAColor, replacing previous: RGBAColor? = nil) {
        var list = recentColors
        if let previous, list.first?.isClose(to: previous) == true { list.removeFirst() }
        list = RecentColors.adding(custom, to: list, excluding: PaletteColor.presets.map(\.color))
        if list != recentColors { recentColors = list }
    }

    func setOpacity(_ alpha: Double, live: Bool = false) {
        color = color.withAlpha(alpha)
        applyToSelection(checkpointFirst: !live) { $0.color = $0.color.withAlpha(alpha) }
    }

    /// Live slider changes skip the checkpoint, which the slider takes when the drag starts.
    func setStrokeWidth(_ width: CGFloat, live: Bool = false) {
        strokeWidth = width
        fontSize = Self.fontSize(forStrokeWidth: width)
        applyToSelection(checkpointFirst: !live) {
            if $0.kind == .text {
                $0.fontSize = Self.fontSize(forStrokeWidth: width)
            } else {
                $0.lineWidth = width
                // A size picked by hand replaces a band fitted to text.
                $0.bandHeight = nil
            }
        }
    }

    func setFontSize(_ size: CGFloat, live: Bool = false) {
        fontSize = size
        applyToSelection(checkpointFirst: !live) { if $0.kind == .text { $0.fontSize = size } }
    }

    func setFilled(_ value: Bool) {
        filled = value
        applyToSelection { if $0.kind == .rectangle || $0.kind == .ellipse { $0.filled = value } }
    }

    func setCornerRadius(_ radius: CGFloat, live: Bool = false) {
        cornerRadius = radius
        applyToSelection(checkpointFirst: !live) { if $0.kind.hasCorners { $0.cornerRadius = radius } }
    }

    /// The tapered arrow has no even shaft to dash, so dashing one turns it into the filled style.
    func setDash(_ value: AnnotationItem.LineDash) {
        dash = value
        if value != .solid, styleKind == .arrow, arrowStyle == .standard { arrowStyle = .filled }
        applyToSelection { item in
            guard item.kind.hasDash else { return }
            item.dash = value
            if item.kind == .arrow, value != .solid, item.arrowStyle == .standard { item.arrowStyle = .filled }
        }
    }

    func setArrowStyle(_ value: AnnotationItem.ArrowStyle) {
        arrowStyle = value
        if value == .standard { dash = .solid }
        applyToSelection { item in
            guard item.kind == .arrow else { return }
            item.arrowStyle = value
            if value == .standard { item.dash = .solid }
        }
    }

    /// Bends straight arrows by the default amount, or straightens curved ones.
    func setCurvedArrows(_ value: Bool) {
        curvedArrows = value
        applyToSelection { item in
            guard item.kind == .arrow, (item.control != nil) != value else { return }
            item.control = value ? ArrowGeometry.defaultControl(start: item.start, end: item.end) : nil
        }
    }

    func setTextStyle(_ value: AnnotationItem.TextStyle) {
        textStyle = value
        applyToSelection { if $0.kind == .text { $0.textStyle = value } }
    }

    func setFontWeight(_ value: AnnotationItem.TextWeight) {
        fontWeight = value
        applyToSelection { if $0.kind == .text { $0.fontWeight = value } }
    }

    func setTextAlignment(_ value: AnnotationItem.TextAlignment) {
        textAlignment = value
        applyToSelection { if $0.kind == .text { $0.textAlignment = value } }
    }

    func setFilterMode(_ value: AnnotationItem.FilterMode) {
        filterMode = value
        applyToSelection {
            guard $0.kind == .pixelate || $0.kind == .blur else { return }
            $0.filterMode = value
            if value == .secure && $0.noiseSeed == nil { $0.noiseSeed = AnnotationItem.makeNoiseSeed() }
        }
    }

    func setCounterStyle(_ value: AnnotationItem.CounterStyle) {
        counterStyle = value
        applyToSelection { if $0.kind == .counter { $0.counterStyle = value } }
    }

    func setCounterFormat(_ value: AnnotationItem.CounterFormat) {
        counterFormat = value
        applyToSelection { if $0.kind == .counter { $0.counterFormat = value } }
    }

    func setCounterStart(_ value: Int) {
        let start = min(max(value, 0), 999)
        guard start != document.counterStart else { return }
        checkpoint()
        document.counterStart = start
    }

    /// Moves or resizes the single selected item so its bounds become rect, in points.
    func setFrame(of id: UUID, to rect: CGRect) {
        guard let index = index(of: id) else { return }
        var item = document.items[index]
        let current = AnnotationRenderer.bounds(of: item)
        if item.kind.isBox && rect.size != current.size {
            item.start = rect.origin
            item.end = CGPoint(x: rect.maxX, y: rect.maxY)
        } else {
            item.offset(by: CGVector(dx: rect.minX - current.minX, dy: rect.minY - current.minY))
        }
        guard item != document.items[index] else { return }
        checkpoint()
        document.items[index] = item
    }

    @discardableResult
    private func applyToSelection(checkpointFirst: Bool = true, _ change: (inout AnnotationItem) -> Void) -> Bool {
        var items = document.items
        var changed = false
        for index in items.indices where selectedIDs.contains(items[index].id) {
            var item = items[index]
            change(&item)
            if item != items[index] {
                items[index] = item
                changed = true
            }
        }
        guard changed else { return false }
        if checkpointFirst { checkpoint() }
        document.items = items
        return true
    }

    /// A new item carrying the current style.
    func makeItem(_ kind: AnnotationItem.Kind, at point: CGPoint) -> AnnotationItem {
        AnnotationItem(
            kind: kind, start: point, end: point, points: kind.isFreehand ? [point] : [],
            color: kind == .blackout ? blackoutColor : color, lineWidth: strokeWidth,
            filled: filled && (kind == .rectangle || kind == .ellipse),
            cornerRadius: kind.hasCorners ? cornerRadius : 0, fontSize: fontSize,
            arrowStyle: arrowStyle, dash: kind.hasDash ? dash : .solid,
            textStyle: textStyle, fontWeight: fontWeight, textAlignment: textAlignment,
            counterStyle: counterStyle, counterFormat: counterFormat,
            filterMode: kind == .pixelate || kind == .blur ? filterMode : .smooth,
            noiseSeed: kind == .pixelate || kind == .blur ? AnnotationItem.makeNoiseSeed() : nil
        )
    }

    // MARK: Resize

    /// The export's pixel size before it's resized: the crop and the frame at the capture's scale.
    var framedPixelSize: CGSize { AnnotationRenderer.framedPixelSize(for: document) }

    func setOutputScale(_ scale: CGSize) {
        let clamped = CGSize(
            width: min(max(scale.width, ImageResize.scaleRange.lowerBound), ImageResize.scaleRange.upperBound),
            height: min(max(scale.height, ImageResize.scaleRange.lowerBound), ImageResize.scaleRange.upperBound)
        )
        guard clamped != document.outputScale else { return }
        checkpoint()
        document.outputScale = clamped
    }

    // MARK: Image analysis

    /// Finds the lines of text in the image in the background, the first time the highlighter needs them.
    func prepareTextLines() {
        guard storedTextLines == nil, textLineTask == nil else { return }
        let image = baseImage
        let size = document.size
        textLineTask = Task { [weak self] in
            let lines = await Task.detached(priority: .userInitiated) { TextLineDetector.lines(in: image, size: size) }.value
            self?.storedTextLines = lines
        }
    }

    /// Finds the image's edges in the background, the first time the crop box needs them.
    func prepareImageEdges() {
        guard storedImageEdges == nil, edgeTask == nil else { return }
        let image = baseImage
        let scale = CGFloat(image.width) / max(document.size.width, 1)
        edgeTask = Task { [weak self] in
            let edges = await Task.detached(priority: .userInitiated) { ImageEdges.detect(in: image).inPoints(scale: scale) }.value
            self?.storedImageEdges = edges
        }
    }

    #if DEBUG
    /// Waits for both analyses, for self-tests.
    func debugFinishAnalysis() async {
        prepareTextLines()
        prepareImageEdges()
        await textLineTask?.value
        await edgeTask?.value
    }
    #endif

    static let cornerRadii: [CGFloat] = [0, 4, 8, 16]

    static func fontSize(forStrokeWidth width: CGFloat) -> CGFloat {
        switch width {
        case ..<3: 16
        case ..<5: 24
        case ..<9: 34
        default: 48
        }
    }

    // MARK: Beautify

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

    func applyPreset(_ preset: BeautifyPreset) {
        updateStyle { $0 = preset.style }
    }

    /// Switches beautify on; a document that was never styled starts from the default preset.
    func setBeautifyEnabled(_ enabled: Bool) {
        guard enabled != document.style.enabled else { return }
        checkpoint()
        if enabled, document.style == BeautifyStyle(), let preset = SettingsStore.shared.beautifyPresets.defaultPreset {
            document.style = preset.style
        }
        document.style.enabled = enabled
    }

    /// Live colour-panel changes to the beautify background, one undo step per run.
    func setBackgroundColor(_ newColor: RGBAColor) {
        let continuing = history.coalescingKey == "background"
        if updateStyle(checkpointFirst: !continuing, { $0.background = .solid(newColor) }), !continuing {
            history.beginCoalescing("background")
        }
    }

    // MARK: Rendering

    /// The document as the canvas shows it: uncropped while cropping, and with text being typed drawn even while it's
    /// empty, so a label shows its pill from the first keystroke.
    var displayDocument: AnnotationDocument {
        var display = document
        if let editingID, let index = display.items.firstIndex(where: { $0.id == editingID }), display.items[index].text.isEmpty {
            display.items[index].text = " "
        }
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
        exportedDocument = document
        return Capture(kind: .image(image, scale: document.exportScale))
    }
}
