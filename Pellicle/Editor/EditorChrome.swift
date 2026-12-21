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
    var pin: () -> Void
    var fileForDragging: () -> URL?
    var print: () -> Void
    var zoom: (ZoomCommand) -> Void
    var crop: (CropCommand) -> Void
}

enum CropCommand {
    case apply, cancel
    case aspect(CropAspect)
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
        case .crop: "Edges snap to the image, hold ⌘ to drag freely"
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
        case .image: "Image"
        }
    }

    var tool: EditorTool {
        EditorTool.allCases.first { $0.kind == self } ?? .select
    }

    var usesColor: Bool { self != .pixelate && self != .blur && self != .spotlight && self != .image }
    var usesOpacity: Bool { usesColor && self != .blackout }
    var usesSize: Bool { self != .spotlight && self != .blackout && self != .image }

    var symbol: String { self == .image ? "photo" : tool.symbol }
}

// MARK: Shared controls

/// The editor's icon buttons: the shared icon button, plus an accent fill for the chosen tool.
private struct BarButtonStyle: ButtonStyle {
    var isSelected = false
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        BarButtonBody(configuration: configuration, isSelected: isSelected, isOn: isOn)
    }
}

private struct BarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    private let size = Design.IconButton.Size.small

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Design.IconButton.cornerRadius, style: .continuous)
        configuration.label
            .font(size.symbolFont)
            .frame(width: size.height, height: size.height)
            .foregroundStyle(foreground)
            .background(shape.fill(fill))
            .contentShape(shape)
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: Motion.hover), value: isHovering)
            .animation(.easeOut(duration: Motion.hover), value: isSelected)
    }

    private var foreground: Color {
        if !isEnabled { return Color(nsColor: .tertiaryLabelColor) }
        return isSelected ? .white : Color(nsColor: .labelColor)
    }

    private var fill: Color {
        if isSelected { return configuration.isPressed ? Color.accentColor.opacity(0.85) : .accentColor }
        guard isEnabled else { return .clear }
        let alpha = Design.IconButton.fillAlpha(hovered: isHovering, pressed: configuration.isPressed, on: isOn)
        return Color(nsColor: .labelColor).opacity(alpha)
    }
}

/// The hairline between groups in a bar: 12pt from item to item across it.
private struct GroupDivider: View {
    var body: some View {
        Divider()
            .frame(height: Design.Bar.dividerHeight)
            .padding(.horizontal, (Design.Bar.groupSpacing - Design.Bar.itemSpacing * 2 - 1) / 2)
    }
}

