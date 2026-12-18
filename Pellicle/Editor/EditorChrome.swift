import Annotation
import AppKit
import SwiftUI
import Utilities

struct EditorActions {
    var copy: () -> Void
    var save: () -> Void
    var saveAs: () -> Void
    var saveDocument: () -> Void
    var done: () -> Void
    var fileForDragging: () -> URL?
    var zoom: (ZoomCommand) -> Void
}

extension RGBAColor {
    var swiftUIColor: Color { Color(cgColor: cgColor) }

    nonisolated init?(_ color: NSColor) {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        self.init(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: srgb.alphaComponent)
    }

    func sameHue(as other: RGBAColor) -> Bool {
        withAlpha(1) == other.withAlpha(1)
    }
}

extension EditorTool {
    static let groups: [[EditorTool]] = [
        [.select],
        [.arrow, .line, .rectangle, .ellipse],
        [.text, .counter, .pen, .highlighter],
        [.pixelate, .blur, .spotlight, .blackout],
        [.crop],
    ]

    var hint: String? {
        switch self {
        case .select: "Shift-click to add to the selection, Option-drag to duplicate"
        case .arrow: "Hold Shift to snap to 45°, drag the middle handle to bend"
        case .line: "Hold Shift to snap to 45°"
        case .rectangle: "Hold Shift for a square"
        case .ellipse: "Hold Shift for a circle"
        case .highlighter: "Level strokes snap straight, hold Shift for any angle"
        case .counter: "Each click places the next number"
        case .spotlight: "Dims everything outside the box"
        case .blackout: "Covers the area with a solid box"
        case .crop: "Return applies, Esc cancels"
        case .text, .pen, .pixelate, .blur: nil
        }
    }

    var helpText: String {
        let title = "\(title) (\(String(shortcut).uppercased()))"
        return hint.map { "\(title)\n\($0)" } ?? title
    }
}

extension AnnotationItem.Kind {
    var title: String {
        switch self {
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
        }
    }

    var tool: EditorTool {
        EditorTool.allCases.first { $0.kind == self } ?? .select
    }

    var usesColor: Bool { self != .pixelate && self != .blur && self != .spotlight }
    var usesOpacity: Bool { usesColor && self != .blackout }
    var usesSize: Bool { self != .spotlight && self != .blackout }
}

// MARK: Shared controls

/// Hover and press feedback for the flat icon buttons in the editor's bars.
private struct BarButtonStyle: ButtonStyle {
    var isSelected = false
    var isOn = false
    var width: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        BarButtonBody(configuration: configuration, isSelected: isSelected, isOn: isOn, width: width)
    }
}

private struct BarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let isOn: Bool
    let width: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .frame(width: width, height: 28)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private var fill: Color {
        if isSelected { return configuration.isPressed ? Color.accentColor.opacity(0.85) : .accentColor }
        guard isEnabled else { return .clear }
        if configuration.isPressed { return Color.primary.opacity(0.16) }
        if isOn { return Color.accentColor.opacity(isHovering ? 0.2 : 0.14) }
        return Color.primary.opacity(isHovering ? 0.08 : 0)
    }
}

/// A switch that reads the same in front and background windows.
struct EditorSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Capsule()
                    .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.18))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(configuration.isOn ? 0 : 0.08)))
                    .frame(width: 30, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.28), radius: 1, y: 0.5)
                            .padding(2)
                    }
                    .animation(.snappy(duration: 0.18), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: Toolbar

struct EditorToolsBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(EditorTool.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Divider().frame(height: 16).padding(.horizontal, 5)
                }
                ForEach(group) { tool in
                    Button { model.tool = tool } label: { Image(systemName: tool.symbol) }
                        .buttonStyle(BarButtonStyle(isSelected: model.tool == tool))
                        .help(tool.helpText)
                        .accessibilityLabel(tool.title)
                        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
            }
        }
        .fixedSize()
    }
}

struct EditorTrailingBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(BarButtonStyle())
                .help("Undo (⌘Z)")
                .accessibilityLabel("Undo")
                .disabled(!model.canUndo)
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(BarButtonStyle())
                .help("Redo (⇧⌘Z)")
                .accessibilityLabel("Redo")
                .disabled(!model.canRedo)
            Divider().frame(height: 16).padding(.horizontal, 5)
            Button { toggle(.beautify) } label: { Image(systemName: "photo.artframe") }
                .buttonStyle(BarButtonStyle(isOn: model.sidebar == .beautify))
                .help("Background, padding and shadow")
                .accessibilityLabel("Beautify")
            Button { toggle(.inspector) } label: { Image(systemName: "sidebar.right") }
                .buttonStyle(BarButtonStyle(isOn: model.sidebar == .inspector))
                .help("Inspector (⌥⌘I)")
                .accessibilityLabel("Inspector")
        }
        .fixedSize()
    }

    private func toggle(_ sidebar: EditorSidebar) {
        withAnimation(.snappy(duration: 0.22)) {
            model.sidebar = model.sidebar == sidebar ? nil : sidebar
        }
    }
}

// MARK: Content

struct EditorContentView: View {
    @Bindable var model: EditorModel
    let canvas: EditorCanvasView
    let actions: EditorActions