/// A switch that reads the same in front and background windows.
struct EditorSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: Design.Space.sm) {
                configuration.label
                    .font(Design.Typography.label.font)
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
        HStack(spacing: Design.Bar.itemSpacing) {
            ForEach(Array(EditorTool.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { GroupDivider() }
                ForEach(group) { tool in
                    Button { model.tool = tool } label: { Image(systemName: tool.symbol) }
                        .buttonStyle(BarButtonStyle(isSelected: model.tool == tool))
                        .help(tool.helpText)
                        .accessibilityLabel(tool.title)
                        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
            }
            Button { model.showsResize.toggle() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(BarButtonStyle(isOn: model.showsResize || !model.document.isNativeSize))
                .help("Resize Image (⌥⌘R)")
                .accessibilityLabel("Resize Image")
                .popover(isPresented: $model.showsResize, arrowEdge: .bottom) {
                    ResizePanel(model: model)
                }
        }
        .fixedSize()
    }
}

/// The export's size, typed in pixels or picked as a percentage; it changes the image that leaves the editor.
struct ResizePanel: View {
    @Bindable var model: EditorModel
    @State private var width = 0
    @State private var height = 0
    @State private var keepsAspect = true

    private var base: CGSize { model.framedPixelSize }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.md) {
            Text("Resize Image")
                .font(Design.Typography.emphasis.font)
            HStack(spacing: Design.Space.sm) {
                field("Width", value: $width) { model.setOutputScale(ImageResize.scale(width: CGFloat($0), base: base, current: model.document.outputScale, keepsAspect: keepsAspect)) }
                Button { keepsAspect.toggle(); if keepsAspect { relink() } } label: {
                    Image(systemName: keepsAspect ? "link" : "link.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(keepsAspect ? Color.accentColor : .secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
                .help(keepsAspect ? "Keeping the proportions" : "Width and height change separately")
                .accessibilityLabel("Keep proportions")
                .accessibilityAddTraits(keepsAspect ? .isSelected : [])
                field("Height", value: $height) { model.setOutputScale(ImageResize.scale(height: CGFloat($0), base: base, current: model.document.outputScale, keepsAspect: keepsAspect)) }
            }
            GlyphPicker(
                values: ImageResize.percentages, selection: ImageResize.percent(of: model.document.outputScale),
                segmentWidth: nil, title: { "\($0)% of the original size" },
                select: { model.setOutputScale(ImageResize.scale(percent: $0)); keepsAspect = true }
            ) { percent in
                Text("\(percent)%")
                    .font(Design.Typography.label.font.monospacedDigit())
            }
            HStack(spacing: Design.Space.sm) {
                Text("Original \(Dimensions.pixels(Int(base.width), Int(base.height))) px")
                    .font(Design.Typography.caption.font)
                    .foregroundStyle(.secondary)
                Spacer(minLength: Design.Space.md)
                if model.document.scale > 1 {
                    Button("1x") {
                        model.setOutputScale(ImageResize.standardResolution(pixelsPerPoint: model.document.scale))
                        keepsAspect = true
                    }
                    .controlSize(.small)
                    .help("Standard resolution: one pixel per point, the size it shows at on screen")
                }
                Button("Reset") {
                    model.setOutputScale(CGSize(width: 1, height: 1))
                    keepsAspect = true
                }
                .controlSize(.small)
                .disabled(model.document.isNativeSize)
            }
        }
        .padding(Design.Space.lg)
        .frame(width: 284)
        .onAppear(perform: sync)
        .onChange(of: model.document.outputScale) { sync() }
        .onChange(of: base) { sync() }
    }

    private func field(_ title: String, value: Binding<Int>, commit: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Design.Typography.caption.font)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.grouping(.never))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(Design.Typography.body.font.monospacedDigit())
                    .frame(width: 84)
                    .onSubmit { commit(value.wrappedValue) }
                Text("px")
                    .font(Design.Typography.label.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sync() {
        let pixels = ImageResize.pixels(base: base, scale: model.document.outputScale)
        width = Int(pixels.width)
        height = Int(pixels.height)
        if ImageResize.percent(of: model.document.outputScale) == nil { keepsAspect = false }
    }

    /// Linking again brings the height back in proportion to the width.
    private func relink() {
        model.setOutputScale(ImageResize.scale(width: CGFloat(width), base: base, current: model.document.outputScale, keepsAspect: true))
    }
}

struct EditorTrailingBar: View {
    @Bindable var model: EditorModel
    let turn: (CanvasTurn) -> Void
    /// Opens the Share menu under the given view.
    let share: (NSView) -> Void
    @State private var shareAnchor = ShareAnchor()

    var body: some View {
        HStack(spacing: Design.Bar.itemSpacing) {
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
            GroupDivider()
            Button { model.showsCanvasPopover.toggle() } label: { Image(systemName: "crop.rotate") }
                .buttonStyle(BarButtonStyle(isOn: model.showsCanvasPopover))
                .help("Rotate, flip and expand the canvas")
                .accessibilityLabel("Canvas")
                .popover(isPresented: $model.showsCanvasPopover, arrowEdge: .bottom) {
                    CanvasPopover(model: model, turn: turn)
                }
            Button { toggle(.beautify) } label: { Image(systemName: "photo.artframe") }
                .buttonStyle(BarButtonStyle(isOn: model.sidebar == .beautify))
                .help("Background, padding and shadow")
                .accessibilityLabel("Beautify")
                .accessibilityAddTraits(model.sidebar == .beautify ? .isSelected : [])
            Button { toggle(.inspector) } label: { Image(systemName: "sidebar.right") }
                .buttonStyle(BarButtonStyle(isOn: model.sidebar == .inspector))
                .help("Inspector (⌥⌘I)")
                .accessibilityLabel("Inspector")
                .accessibilityAddTraits(model.sidebar == .inspector ? .isSelected : [])
            GroupDivider()
            Button { if let view = shareAnchor.view { share(view) } } label: { Image(systemName: Design.Symbol.share) }
                .buttonStyle(BarButtonStyle())
                .shareAnchor(shareAnchor)
                .help("Share")
                .accessibilityLabel("Share")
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
            OptionsBar(model: model, crop: actions.crop)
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
    let crop: (CropCommand) -> Void

    private var kind: AnnotationItem.Kind? { model.styleKind }

    var body: some View {
        HStack(spacing: Design.Space.md) {
            if model.tool == .crop {
                CropAspectPicker(selection: model.cropAspect) { crop(.aspect($0)) }
                Spacer(minLength: 0)
                Button("Cancel") { crop(.cancel) }
                    .help("Keep the image as it was (Esc)")
                Button("Apply") { crop(.apply) }
                    .buttonStyle(.borderedProminent)
                    .help("Crop to the box (Return)")
            } else {
                if let kind {
                    if kind.usesColor {
                        ColorRow(model: model)
                    }
                    if kind.usesSize {
                        if kind.usesColor { divider }
                        SizePicker(model: model, kind: kind)
                    }
                    options(for: kind)
                } else if model.selectedIDs.isEmpty {
                    hint("Click an item to select it, or drag to select several.")
                } else {
                    ColorRow(model: model)
                    if model.sidebar != .inspector {
                        Text("\(model.selectedIDs.count) items")
                            .font(Design.Typography.label.font)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Design.Space.md)
        .frame(height: Design.Bar.floatingHeight)
        .background(.bar)
        .animation(.easeOut(duration: Motion.hover), value: kind)
    }

    private var divider: some View {
        Divider().frame(height: Design.Bar.dividerHeight)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Design.Typography.label.font)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 4)
    }

    @ViewBuilder private func options(for kind: AnnotationItem.Kind) -> some View {
        switch kind {
        case .arrow:
            divider
            ArrowShapePicker(model: model)
            ArrowStylePicker(model: model)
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
            OptionChip(title: "Fit to Text", symbol: "arrow.up.and.down.text.horizontal", isOn: model.fitsHighlighterToText) {
                model.fitsHighlighterToText.toggle()
                if model.fitsHighlighterToText { model.prepareTextLines() }
            }
            .help("A straight stroke over text takes the height of the line under it")
            .disabled(!model.straightensHighlighter)
        case .blackout:
            divider
            CornerPicker(model: model)
            hint("Covers what's underneath with solid color.")
        case .pixelate, .blur:
            divider
            CornerPicker(model: model)
            divider
            FilterModePicker(model: model, kind: kind)
        case .spotlight:
            CornerPicker(model: model)
            hint("Drag over the part to keep bright.")
        case .pen:
            EmptyView()
        case .image:
            hint("Drag a corner to resize, hold Shift to stretch.")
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
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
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

    private var isCustom: Bool { !PaletteColor.presets.contains { $0.color.sameHue(as: model.displayColor) } }

    var body: some View {
        Button { model.showsColorPopover.toggle() } label: {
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
        .help("More colors and opacity")
        .accessibilityLabel("More colors and opacity")
        .popover(isPresented: $model.showsColorPopover, arrowEdge: .bottom) {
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
            .accessibilityLabel("Recent colors")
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
            SavedColorsSection(model: model)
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
                Button("More Colors…") {
                    ColorPanelBridge.shared.open(initial: model.displayColor, target: .annotation, for: model)
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// Colours the user keeps, with a button that saves the current one. Right-click a saved colour to remove it.
private struct SavedColorsSection: View {
    @Bindable var model: EditorModel

    private var current: RGBAColor { model.displayColor.withAlpha(1) }
    private var isSaved: Bool { SavedColors.contains(current, in: model.savedColors) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saved").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 4), count: 9), alignment: .leading, spacing: 4) {
                ForEach(model.savedColors, id: \.self) { color in
                    Swatch(color: color, isSelected: model.displayColor.sameHue(as: color), size: 20, help: color.hexString) {
                        model.pickPreset(color)
                    }
                    .contextMenu {
                        Button("Remove Color") { model.removeSavedColor(color) }
                    }
                }
                Button { model.saveColor(current) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
                        .padding(3)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isSaved)
                .opacity(isSaved ? 0.4 : 1)
                .help(isSaved ? "This color is saved" : "Save this color")
                .accessibilityLabel("Save this color")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Saved colors")
    }
}

/// A swatch for no colour: a checkerboard with a slash, for a transparent fill.
private struct ClearSwatch: View {
    let isSelected: Bool
    let size: CGFloat
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Canvas { context, canvasSize in
                let cell = canvasSize.width / 4
                for row in 0..<4 {
                    for column in 0..<4 where (row + column) % 2 == 0 {
                        context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(.primary.opacity(0.16)))
                    }
                }
                var slash = Path()
                slash.move(to: CGPoint(x: canvasSize.width * 0.82, y: canvasSize.height * 0.18))
                slash.addLine(to: CGPoint(x: canvasSize.width * 0.18, y: canvasSize.height * 0.82))
                context.stroke(slash, with: .color(Color(nsColor: .systemRed)), lineWidth: 1.5)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
            .frame(width: size, height: size)
            .scaleEffect(isHovering && !isSelected ? 1.1 : 1)
            .padding(3)
            .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.12), value: isHovering)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Transparent")
        .accessibilityLabel("Transparent")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One of several options that can each be on, in a segment track: on ones sit on a raised knob.
private struct SideToggle: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Design.Typography.label.font)
                .foregroundStyle(Color.primary.opacity(isOn ? 1 : Design.Segment.idleAlpha))
                .frame(maxWidth: .infinity)
                .frame(height: Design.ControlHeight.mini)
                .background {
                    if isOn {
                        SegmentKnob()
                    } else if isHovering {
                        RoundedRectangle(cornerRadius: Design.Segment.knobRadius, style: .continuous)
                            .fill(Color.primary.opacity(Design.IconButton.hoverAlpha))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.snappy(duration: 0.18), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Rotate and flip the whole picture, and add room around it.
private struct CanvasPopover: View {
    @Bindable var model: EditorModel
    let turn: (CanvasTurn) -> Void
    @State private var sides: Set<Side> = Set(Side.allCases)

    enum Side: String, CaseIterable {
        case top, bottom, left, right

        var title: String { rawValue.capitalized }
    }

    private var padding: CanvasPadding { model.document.canvasPadding }
    private var amount: CGFloat { max(padding.top, padding.bottom, padding.left, padding.right) }
    /// White and ink first, as the usual canvas colours, then the rest of the palette and the saved colours.
    private var fills: [(color: RGBAColor, name: String)] {
        let palette = PaletteColor.presets.suffix(2) + PaletteColor.presets.dropLast(2)
        let saved = model.savedColors.filter { color in !palette.contains { $0.color.isClose(to: color) } }
        return palette.map { ($0.color, $0.name) } + saved.map { ($0, $0.hexString) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.lg) {
            SidebarSection(title: "Rotate and flip") {
                HStack(spacing: 0) {
                    turnButton(.rotateLeft, "rotate.left", "Rotate Left (⌘L)")
                    turnButton(.rotateRight, "rotate.right", "Rotate Right (⌘R)")
                    turnButton(.flipHorizontal, "arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip Horizontal")
                    turnButton(.flipVertical, "arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip Vertical")
                }
                .segmentTrack()
            }
            SidebarSection(title: "Expand canvas") {
                SliderRow(
                    value: Double(amount), range: 0...400, unit: " pt",
                    set: { apply(amount: CGFloat($0), live: true) },
                    editingChanged: { editing in if !editing { model.endLiveChange() } }
                )
                HStack(spacing: 0) {
                    ForEach(Side.allCases, id: \.self) { side in
                        SideToggle(title: side.title, isOn: sides.contains(side)) { toggle(side) }
                            .help(sides.contains(side) ? "Stop adding room on the \(side.rawValue)" : "Add room on the \(side.rawValue)")
                    }
                }
                .segmentTrack()
            }
            SidebarSection(title: "Fill") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 3), count: 10), alignment: .leading, spacing: 3) {
                    ClearSwatch(isSelected: model.document.canvasFill == nil, size: 18) { model.setCanvasFill(nil) }
                    ForEach(fills, id: \.color) { fill in
                        Swatch(color: fill.color, isSelected: model.document.canvasFill == fill.color, size: 18, help: fill.name) {
                            model.setCanvasFill(fill.color)
                        }
                    }
                }
                .disabled(padding.isZero)
                .opacity(padding.isZero ? 0.45 : 1)
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { syncSides() }
    }

    private func turnButton(_ value: CanvasTurn, _ symbol: String, _ help: String) -> some View {
        Button { turn(value) } label: {
            Image(systemName: symbol)
                .font(Design.IconButton.Size.small.symbolFont)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(IconButtonStyle(size: .mini))
        .help(help)
        .accessibilityLabel(String(help.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces))
    }

    private func syncSides() {
        let added = Side.allCases.filter { side in
            switch side {
            case .top: padding.top > 0
            case .bottom: padding.bottom > 0
            case .left: padding.left > 0
            case .right: padding.right > 0
            }
        }
        if !added.isEmpty { sides = Set(added) }
    }

    private func toggle(_ side: Side) {
        if sides.contains(side) {
            guard sides.count > 1 else { return }
            sides.remove(side)
        } else {
            sides.insert(side)
        }
        if amount > 0 { apply(amount: amount, live: false) }
    }

    private func apply(amount: CGFloat, live: Bool) {
        model.setCanvasPadding(CanvasPadding(
            top: sides.contains(.top) ? amount : 0, left: sides.contains(.left) ? amount : 0,
            bottom: sides.contains(.bottom) ? amount : 0, right: sides.contains(.right) ? amount : 0
        ), live: live)
    }
}

private struct OpacitySlider: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            Text("Opacity")
                .font(Design.Typography.label.font)
                .frame(width: 52, alignment: .leading)
            Slider(value: Binding(get: { model.color.alpha }, set: { model.setOpacity(($0 * 100).rounded() / 100, live: true) }), in: 0.1...1) { editing in
                if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
            }
            .controlSize(.small)
            Text("\(Int((model.color.alpha * 100).rounded()))%")
                .font(Design.Typography.caption.font)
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
        .segmentTrack()
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.snappy(duration: 0.2), value: selection)
        .fixedSize(horizontal: segmentWidth != nil, vertical: false)
    }
}

/// The raised knob behind the chosen option.
struct SegmentKnob: View {
    var body: some View {
        let shadow = Design.Segment.shadow
        RoundedRectangle(cornerRadius: Design.Segment.knobRadius, style: .continuous)
            .fill(Color(nsColor: Design.Segment.fill))
            .shadow(color: shadow.color, radius: shadow.radius, y: shadow.y)
    }
}

extension View {
    /// The recessed track a group of options sits in.
    func segmentTrack() -> some View {
        padding(Design.Segment.inset)
            .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(Color.primary.opacity(Design.Segment.trackAlpha)))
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
                .foregroundStyle(Color.primary.opacity(isSelected ? 1 : Design.Segment.idleAlpha))
                .frame(width: width, height: Design.ControlHeight.mini)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .background {
                    if isSelected {
                        SegmentKnob()
                            .matchedGeometryEffect(id: "knob", in: namespace)
                    } else if isHovering {
                        RoundedRectangle(cornerRadius: Design.Segment.knobRadius, style: .continuous)
                            .fill(Color.primary.opacity(Design.IconButton.hoverAlpha))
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
            PixelGlyph(cells: [7, 5, 3, 2][index])
        case .blur:
            Circle()
                .frame(width: 11, height: 11)
                .blur(radius: [0.4, 1, 1.7, 2.6][index])
        default:
            Capsule().frame(width: 16, height: [1.5, 2.5, 4, 6][index])
        }
    }

    private func label(index: Int, width: CGFloat) -> String {
        let names = ["Small", "Medium", "Large", "Extra large"]
        let scale = model.document.scale
        if isText { return "\(names[index]) text, \(Int((EditorModel.fontSize(forStrokeWidth: width) * scale).rounded())) px" }
        if kind == .pixelate { return ["Fine", "Medium", "Coarse", "Blocky"][index] }
        if kind == .blur { return ["Light", "Medium", "Strong", "Strongest"][index] }
        return "\(names[index]), \(Int((width * scale).rounded())) px"
    }
}

private struct ArrowStylePicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.ArrowStyle.allCases, selection: model.arrowStyle,
            title: \.title, select: model.setArrowStyle
        ) { style in
            ArrowStyleGlyph(style: style).frame(width: 20, height: 12)
        }
    }
}

private struct ArrowShapePicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: [false, true], selection: model.curvedArrows,
            title: { $0 ? "Curved, drag the middle handle to bend it" : "Straight" },
            select: model.setCurvedArrows
        ) { curved in
            ArrowShapeGlyph(curved: curved)
        }
    }
}

private struct DashPicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.LineDash.allCases, selection: model.dash,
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
            title: { $0 == 0 ? "Square corners" : "Rounded corners, \(Int(($0 * model.document.scale).rounded())) px" },
            select: { model.setCornerRadius($0) }
        ) { radius in
            CornerGlyph(radius: [0, 4, 7, 11][EditorModel.cornerRadii.firstIndex(of: radius) ?? 0])
        }
    }
}