    var body: some View {
        VStack(spacing: 0) {
            OptionsBar(model: model)
            Divider()
            HStack(spacing: 0) {
                CanvasRepresentable(canvas: canvas)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let sidebar = model.sidebar {
                    Divider()
                    Group {
                        switch sidebar {
                        case .inspector: InspectorPanel(model: model)
                        case .beautify: BeautifyPanel(model: model)
                        }
                    }
                    .frame(width: 264)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            Divider()
            BottomBar(model: model, actions: actions)
        }
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    let canvas: EditorCanvasView
    func makeNSView(context: Context) -> EditorCanvasView { canvas }
    func updateNSView(_ nsView: EditorCanvasView, context: Context) {}
}

// MARK: Options bar

private struct OptionsBar: View {
    @Bindable var model: EditorModel

    private var kind: AnnotationItem.Kind? { model.styleKind }

    var body: some View {
        HStack(spacing: 10) {
            if model.tool == .crop {
                hint("Drag the handles to crop. Return applies, Esc cancels.")
            } else if let kind {
                if kind.usesColor {
                    ColorRow(model: model)
                }
                if kind.usesSize {
                    if kind.usesColor { divider }
                    SizePicker(model: model, kind: kind)
                }
                options(for: kind)
                if kind == .spotlight {
                    hint("Drag over the part to keep bright.")
                }
            } else if model.selectedIDs.isEmpty {
                hint("Click an item to select it, or drag to select several.")
            } else {
                ColorRow(model: model)
                Text("\(model.selectedIDs.count) items selected")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(.bar)
        .animation(.easeOut(duration: 0.15), value: kind)
    }

    private var divider: some View {
        Divider().frame(height: 20)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 4)
    }

    @ViewBuilder private func options(for kind: AnnotationItem.Kind) -> some View {
        switch kind {
        case .arrow:
            divider
            ArrowStylePicker(model: model)
            Button { model.setCurvedArrows(!model.curvedArrows) } label: { CurveGlyph() }
                .buttonStyle(BarButtonStyle(isOn: model.curvedArrows))
                .help(model.curvedArrows ? "Curved (drag the middle handle to change the bend)" : "Curved")
                .accessibilityLabel("Curved")
                .accessibilityAddTraits(model.curvedArrows ? .isSelected : [])
            divider
            DashPicker(model: model)
        case .line:
            divider
            DashPicker(model: model)
        case .rectangle, .ellipse:
            divider
            OptionChip(title: "Fill", symbol: model.filled ? "square.fill" : "square", isOn: model.filled) {
                model.setFilled(!model.filled)
            }
            if kind == .rectangle { CornerPicker(model: model) }
            DashPicker(model: model)
                .disabled(model.filled)
        case .text:
            divider
            TextStylePicker(model: model)
            WeightPicker(model: model)
            AlignmentPicker(model: model)
        case .counter:
            divider
            CounterStylePicker(model: model)
            CounterFormatPicker(model: model)
            divider
            CounterStartStepper(model: model)
        case .highlighter:
            divider
            OptionChip(title: "Straighten", symbol: "wand.and.stars", isOn: model.straightensHighlighter) {
                model.straightensHighlighter.toggle()
            }
            .help("Level strokes snap to a straight line")
        case .blackout:
            divider
            CornerPicker(model: model)
            hint("Covers what's underneath with solid colour.")
        case .pen, .pixelate, .blur, .spotlight:
            EmptyView()
        }
    }
}

private struct ColorRow: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PaletteColor.presets) { preset in
                Swatch(color: preset.color, isSelected: model.displayColor.sameHue(as: preset.color), size: 18, help: preset.name) {
                    model.pickPreset(preset.color)
                }
            }
            CustomColorWell(model: model, size: 18)
        }
    }
}

private struct Swatch: View {
    let color: RGBAColor
    let isSelected: Bool
    let size: CGFloat
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.withAlpha(1).swiftUIColor)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                .frame(width: size, height: size)
                .scaleEffect(isHovering && !isSelected ? 1.1 : 1)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.12), value: isHovering)
                .animation(.easeOut(duration: 0.12), value: isSelected)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Shows the current colour when it isn't a palette colour, and opens the full colour controls.
private struct CustomColorWell: View {
    @Bindable var model: EditorModel
    let size: CGFloat
    @State private var showsPopover = false

    private var isCustom: Bool { !PaletteColor.presets.contains { $0.color.sameHue(as: model.displayColor) } }

    var body: some View {
        Button { showsPopover.toggle() } label: {
            ZStack {
                Circle()
                    .strokeBorder(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 2.5)
                if isCustom {
                    Circle().fill(model.displayColor.withAlpha(1).swiftUIColor).padding(4)
                } else {
                    Image(systemName: "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .padding(3)
            .overlay(Circle().strokeBorder(isCustom ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("More colours and opacity")
        .accessibilityLabel("More colours and opacity")
        .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
            ColorPopover(model: model)
        }
    }
}

/// Colours picked outside the palette, newest first; hidden until there is one.
private struct RecentColorsRow: View {
    @Bindable var model: EditorModel
    let size: CGFloat

    var body: some View {
        if !model.recentColors.isEmpty {
            HStack(spacing: 2) {
                ForEach(model.recentColors, id: \.self) { color in
                    Swatch(color: color, isSelected: model.displayColor.sameHue(as: color), size: size, help: color.hexString) {
                        model.pickPreset(color)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Recent colours")
        }
    }
}

private struct ColorPopover: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 4), count: 9), spacing: 4) {
                ForEach(PaletteColor.presets) { preset in
                    Swatch(color: preset.color, isSelected: model.displayColor.sameHue(as: preset.color), size: 20, help: preset.name) {
                        model.pickPreset(preset.color)
                    }
                }
            }
            if !model.recentColors.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    RecentColorsRow(model: model, size: 20)
                }
            }
            if model.styleKind?.usesOpacity ?? true { OpacitySlider(model: model) }
            HStack(spacing: 8) {
                Button {
                    let model = model
                    NSColorSampler().show { picked in
                        guard let picked, let color = RGBAColor(picked) else { return }
                        Task { @MainActor in
                            model.noteRecentColor(color)
                            model.pickPreset(color.withAlpha(1))
                        }
                    }
                } label: {
                    Label("Pick from Screen", systemImage: "eyedropper")
                }
                Spacer()
                Button("More Colours…") {
                    ColorPanelBridge.shared.open(initial: model.displayColor, target: .annotation, for: model)
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }
}

private struct OpacitySlider: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            Text("Opacity")
                .font(.system(size: 12))
                .frame(width: 52, alignment: .leading)
            Slider(value: Binding(get: { model.color.alpha }, set: { model.setOpacity(($0 * 100).rounded() / 100, live: true) }), in: 0.1...1) { editing in
                if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
            }
            .controlSize(.small)
            Text("\(Int((model.color.alpha * 100).rounded()))%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: Glyph pickers

/// A row of choices drawn as what each produces, with a knob that slides to the chosen one.
private struct GlyphPicker<Value: Hashable, Glyph: View>: View {
    let values: [Value]
    let selection: Value?
    /// Fixed segment width; nil shares the available width.
    var segmentWidth: CGFloat? = 30
    let title: (Value) -> String
    let select: (Value) -> Void
    @ViewBuilder let glyph: (Value) -> Glyph
    @Namespace private var namespace
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                GlyphSegment(isSelected: value == selection, width: segmentWidth, namespace: namespace, action: { select(value) }) {
                    glyph(value)
                }
                .help(title(value))
                .accessibilityLabel(title(value))
                .accessibilityAddTraits(value == selection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.snappy(duration: 0.2), value: selection)
        .fixedSize(horizontal: segmentWidth != nil, vertical: false)
    }
}

private struct GlyphSegment<Glyph: View>: View {
    let isSelected: Bool
    let width: CGFloat?
    let namespace: Namespace.ID
    let action: () -> Void
    @ViewBuilder let glyph: Glyph
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            glyph
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: width, height: 24)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlColor))
                            .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                            .matchedGeometryEffect(id: "knob", in: namespace)
                    } else if isHovering {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

/// Four preset weights, drawn as what they produce: line weights, text sizes or strengths.
private struct SizePicker: View {
    @Bindable var model: EditorModel
    let kind: AnnotationItem.Kind

    private var isText: Bool { kind == .text }

    private var selection: CGFloat? {
        if isText { return EditorModel.strokeWidths.first { EditorModel.fontSize(forStrokeWidth: $0) == model.fontSize } }
        return EditorModel.strokeWidths.first { $0 == model.strokeWidth }
    }

    var body: some View {
        GlyphPicker(
            values: EditorModel.strokeWidths, selection: selection,
            title: { label(index: index(of: $0), width: $0) },
            select: { width in
                if isText {
                    model.setFontSize(EditorModel.fontSize(forStrokeWidth: width))
                } else {
                    model.setStrokeWidth(width)
                }
            }
        ) { width in
            glyph(index: index(of: width))
        }
    }

    private func index(of width: CGFloat) -> Int {
        EditorModel.strokeWidths.firstIndex(of: width) ?? 0
    }

    @ViewBuilder private func glyph(index: Int) -> some View {
        switch kind {
        case .text:
            Text("A").font(.system(size: [9, 11.5, 14, 16.5][index], weight: .semibold))
        case .counter:
            Circle().frame(width: 5 + CGFloat(index) * 3, height: 5 + CGFloat(index) * 3)
        case .pixelate:
            Image(systemName: "checkerboard.rectangle").font(.system(size: [9, 11, 13, 15][index]))
        case .blur:
            Image(systemName: "drop.halffull").font(.system(size: [9, 11, 13, 15][index]))
        default:
            Capsule().frame(width: 16, height: [1.5, 2.5, 4, 6][index])
        }
    }

    private func label(index: Int, width: CGFloat) -> String {
        let names = ["Small", "Medium", "Large", "Extra large"]
        if isText { return "\(names[index]) text, \(Int(EditorModel.fontSize(forStrokeWidth: width))) pt" }
        if kind == .pixelate || kind == .blur { return ["Light", "Medium", "Strong", "Strongest"][index] }
        return "\(names[index]), \(Int(width)) pt"
    }
}

private struct ArrowStylePicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.ArrowStyle.allCases, selection: model.arrowStyle, segmentWidth: segmentWidth,
            title: \.title, select: model.setArrowStyle
        ) { style in
            ArrowStyleGlyph(style: style).frame(width: 20, height: 12)
        }
    }
}

private struct DashPicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.LineDash.allCases, selection: model.dash, segmentWidth: segmentWidth,
            title: \.title, select: model.setDash
        ) { dash in
            DashGlyph(dash: dash).frame(width: 18, height: 4)
        }
    }
}

private struct CornerPicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: EditorModel.cornerRadii, selection: EditorModel.cornerRadii.first { $0 == model.cornerRadius },
            title: { $0 == 0 ? "Square corners" : "Corner radius \(Int($0)) pt" },
            select: { model.setCornerRadius($0) }
        ) { radius in
            RoundedRectangle(cornerRadius: [0, 2, 3.5, 5.5][EditorModel.cornerRadii.firstIndex(of: radius) ?? 0], style: .continuous)
                .strokeBorder(lineWidth: 1.5)
                .frame(width: 14, height: 14)
        }
    }
}