private struct CropAspectPicker: View {
    let selection: CropAspect
    let select: (CropAspect) -> Void

    var body: some View {
        GlyphPicker(values: CropAspect.all, selection: selection, segmentWidth: nil, title: help, select: select) { aspect in
            Text(aspect.title)
                .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                .padding(.horizontal, Design.Space.sm)
        }
        .fixedSize()
    }

    private func help(_ aspect: CropAspect) -> String {
        switch aspect {
        case .free: "Any shape"
        case .original: "The image's own proportions"
        case .ratio(let ratio): "\(ratio.label), turned to match the box"
        }
    }
}

private struct TextStylePicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.TextStyle.allCases, selection: model.textStyle,
            title: \.title, select: model.setTextStyle
        ) { style in
            TextStyleGlyph(style: style)
        }
    }
}

/// Secure jitters and scrambles what's underneath so it can't be recovered; smooth is the plain filter.
private struct FilterModePicker: View {
    @Bindable var model: EditorModel
    let kind: AnnotationItem.Kind

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.FilterMode.allCases, selection: model.filterMode, segmentWidth: nil,
            title: help, select: model.setFilterMode
        ) { mode in
            Label(mode.title, systemImage: mode.symbol)
                .labelStyle(.titleAndIcon)
                .font(Design.Typography.label.font)
                .padding(.horizontal, Design.Space.sm)
        }
        .fixedSize()
    }

    private func help(_ mode: AnnotationItem.FilterMode) -> String {
        switch mode {
        case .secure: "Secure: covers the area with a pattern made from its average colour, so the exported image holds nothing of what was there. A Pellicle document keeps the original underneath so you can still edit it."
        case .smooth: kind == .blur ? "Smooth: a soft blur of what's underneath" : "Smooth: blocks averaged from what's underneath"
        }
    }
}