private struct TextStylePicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.TextStyle.allCases, selection: model.textStyle, segmentWidth: segmentWidth,
            title: \.title, select: model.setTextStyle
        ) { style in
            TextStyleGlyph(style: style)
        }
    }
}

private struct WeightPicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        Picker("Weight", selection: Binding(get: { model.fontWeight }, set: { model.setFontWeight($0) })) {
            ForEach(AnnotationItem.TextWeight.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("Weight")
    }
}

private struct AlignmentPicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.TextAlignment.allCases, selection: model.textAlignment, segmentWidth: segmentWidth,
            title: \.title, select: model.setTextAlignment
        ) { alignment in
            Image(systemName: alignment.symbol).font(.system(size: 12, weight: .medium))
        }
    }
}

private struct CounterStylePicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.CounterStyle.allCases, selection: model.counterStyle, segmentWidth: segmentWidth,
            title: \.title, select: model.setCounterStyle
        ) { style in
            CounterStyleGlyph(style: style)
        }
    }
}

private struct CounterFormatPicker: View {
    @Bindable var model: EditorModel
    var segmentWidth: CGFloat? = 30

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.CounterFormat.allCases, selection: model.counterFormat, segmentWidth: segmentWidth,
            title: \.title, select: model.setCounterFormat
        ) { format in
            Text(format == .numbers ? "12" : "AB")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
    }
}

/// The value the first counter shows, in the format new counters use.
private struct CounterStartStepper: View {
    @Bindable var model: EditorModel
    var showsLabel = true

    var body: some View {
        HStack(spacing: 6) {
            if showsLabel {
                Text("Start")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text(model.counterFormat.label(for: max(model.document.counterStart, 1)))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(minWidth: 18)
            Stepper("Start", value: Binding(get: { model.document.counterStart }, set: { model.setCounterStart($0) }), in: 1...999)
                .labelsHidden()
                .controlSize(.small)
        }
        .fixedSize()
        .help("Number the first counter starts from")
        .accessibilityElement(children: .combine)
    }
}

// MARK: Glyphs

/// The arrow styles drawn left to right in a 20 × 12 box.
private struct ArrowStyleGlyph: View {
    let style: AnnotationItem.ArrowStyle

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            var path = Path()
            switch style {
            case .standard:
                path.addLines([
                    CGPoint(x: 0, y: mid - 0.2), CGPoint(x: 12.5, y: mid - 1.4), CGPoint(x: 9.5, y: mid - 5.5),
                    CGPoint(x: size.width, y: mid), CGPoint(x: 9.5, y: mid + 5.5), CGPoint(x: 12.5, y: mid + 1.4), CGPoint(x: 0, y: mid + 0.2),
                ])
                path.closeSubpath()
            case .filled, .double:
                let from: CGFloat = style == .double ? 6 : 1
                path.addRoundedRect(in: CGRect(x: from, y: mid - 0.8, width: 14 - from, height: 1.6), cornerSize: CGSize(width: 0.8, height: 0.8))
                path.addLines([CGPoint(x: size.width, y: mid), CGPoint(x: 12.5, y: mid - 4.5), CGPoint(x: 12.5, y: mid + 4.5)])
                path.closeSubpath()
                if style == .double {
                    path.addLines([CGPoint(x: 0, y: mid), CGPoint(x: 7.5, y: mid - 4.5), CGPoint(x: 7.5, y: mid + 4.5)])
                    path.closeSubpath()
                }
            case .dot:
                path.addRoundedRect(in: CGRect(x: 1, y: mid - 0.8, width: 15, height: 1.6), cornerSize: CGSize(width: 0.8, height: 0.8))
                path.addEllipse(in: CGRect(x: size.width - 6, y: mid - 3, width: 6, height: 6))
            }
            context.fill(path, with: .foreground)
        }
    }
}

private struct CurveGlyph: View {
    var body: some View {
        Canvas { context, size in
            var curve = Path()
            curve.move(to: CGPoint(x: 1.5, y: size.height - 2))
            curve.addQuadCurve(to: CGPoint(x: size.width - 4, y: 4.5), control: CGPoint(x: 3, y: 2))
            context.stroke(curve, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            var head = Path()
            head.addLines([CGPoint(x: size.width, y: 6.5), CGPoint(x: size.width - 7.5, y: 1), CGPoint(x: size.width - 6, y: 10)])
            head.closeSubpath()
            context.fill(head, with: .foreground)
        }
        .frame(width: 18, height: 14)
    }
}

private struct DashGlyph: View {
    let dash: AnnotationItem.LineDash

    var body: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 1, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
            let pattern: [CGFloat] = switch dash {
            case .solid: []
            case .dashed: [3.5, 3.5]
            case .dotted: [0, 3.5]
            }
            context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: pattern))
        }
    }
}

/// A capital A in each text style, built from the font's own outline so the outline style can be shown hollow.
private struct TextStyleGlyph: View {
    let style: AnnotationItem.TextStyle

    var body: some View {
        switch style {
        case .plain:
            LetterShape().fill()
                .frame(width: 14, height: 14)
        case .outlined:
            LetterShape().stroke(style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
                .frame(width: 14, height: 14)
        case .pill:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .frame(width: 20, height: 15)
                .overlay(LetterShape(size: 10).fill().blendMode(.destinationOut).frame(width: 12, height: 12))
                .compositingGroup()
        case .shadowed:
            LetterShape().fill()
                .shadow(color: .black.opacity(0.55), radius: 0.8, y: 1)
                .frame(width: 14, height: 14)
        }
    }
}

nonisolated private struct LetterShape: Shape {
    var size: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let font = AnnotationRenderer.textFont(size: size, weight: .heavy)
        var characters: [UniChar] = Array("A".utf16)
        var glyph = CGGlyph()
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyph, 1), let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { return Path() }
        let box = outline.boundingBoxOfPath
        var transform = CGAffineTransform(translationX: rect.midX - box.midX, y: rect.midY + box.midY).scaledBy(x: 1, y: -1)
        return Path(outline.copy(using: &transform) ?? outline)
    }
}

private struct CounterStyleGlyph: View {
    let style: AnnotationItem.CounterStyle

    var body: some View {
        switch style {
        case .filled:
            Circle()
                .frame(width: 15, height: 15)
                .overlay(Text("1").font(.system(size: 9, weight: .bold, design: .rounded)).blendMode(.destinationOut))
                .compositingGroup()
        case .outlined:
            Circle()
                .strokeBorder(lineWidth: 1.5)
                .frame(width: 15, height: 15)
                .overlay(Text("1").font(.system(size: 9, weight: .bold, design: .rounded)))
        }
    }
}

extension AnnotationItem.ArrowStyle {
    var title: String {
        switch self {
        case .standard: "Tapered"
        case .filled: "Solid head"
        case .double: "Double-headed"
        case .dot: "Line to a dot"
        }
    }
}

extension AnnotationItem.LineDash {
    var title: String {
        switch self {
        case .solid: "Solid line"
        case .dashed: "Dashed line"
        case .dotted: "Dotted line"
        }
    }
}

extension AnnotationItem.TextStyle {
    var title: String {
        switch self {
        case .plain: "Plain"
        case .outlined: "Outlined"
        case .pill: "Label"
        case .shadowed: "Shadow"
        }
    }
}

extension AnnotationItem.TextWeight {
    var title: String {
        switch self {
        case .regular: "Regular"
        case .medium: "Medium"
        case .bold: "Bold"
        case .heavy: "Heavy"
        }
    }
}

extension AnnotationItem.TextAlignment {
    var title: String {
        switch self {
        case .left: "Align left"
        case .center: "Align centre"
        case .right: "Align right"
        }
    }

    var symbol: String {
        switch self {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }
}

extension AnnotationItem.CounterStyle {
    var title: String {
        switch self {
        case .filled: "Filled"
        case .outlined: "Outlined"
        }
    }
}

extension AnnotationItem.CounterFormat {
    var title: String {
        switch self {
        case .numbers: "Numbers"
        case .letters: "Letters"
        }
    }
}

extension RGBAColor {
    var hexString: String {
        func byte(_ value: Double) -> String { String(format: "%02X", Int((value * 255).rounded())) }
        return "#" + byte(red) + byte(green) + byte(blue)
    }
}

private struct OptionChip: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn ? Color.accentColor.opacity(isHovering ? 0.2 : 0.14) : Color.primary.opacity(isHovering ? 0.1 : 0.06))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Bottom bar

private struct BottomBar: View {
    @Bindable var model: EditorModel
    let actions: EditorActions

    var body: some View {
        HStack(spacing: 10) {
            DocumentChip(model: model, fileForDragging: actions.fileForDragging)
            Divider().frame(height: 20)
            ZoomMenu(model: model, zoom: actions.zoom)
            Spacer(minLength: 12)
            Button("Copy", action: actions.copy)
                .help("Copy the image (⇧⌘C)")
            Menu {
                Button("Save Image As\u{2026}", action: actions.saveAs)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Save as Pellicle Document\u{2026}", action: actions.saveDocument)
                    .keyboardShortcut("s", modifiers: [.command, .option])
            } label: {
                Text("Save")
            } primaryAction: {
                actions.save()
            }
            .menuStyle(.button)
            .fixedSize()
            .help(model.documentURL == nil ? "Save to the capture folder (⌘S)" : "Save \u{201C}\(model.name)\u{201D} (⌘S)")
            Button("Done", action: actions.done)
                .buttonStyle(.borderedProminent)
                .help("Copy the image and close (⌘↩)")
        }
        .controlSize(.large)
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(height: 54)
        .background(.bar)
    }
}