extension AnnotationItem.FilterMode {
    var title: String {
        switch self {
        case .secure: "Secure"
        case .smooth: "Smooth"
        }
    }

    var symbol: String {
        switch self {
        case .secure: "lock.fill"
        case .smooth: "drop"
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

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.TextAlignment.allCases, selection: model.textAlignment,
            title: \.title, select: model.setTextAlignment
        ) { alignment in
            Image(systemName: alignment.symbol).font(.system(size: 12, weight: .medium))
        }
    }
}

private struct CounterStylePicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.CounterStyle.allCases, selection: model.counterStyle,
            title: \.title, select: model.setCounterStyle
        ) { style in
            CounterStyleGlyph(style: style)
        }
    }
}

private struct CounterFormatPicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        GlyphPicker(
            values: AnnotationItem.CounterFormat.allCases, selection: model.counterFormat,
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

    var body: some View {
        HStack(spacing: Design.Space.xs) {
            Text("Start")
                .font(Design.Typography.label.font)
                .foregroundStyle(.secondary)
            Text(model.counterFormat.label(for: max(model.document.counterStart, 1)))
                .font(Design.Typography.emphasis.font.monospacedDigit())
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

/// A straight or a curved arrow rising to the right, its head following the line's end.
private struct ArrowShapeGlyph: View {
    let curved: Bool

    var body: some View {
        Canvas { context, size in
            let start = CGPoint(x: 1.5, y: size.height - 1.5)
            let tip = CGPoint(x: size.width - 1, y: curved ? 5 : 1.5)
            let control = CGPoint(x: 2.5, y: 1.5)
            let from = curved ? control : start
            let length = max(hypot(tip.x - from.x, tip.y - from.y), 1)
            let direction = CGPoint(x: (tip.x - from.x) / length, y: (tip.y - from.y) / length)
            let normal = CGPoint(x: -direction.y, y: direction.x)
            let base = CGPoint(x: tip.x - direction.x * 6.5, y: tip.y - direction.y * 6.5)
            var shaft = Path()
            shaft.move(to: start)
            if curved {
                shaft.addQuadCurve(to: base, control: control)
            } else {
                shaft.addLine(to: base)
            }
            context.stroke(shaft, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            var head = Path()
            head.addLines([
                tip,
                CGPoint(x: base.x + normal.x * 3.8, y: base.y + normal.y * 3.8),
                CGPoint(x: base.x - normal.x * 3.8, y: base.y - normal.y * 3.8),
            ])
            head.closeSubpath()
            context.fill(head, with: .foreground)
        }
        .frame(width: 18, height: 14)
    }
}

/// The top left corner of a box at a given radius, so the choices read as corners, not as shapes.
private struct CornerGlyph: View {
    let radius: CGFloat

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 1.5
            var path = Path()
            path.move(to: CGPoint(x: inset, y: size.height))
            path.addLine(to: CGPoint(x: inset, y: inset + radius))
            path.addQuadCurve(to: CGPoint(x: inset + radius, y: inset), control: CGPoint(x: inset, y: inset))
            path.addLine(to: CGPoint(x: size.width, y: inset))
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 14, height: 14)
    }
}

/// A square cut into cells, so a stronger pixelate reads as bigger blocks.
private struct PixelGlyph: View {
    let cells: Int

    var body: some View {
        Canvas { context, size in
            let cell = size.width / CGFloat(cells)
            var dark = Path()
            var light = Path()
            for row in 0..<cells {
                for column in 0..<cells {
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    if (row + column).isMultiple(of: 2) { dark.addRect(rect) } else { light.addRect(rect) }
                }
            }
            context.fill(dark, with: .foreground)
            context.opacity = 0.35
            context.fill(light, with: .foreground)
        }
        .frame(width: 14, height: 14)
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
            RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous)
                .frame(width: 20, height: 15)
                .overlay(LetterShape(size: 10).fill().blendMode(.destinationOut).frame(width: 12, height: 12))
                .compositingGroup()
        case .shadowed:
            ZStack {
                LetterShape().fill().opacity(0.35).offset(x: 1.5, y: 1.5)
                LetterShape().fill()
            }
            .frame(width: 14, height: 14)
        case .marker:
            ZStack {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(.foreground.opacity(0.38))
                    .frame(width: 20, height: 9)
                    .offset(y: 2)
                LetterShape(size: 12).fill()
            }
            .frame(width: 20, height: 15)
        case .boxed:
            RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous)
                .strokeBorder(lineWidth: 1.4)
                .frame(width: 20, height: 15)
                .overlay(LetterShape(size: 10).fill().frame(width: 12, height: 12))
        case .caption:
            RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous)
                .fill(.foreground.opacity(0.3))
                .frame(width: 20, height: 15)
                .overlay(LetterShape(size: 10).fill().frame(width: 12, height: 12))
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
        case .marker: "Marker"
        case .boxed: "Box"
        case .caption: "Caption"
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
        case .center: "Align center"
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
                .font(Design.Typography.labelEmphasis.font)
                .padding(.horizontal, Design.Space.sm)
                .frame(height: Design.ControlHeight.small)
                .foregroundStyle(Color(nsColor: .labelColor))
                .background(
                    RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous)
                        .fill(Color(nsColor: .labelColor).opacity(isOn ? (isHovering ? Design.IconButton.pressedAlpha : Design.IconButton.onAlpha) : (isHovering ? Design.IconButton.hoverAlpha : 0.05)))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: Motion.hover), value: isHovering)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Copy, then Save with its Save As choices behind the arrow, then Done: the same row in both editors.
struct ExportButtons<SaveMenu: View>: View {
    let copyHelp: String
    let saveHelp: String
    let doneHelp: String
    let copy: () -> Void
    let save: () -> Void
    let done: () -> Void
    @ViewBuilder let saveMenu: () -> SaveMenu

    var body: some View {
        HStack(spacing: Design.Space.md) {
            Button("Copy", action: copy)
                .help(copyHelp)
            Menu(content: saveMenu) {
                Text("Save")
            } primaryAction: {
                save()
            }
            .menuStyle(.button)
            .fixedSize()
            .help(saveHelp)
            Button("Done", action: done)
                .buttonStyle(.borderedProminent)
                .help(doneHelp)
        }
        .controlSize(.large)
    }
}

/// The strip under both editors' canvases: what the document is on the left, how it leaves on the right.
struct ExportBar<Leading: View, Trailing: View>: View {
    var leadingInset = Design.Space.sm
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    static var height: CGFloat { 56 }

    var body: some View {
        HStack(spacing: Design.Space.md) {
            leading()
            Spacer(minLength: Design.Space.md)
            trailing()
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, Design.Space.lg)
        .frame(height: Self.height)
        .background(.bar)
    }
}

// MARK: Bottom bar

private struct BottomBar: View {
    @Bindable var model: EditorModel
    let actions: EditorActions