/// The image as a draggable document: thumbnail, name and pixel size.
private struct DocumentChip: View {
    @Bindable var model: EditorModel
    let fileForDragging: () -> URL?
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            thumbnail
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(dimensions)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .opacity(isHovering ? 1 : 0)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 40)
        .frame(maxWidth: 300, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(isHovering ? 0.07 : 0)))
        .overlay(DragSource(fileForDragging: fileForDragging, isHovering: $isHovering))
        .fixedSize()
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help("Drag into another app to share the image")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.name), \(dimensions). Drag to share the image")
    }

    private var dimensions: String {
        let size = model.pixelSize
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    @ViewBuilder private var thumbnail: some View {
        let _ = model.document
        if let image = model.canvasImage() {
            let aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(aspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                .frame(width: 40, height: 28)
        }
    }
}

private struct ZoomMenu: View {
    @Bindable var model: EditorModel
    let zoom: (ZoomCommand) -> Void

    var body: some View {
        Menu {
            Button("Zoom In") { zoom(.zoomIn) }.keyboardShortcut("+", modifiers: .command)
            Button("Zoom Out") { zoom(.zoomOut) }.keyboardShortcut("-", modifiers: .command)
            Divider()
            Toggle("Zoom to Fit", isOn: Binding(get: { model.zoomsToFit }, set: { _ in zoom(.fit) }))
                .keyboardShortcut("0", modifiers: .command)
            Button("Actual Size") { zoom(.actualSize) }.keyboardShortcut("1", modifiers: .command)
            Divider()
            ForEach([0.5, 1, 2, 4] as [CGFloat], id: \.self) { level in
                Button(CanvasViewport.label(for: level)) { zoom(.level(level)) }
            }
        } label: {
            Text(CanvasViewport.label(for: model.zoom))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help("Zoom (pinch, or ⌘-scroll)")
        .accessibilityLabel("Zoom \(CanvasViewport.label(for: model.zoom))")
    }
}

private struct DragSource: NSViewRepresentable {
    let fileForDragging: () -> URL?
    @Binding var isHovering: Bool

    func makeNSView(context: Context) -> DragSourceView {
        DragSourceView(fileForDragging: fileForDragging) { isHovering = $0 }
    }

    func updateNSView(_ nsView: DragSourceView, context: Context) {
        nsView.fileForDragging = fileForDragging
        nsView.onHover = { isHovering = $0 }
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var fileForDragging: () -> URL?
    var onHover: (Bool) -> Void

    init(fileForDragging: @escaping () -> URL?, onHover: @escaping (Bool) -> Void) {
        self.fileForDragging = fileForDragging
        self.onHover = onHover
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDragged(with event: NSEvent) {
        guard let url = fileForDragging() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(contentsOf: url)
        let size = preview.map { fit($0.size, in: NSSize(width: 180, height: 130)) } ?? bounds.size
        let location = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: location.x - size.width / 2, y: location.y - size.height / 2, width: size.width, height: size.height), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    private func fit(_ size: NSSize, in box: NSSize) -> NSSize {
        guard size.width > 0, size.height > 0 else { return box }
        let factor = min(box.width / size.width, box.height / size.height, 1)
        return NSSize(width: size.width * factor, height: size.height * factor)
    }
}

// MARK: Sidebar

private struct SidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SliderRow: View {
    let value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit = ""
    let set: (Double) -> Void
    let editingChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { value }, set: { set(($0 / step).rounded() * step) }), in: range, onEditingChanged: editingChanged)
                .controlSize(.small)
            Text("\(Int(value.rounded()))\(unit)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }
}

private struct InspectorPanel: View {
    @Bindable var model: EditorModel

    private var items: [AnnotationItem] { model.selectedItems }
    private var kind: AnnotationItem.Kind? { model.styleKind }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let kind {
                    if kind.usesColor { colorSection }
                    if kind.usesSize { sizeSection(kind) }
                    optionsSection(kind)
                } else if items.contains(where: { $0.kind.usesColor }) {
                    colorSection
                }
                if let item = model.selectedItem { PositionSection(model: model, item: item) }
                if !items.isEmpty { arrangeSection }
                if items.isEmpty && model.tool == .select { ShortcutList() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(.background)
    }

    private var colorSection: some View {
        SidebarSection(title: "Colour") {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 1), count: 9), alignment: .leading, spacing: 4) {
                ForEach(PaletteColor.presets) { preset in
                    Swatch(color: preset.color, isSelected: model.displayColor.sameHue(as: preset.color), size: 16, help: preset.name) {
                        model.pickPreset(preset.color)
                    }
                }
            }
            HStack(spacing: 6) {
                CustomColorWell(model: model, size: 16)
                if model.recentColors.isEmpty {
                    Text("Custom").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Divider().frame(height: 16).padding(.horizontal, 2)
                    RecentColorsRow(model: model, size: 16)
                }
            }
            if kind?.usesOpacity ?? items.contains(where: { $0.kind.usesOpacity }) {
                OpacitySlider(model: model)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: headerSymbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(0.13)))
            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle).font(.system(size: 13, weight: .semibold))
                Text(headerSubtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var headerSymbol: String {
        if items.count > 1 { return "square.on.square" }
        if let item = items.first { return item.kind.tool.symbol }
        return model.tool.symbol
    }

    private var headerTitle: String {
        if items.count > 1 { return "\(items.count) Items" }
        if let item = items.first { return item.kind.title }
        return model.tool.title
    }

    private var headerSubtitle: String {
        if !items.isEmpty { return items.count > 1 ? "Changes apply to all of them" : "Selected" }
        return model.tool.kind == nil ? "Select an item to edit it" : "Style for new items"
    }

    private var liveEditing: (Bool) -> Void {
        { editing in
            if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
        }
    }

    @ViewBuilder private func sizeSection(_ kind: AnnotationItem.Kind) -> some View {
        switch kind {
        case .text:
            SidebarSection(title: "Text size") {
                SliderRow(value: model.fontSize, range: 10...120, unit: " pt", set: { model.setFontSize($0, live: true) }, editingChanged: liveEditing)
            }
        case .pixelate, .blur:
            SidebarSection(title: "Strength") {
                SliderRow(value: model.strokeWidth, range: 1...24, set: { model.setStrokeWidth($0, live: true) }, editingChanged: liveEditing)
            }
        default:
            SidebarSection(title: kind == .counter ? "Size" : "Stroke width") {
                SliderRow(value: model.strokeWidth, range: 1...24, unit: " pt", set: { model.setStrokeWidth($0, live: true) }, editingChanged: liveEditing)
            }
        }
    }

    @ViewBuilder private func optionsSection(_ kind: AnnotationItem.Kind) -> some View {
        switch kind {
        case .arrow:
            SidebarSection(title: "Style") {
                ArrowStylePicker(model: model, segmentWidth: nil)
                Toggle("Curved", isOn: Binding(get: { model.curvedArrows }, set: { model.setCurvedArrows($0) }))
                    .toggleStyle(EditorSwitchStyle())
            }
            SidebarSection(title: "Line") {
                DashPicker(model: model, segmentWidth: nil)
            }
        case .line:
            SidebarSection(title: "Line") {
                DashPicker(model: model, segmentWidth: nil)
            }
        case .rectangle, .ellipse:
            SidebarSection(title: "Shape") {
                Toggle("Fill", isOn: Binding(get: { model.filled }, set: { model.setFilled($0) }))
                    .toggleStyle(EditorSwitchStyle())
                DashPicker(model: model, segmentWidth: nil)
                    .disabled(model.filled)
            }
            if kind == .rectangle { cornerSection }
        case .text:
            SidebarSection(title: "Style") {
                TextStylePicker(model: model, segmentWidth: nil)
            }
            SidebarSection(title: "Weight") {
                Picker("Weight", selection: Binding(get: { model.fontWeight }, set: { model.setFontWeight($0) })) {
                    ForEach(AnnotationItem.TextWeight.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }
            SidebarSection(title: "Alignment") {
                AlignmentPicker(model: model, segmentWidth: nil)
            }
        case .counter:
            SidebarSection(title: "Style") {
                CounterStylePicker(model: model, segmentWidth: nil)
            }
            SidebarSection(title: "Sequence") {
                CounterFormatPicker(model: model, segmentWidth: nil)
                HStack {
                    Text("Starts at").font(.system(size: 12))
                    Spacer(minLength: 8)
                    CounterStartStepper(model: model, showsLabel: false)
                }
                Text("Counters number themselves in the order you place them.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .highlighter:
            SidebarSection(title: "Options") {
                Toggle("Straighten level strokes", isOn: $model.straightensHighlighter)
                    .toggleStyle(EditorSwitchStyle())
            }
        case .pixelate, .blur, .spotlight, .blackout:
            cornerSection
        case .pen:
            EmptyView()
        }
    }

    private var cornerSection: some View {
        SidebarSection(title: "Corner radius") {
            SliderRow(value: model.cornerRadius, range: 0...40, unit: " pt", set: { model.setCornerRadius($0, live: true) }, editingChanged: liveEditing)
        }
    }

    private var arrangeSection: some View {
        SidebarSection(title: "Arrange") {
            HStack(spacing: 2) {
                arrangeButton(.back, "square.3.layers.3d.bottom.filled", "Send to Back (⇧⌘[)")
                arrangeButton(.backward, "square.2.layers.3d.bottom.filled", "Send Backward (⌘[)")
                arrangeButton(.forward, "square.2.layers.3d.top.filled", "Bring Forward (⌘])")
                arrangeButton(.front, "square.3.layers.3d.top.filled", "Bring to Front (⇧⌘])")
                Spacer(minLength: 4)
                Button { model.duplicateSelection() } label: { Image(systemName: "plus.square.on.square") }
                    .buttonStyle(BarButtonStyle())
                    .help("Duplicate (⌘D)")
                    .accessibilityLabel("Duplicate")
                Button { model.deleteSelected() } label: { Image(systemName: "trash") }
                    .buttonStyle(BarButtonStyle())
                    .help("Delete (⌫)")
                    .accessibilityLabel("Delete")
            }
        }
    }

    private func arrangeButton(_ arrangement: Arrangement, _ symbol: String, _ help: String) -> some View {
        Button { model.arrangeSelection(arrangement) } label: { Image(systemName: symbol) }
            .buttonStyle(BarButtonStyle())
            .disabled(!model.canArrange(arrangement))
            .help(help)
            .accessibilityLabel(String(help.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces))
    }
}

/// Position and size of the selected item in image pixels, typed or nudged.
private struct PositionSection: View {
    @Bindable var model: EditorModel
    let item: AnnotationItem

    private var scale: CGFloat { model.document.scale }
    private var frame: CGRect { AnnotationRenderer.bounds(of: item) }

    var body: some View {
        SidebarSection(title: item.kind.isBox ? "Position and size" : "Position") {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    field("X", frame.minX) { setFrame(x: $0) }
                    field("Y", frame.minY) { setFrame(y: $0) }
                }
                if item.kind.isBox {
                    GridRow {
                        field("W", frame.width) { setFrame(width: $0) }
                        field("H", frame.height) { setFrame(height: $0) }
                    }
                }
            }
        }
    }

    private func field(_ label: String, _ value: CGFloat, set: @escaping (CGFloat) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 12)
            TextField(label, value: Binding(get: { Int((value * scale).rounded()) }, set: { set(CGFloat($0) / scale) }), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(.system(size: 11).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                .accessibilityLabel(label == "W" ? "Width" : label == "H" ? "Height" : label)
        }
    }

    private func setFrame(x: CGFloat? = nil, y: CGFloat? = nil, width: CGFloat? = nil, height: CGFloat? = nil) {
        var rect = frame
        rect.origin.x = x ?? rect.minX
        rect.origin.y = y ?? rect.minY
        rect.size.width = max(1, width ?? rect.width)
        rect.size.height = max(1, height ?? rect.height)
        model.setFrame(of: item.id, to: rect)
    }
}

/// A quiet reference for the select tool's empty inspector.
private struct ShortcutList: View {
    private let rows: [(String, String)] = [
        ("Copy, paste, duplicate", "⌘C  ⌘V  ⌘D"),
        ("Select all", "⌘A"),
        ("Move by 1 or 10 px", "←  ⇧←"),
        ("Duplicate while moving", "⌥ drag"),
        ("Pan", "Space drag"),
        ("Zoom in, out, to fit", "⌘+  ⌘−  ⌘0"),
        ("Actual size", "⌘1"),
        ("Next item", "⇥"),
    ]

    var body: some View {
        SidebarSection(title: "Shortcuts") {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(rows, id: \.0) { label, keys in
                    HStack {
                        Text(label).font(.system(size: 12))
                        Spacer(minLength: 8)
                        Text(keys)
                            .font(.system(size: 11, weight: .medium).monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Divider().padding(.vertical, 2)
                Text("Each tool has a letter, shown in its tooltip.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Beautify

private struct BeautifyPanel: View {
    @Bindable var model: EditorModel

    private var style: BeautifyStyle { model.document.style }
    private let backgrounds: [BeautifyStyle.Background] = [.none] + BeautifyStyle.gradients + BeautifyStyle.solids

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Toggle(isOn: Binding(
                    get: { style.enabled },
                    set: { value in
                        model.checkpoint()
                        model.document.style.enabled = value
                    }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Beautify").font(.system(size: 13, weight: .semibold))
                        Text("Frame the image for sharing").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(EditorSwitchStyle())

                Group {
                    SidebarSection(title: "Background") {
                        let columns = Array(repeating: GridItem(.fixed(30), spacing: 3), count: 7)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                            ForEach(Array(backgrounds.enumerated()), id: \.offset) { _, background in
                                BackgroundSwatch(background: background, isSelected: style.background == background) { setBackground(background) }
                            }
                            Button {
                                var initial = RGBAColor.white
                                if case .solid(let color) = style.background { initial = color }
                                ColorPanelBridge.shared.open(initial: initial, target: .background, for: model)
                            } label: {
                                Circle()
                                    .strokeBorder(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 3)
                                    .overlay(Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary))
                                    .frame(width: 24, height: 24)
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(!backgrounds.contains(style.background) ? Color.accentColor : .clear, lineWidth: 2))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Custom colour")
                            .accessibilityLabel("Custom colour")
                        }
                    }

                    SidebarSection(title: "Padding") {
                        slider(value: \.padding, range: 0...160)
                    }
                    SidebarSection(title: "Corner radius") {
                        slider(value: \.cornerRadius, range: 0...40)
                    }
                    Toggle("Drop shadow", isOn: Binding(
                        get: { style.shadow },
                        set: { value in model.updateStyle { $0.shadow = value } }
                    ))
                    .toggleStyle(EditorSwitchStyle())

                    SidebarSection(title: "Aspect ratio") {
                        Picker("Aspect ratio", selection: Binding(
                            get: { style.aspect },
                            set: { value in model.updateStyle { $0.aspect = value } }
                        )) {
                            ForEach(BeautifyStyle.Aspect.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                .opacity(style.enabled ? 1 : 0.55)
            }
            .padding(16)
        }
        .background(.background)
    }

    private func setBackground(_ background: BeautifyStyle.Background) {
        model.updateStyle { $0.background = background }
    }

    private func slider(value keyPath: WritableKeyPath<BeautifyStyle, CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        SliderRow(
            value: style[keyPath: keyPath], range: Double(range.lowerBound)...Double(range.upperBound), unit: " pt",
            set: { value in model.updateStyle(checkpointFirst: false) { $0[keyPath: keyPath] = value } },
            editingChanged: { editing in
                if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
            }
        )
    }
}

private struct BackgroundSwatch: View {
    let background: BeautifyStyle.Background
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            fill
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var fill: some View {
        switch background {
        case .none:
            ZStack {
                Color.primary.opacity(0.05)
                Image(systemName: "circle.slash").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        case .solid(let color):
            color.swiftUIColor
        case .gradient(let from, let to):
            LinearGradient(colors: [from.swiftUIColor, to.swiftUIColor], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var helpText: String {
        switch background {
        case .none: "No background"
        case .solid: "Solid colour"
        case .gradient: "Gradient"
        }
    }
}

enum ColorPanelTarget {
    case annotation, background
}

/// The shared NSColorPanel edits whichever editor is in front, and only the target that editor last opened it for.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    /// The recent colour this panel session added, replaced as the colour keeps changing.
    private var sessionColor: RGBAColor?

    func open(initial: RGBAColor, target: ColorPanelTarget, for model: EditorModel) {
        model.colorPanelTarget = target
        sessionColor = nil
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = target == .annotation
        panel.isContinuous = true
        panel.color = NSColor(cgColor: initial.cgColor) ?? .systemRed
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.orderFront(nil)
    }

    func disconnect() {
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let model = EditorWindowController.frontmostModel, let target = model.colorPanelTarget,
              let picked = RGBAColor(sender.color) else { return }
        switch target {
        case .annotation:
            model.setColor(picked, coalescing: true)
            model.noteRecentColor(picked, replacing: sessionColor)
            sessionColor = picked.withAlpha(1)
        case .background: model.setBackgroundColor(picked.withAlpha(1))
        }
    }
}