    var body: some View {
        ExportBar {
            DocumentChip(model: model, fileForDragging: actions.fileForDragging)
            Divider().frame(height: Design.Bar.dividerHeight)
            ZoomMenu(model: model, zoom: actions.zoom)
        } trailing: {
            Button(action: actions.pin) {
                Label("Pin", systemImage: Design.Symbol.pin)
            }
            .controlSize(.large)
            .help("Pin to Screen (\u{2325}\u{2318}P). The pin follows your edits.")
            ExportButtons(
                copyHelp: "Copy the image (⇧⌘C)",
                saveHelp: model.documentURL == nil ? "Save to the capture folder (⌘S)" : "Save \u{201C}\(model.name)\u{201D} (⌘S)",
                doneHelp: "Copy the image and close (⌘↩)",
                copy: actions.copy, save: actions.save, done: actions.done
            ) {
                Button("Save Image As\u{2026}", action: actions.saveAs)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Save as Pellicle Document\u{2026}", action: actions.saveDocument)
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Divider()
                Button("Print\u{2026}", action: actions.print)
                    .keyboardShortcut("p", modifiers: .command)
            }
        }
    }
}

/// The image as a draggable document: thumbnail, name and pixel size.
private struct DocumentChip: View {
    @Bindable var model: EditorModel
    let fileForDragging: () -> URL?
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Design.Space.sm) {
            thumbnail
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name)
                    .font(Design.Typography.labelEmphasis.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(dimensions)
                    .font(Design.Typography.caption.font)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "arrow.up.forward.app")
                .font(Design.IconButton.Size.mini.symbolFont)
                .foregroundStyle(.secondary)
                .opacity(isHovering ? 1 : 0)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 40)
        .frame(maxWidth: 300, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(Color(nsColor: .labelColor).opacity(isHovering ? Design.IconButton.hoverAlpha : 0)))
        .overlay(DragSource(fileForDragging: fileForDragging, isHovering: $isHovering))
        .fixedSize()
        .animation(.easeOut(duration: Motion.hover), value: isHovering)
        .help("Drag into another app to share the image")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.name), \(dimensions). Drag to share the image")
    }

    private var dimensions: String {
        let size = model.pixelSize
        return Dimensions.pixels(Int(size.width), Int(size.height))
    }

    @ViewBuilder private var thumbnail: some View {
        let _ = model.document
        if let image = model.canvasImage() {
            let aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(aspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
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
                .font(Design.Typography.labelEmphasis.font.monospacedDigit())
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

struct SidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.sm) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SliderRow: View {
    static let valueWidth: CGFloat = 44

    let value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    /// Multiplies the value for its label, so a length in points reads in output pixels.
    var displayScale: Double = 1
    var unit = ""
    let set: (Double) -> Void
    let editingChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: Design.Space.md) {
            Slider(value: Binding(get: { value }, set: { set(($0 / step).rounded() * step) }), in: range, onEditingChanged: editingChanged)
                .controlSize(.small)
            Text("\(Int((value * displayScale).rounded()))\(unit)")
                .font(Design.Typography.caption.font)
                .foregroundStyle(.secondary)
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
    }
}

private struct InspectorPanel: View {
    @Bindable var model: EditorModel

    private var items: [AnnotationItem] { model.selectedItems }
    private var kind: AnnotationItem.Kind? { model.styleKind }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xl) {
                header
                if kind?.usesOpacity ?? items.contains(where: { $0.kind.usesOpacity }) {
                    SidebarSection(title: "Opacity") {
                        SliderRow(
                            value: model.color.alpha * 100, range: 10...100, unit: "%",
                            set: { model.setOpacity($0 / 100, live: true) },
                            editingChanged: { editing in
                                if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
                            }
                        )
                    }
                }
                if let item = model.selectedItem { PositionSection(model: model, item: item) }
                if !items.isEmpty { arrangeSection }
                if items.isEmpty { ShortcutList() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Design.Space.lg)
        }
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: Design.Space.md) {
            Image(systemName: headerSymbol)
                .font(Design.IconButton.Size.small.symbolFont)
                .foregroundStyle(Color.accentColor)
                .frame(width: Design.ControlHeight.small, height: Design.ControlHeight.small)
                .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(Color.accentColor.opacity(0.13)))
            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle).font(Design.Typography.emphasis.font)
                Text(headerSubtitle)
                    .font(items.isEmpty ? Design.Typography.label.font : Design.Typography.caption.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var headerSymbol: String {
        if items.count > 1 { return "square.on.square" }
        if let item = items.first { return item.kind.symbol }
        return model.tool.symbol
    }

    private var headerTitle: String {
        if items.count > 1 { return "\(items.count) items" }
        if let item = items.first { return item.kind.title }
        return model.tool.title
    }

    /// The selection's size in image pixels, or what the panel is for when nothing is selected.
    private var headerSubtitle: String {
        guard let first = items.first else {
            return model.tool.kind == nil ? "Select an item to edit it" : "Style for new items"
        }
        let bounds = items.dropFirst().reduce(AnnotationRenderer.bounds(of: first)) { $0.union(AnnotationRenderer.bounds(of: $1)) }
        let scale = model.document.scale
        return Dimensions.pixels(Int((bounds.width * scale).rounded()), Int((bounds.height * scale).rounded())) + " px"
    }

    private var arrangeSection: some View {
        SidebarSection(title: "Arrange") {
            HStack(spacing: 0) {
                arrangeButton(.back, "square.3.layers.3d.bottom.filled", "Send to Back (⇧⌘[)")
                arrangeButton(.backward, "square.2.layers.3d.bottom.filled", "Send Backward (⌘[)")
                arrangeButton(.forward, "square.2.layers.3d.top.filled", "Bring Forward (⌘])")
                arrangeButton(.front, "square.3.layers.3d.top.filled", "Bring to Front (⇧⌘])")
            }
            .segmentTrack()
            HStack(spacing: Design.Space.xs) {
                actionButton("Duplicate", "plus.square.on.square", help: "Duplicate (⌘D)") { model.duplicateSelection() }
                actionButton("Delete", "trash", role: .destructive, help: "Delete (⌫)") { model.deleteSelected() }
            }
        }
    }

    private func arrangeButton(_ arrangement: Arrangement, _ symbol: String, _ help: String) -> some View {
        Button { model.arrangeSelection(arrangement) } label: {
            Image(systemName: symbol)
                .font(Design.IconButton.Size.small.symbolFont)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(IconButtonStyle(size: .mini))
        .disabled(!model.canArrange(arrangement))
        .help(help)
        .accessibilityLabel(String(help.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces))
    }

    private func actionButton(_ title: String, _ symbol: String, role: ButtonRole? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol)
                .font(Design.Typography.labelEmphasis.font)
                .foregroundStyle(role == .destructive ? Color(nsColor: .systemRed) : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: Design.ControlHeight.small)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChipButtonStyle())
        .help(help)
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
            Grid(horizontalSpacing: Design.Space.md, verticalSpacing: Design.Space.sm) {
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
        HStack(spacing: Design.Space.xs) {
            Text(label)
                .font(Design.Typography.labelEmphasis.font)
                .foregroundStyle(.secondary)
                .frame(width: 12, alignment: .leading)
            TextField(label, value: Binding(get: { Int((value * scale).rounded()) }, set: { set(CGFloat($0) / scale) }), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(Design.Typography.caption.font)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                .accessibilityLabel(label == "W" ? "Width" : label == "H" ? "Height" : label)
            Text("px")
                .font(Design.Typography.caption.font)
                .foregroundStyle(.tertiary)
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
                        Text(label).font(Design.Typography.label.font)
                        Spacer(minLength: Design.Space.sm)
                        Text(keys)
                            .font(Design.Typography.caption.font.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Divider().padding(.vertical, 2)
                Text("Each tool has a letter, shown in its tooltip.")
                    .font(Design.Typography.label.font)
                    .foregroundStyle(.secondary)
            }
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
