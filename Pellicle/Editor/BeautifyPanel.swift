import Annotation
import AppKit
import SwiftUI

struct BeautifyPanel: View {
    @Bindable var model: EditorModel
    @State private var pictures = BeautifyImages.recent()
    /// What Auto Balance returns to when switched off.
    @State private var backgroundBeforeBalance: BeautifyStyle.Background?

    private var style: BeautifyStyle { model.document.style }
    private let colours: [BeautifyStyle.Background] = [.none] + BeautifyStyle.gradients + BeautifyStyle.solids

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xl) {
                Toggle(isOn: Binding(get: { style.enabled }, set: { model.setBeautifyEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Beautify").font(Design.Typography.emphasis.font)
                        Text("Frame the image for sharing").font(Design.Typography.label.font).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(EditorSwitchStyle())

                BeautifyPresetList(model: model)

                Group {
                    backgroundSection
                    frameSection
                    aspectSection
                    positionSection
                }
                .opacity(style.enabled ? 1 : 0.55)
            }
            .padding(Design.Space.lg)
        }
        .defaultScrollAnchor(scrollAnchor)
        .background(.background)
    }

    private var scrollAnchor: UnitPoint {
        #if DEBUG
        model.debugScrollsBeautifyToEnd ? .bottom : .top
        #else
        .top
        #endif
    }

    // MARK: Background

    private var backgroundSection: some View {
        SidebarSection(title: "Background") {
            Toggle(isOn: Binding(get: { style.background == .balanced }, set: setBalanced)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto Balance")
                    Text("Match the capture's edges").font(Design.Typography.label.font).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(EditorSwitchStyle())
            .padding(.bottom, 2)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(BeautifyWallpaper.all) { wallpaper in
                    BackdropTile(background: .wallpaper(wallpaper.id), title: wallpaper.name, isSelected: style.background == .wallpaper(wallpaper.id)) {
                        setBackground(.wallpaper(wallpaper.id))
                    }
                }
                ForEach(pictures, id: \.self) { url in
                    BackdropTile(background: .image(url), title: "Picture", isSelected: style.background == .image(url)) {
                        setBackground(.image(url))
                    }
                    .contextMenu {
                        Button("Remove Picture") { removePicture(url) }
                            .disabled(SettingsStore.shared.beautifyPresets.presets.contains { $0.style.background == .image(url) })
                    }
                }
                ChoosePictureTile(action: choosePicture)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), alignment: .leading, spacing: 4) {
                ForEach(Array(colours.enumerated()), id: \.offset) { _, background in
                    ColourSwatch(background: background, isSelected: style.background == background) { setBackground(background) }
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
                        .overlay(Circle().strokeBorder(isCustomColour ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Custom color")
                .accessibilityLabel("Custom color")
            }
        }
    }

    private var isCustomColour: Bool {
        if case .solid = style.background { return !colours.contains(style.background) }
        return false
    }

    private func setBackground(_ background: BeautifyStyle.Background) {
        model.updateStyle { $0.background = background }
    }

    private func setBalanced(_ on: Bool) {
        if on {
            if style.background != .balanced { backgroundBeforeBalance = style.background }
            setBackground(.balanced)
        } else {
            setBackground(backgroundBeforeBalance ?? BeautifyStyle.gradients[0])
        }
    }

    private func choosePicture() {
        guard let url = BeautifyImages.choose() else { return }
        pictures = BeautifyImages.recent()
        setBackground(.image(url))
    }

    private func removePicture(_ url: URL) {
        if style.background == .image(url) { setBackground(BeautifyStyle.gradients[0]) }
        if backgroundBeforeBalance == .image(url) { backgroundBeforeBalance = nil }
        BeautifyImages.remove(url)
        pictures = BeautifyImages.recent()
    }

    // MARK: Frame

    private var frameSection: some View {
        SidebarSection(title: "Frame") {
            VStack(alignment: .leading, spacing: 6) {
                sliderRow("Padding", \.padding, 0...160)
                sliderRow("Inset", \.inset, 0...48)
                sliderRow("Corners", \.cornerRadius, 0...40)
                sliderRow("Border", \.border, 0...16)
                if style.border > 0 {
                    Picker("Border color", selection: Binding(get: { style.borderTone }, set: { value in model.updateStyle { $0.borderTone = value } })) {
                        Text("Light").tag(BeautifyStyle.BorderTone.light)
                        Text("Dark").tag(BeautifyStyle.BorderTone.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .padding(.leading, Self.labelWidth + Design.Space.md)
                    .padding(.trailing, SliderRow.valueWidth + Design.Space.md)
                    .help("Border color")
                    .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.18), value: style.border > 0)
            Toggle("Drop shadow", isOn: Binding(get: { style.shadow }, set: { value in model.updateStyle { $0.shadow = value } }))
                .toggleStyle(EditorSwitchStyle())
                .padding(.top, 2)
        }
    }

    private static let labelWidth: CGFloat = 52

    private func sliderRow(_ title: String, _ keyPath: WritableKeyPath<BeautifyStyle, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: Design.Space.md) {
            Text(title)
                .font(Design.Typography.label.font)
                .frame(width: Self.labelWidth, alignment: .leading)
            SliderRow(
                value: style[keyPath: keyPath], range: Double(range.lowerBound)...Double(range.upperBound),
                displayScale: model.document.scale, unit: " px",
                set: { value in model.updateStyle(checkpointFirst: false) { $0[keyPath: keyPath] = value } },
                editingChanged: { editing in
                    if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
                }
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    // MARK: Aspect ratio

    private var aspectSection: some View {
        SidebarSection(title: "Aspect ratio") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                ForEach(BeautifyStyle.Aspect.allCases, id: \.self) { aspect in
                    AspectChip(aspect: aspect, customRatio: style.customRatio, isSelected: style.aspect == aspect) {
                        model.updateStyle { $0.aspect = aspect }
                    }
                }
            }
            .segmentTrack()
            .animation(.snappy(duration: 0.2), value: style.aspect)
            if style.aspect == .custom {
                HStack(spacing: 6) {
                    RatioField(value: style.customRatio.width, label: "Width") { value in model.updateStyle { $0.customRatio.width = value } }
                    Text(":").font(Design.Typography.labelEmphasis.font).foregroundStyle(.secondary)
                    RatioField(value: style.customRatio.height, label: "Height") { value in model.updateStyle { $0.customRatio.height = value } }
                    Spacer(minLength: 0)
                    Button {
                        model.updateStyle { $0.customRatio = CGSize(width: $0.customRatio.height, height: $0.customRatio.width) }
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(Design.IconButton.Size.mini.symbolFont)
                            .frame(width: Design.ControlHeight.small, height: Design.ControlHeight.mini)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ChipButtonStyle())
                    .help("Swap width and height")
                    .accessibilityLabel("Swap width and height")
                }
            }
        }
    }

    // MARK: Position

    private var positionSection: some View {
        SidebarSection(title: "Position") {
            HStack(spacing: 14) {
                AlignmentPad(selection: style.alignment) { value in model.updateStyle { $0.alignment = value } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.alignment.title)
                        .font(Design.Typography.labelEmphasis.font)
                    Text(style.alignment == .center ? "Even space all around" : "Flush against the edge")
                        .font(Design.Typography.label.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: Presets

private struct BeautifyPresetList: View {
    @Bindable var model: EditorModel
    @Bindable private var settings = SettingsStore.shared

    private var library: BeautifyPresetLibrary { settings.beautifyPresets }
    private var current: BeautifyPreset? { model.document.style.enabled ? library.preset(matching: model.document.style) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Presets")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: save) {
                    Image(systemName: "plus")
                }
                .buttonStyle(IconButtonStyle(size: .mini))
                .disabled(current != nil)
                .help(current == nil ? "Save this style as a preset" : "This style is saved as \u{201C}\(current?.name ?? "")\u{201D}")
                .accessibilityLabel("Save as preset")
            }
            if library.presets.isEmpty {
                Text("Save a style to use it on any capture, or to apply it automatically from Settings.")
                    .font(Design.Typography.label.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 1) {
                    ForEach(library.presets) { preset in
                        PresetRow(model: model, preset: preset, isCurrent: preset.id == current?.id, isDefault: preset.id == library.defaultID)
                    }
                }
            }
            if let undo = model.presetUndo, undo.after == library {
                HStack(spacing: 6) {
                    Text("Deleted “\(undo.name)”")
                        .font(Design.Typography.label.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button("Undo") {
                        settings.beautifyPresets = undo.before
                        model.presetUndo = nil
                    }
                    .buttonStyle(.link)
                    .font(Design.Typography.labelEmphasis.font)
                }
                .padding(.horizontal, 6)
                .transition(.opacity)
                .task(id: undo.id) {
                    try? await Task.sleep(for: .seconds(8))
                    if model.presetUndo?.id == undo.id { model.presetUndo = nil }
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.presetUndo?.id)
    }

    private func save() {
        let preset = settings.beautifyPresets.save(model.document.style)
        if !model.document.style.enabled { model.applyPreset(preset) }
        model.renamingPresetID = preset.id
    }
}

private struct PresetRow: View {
    @Bindable var model: EditorModel
    let preset: BeautifyPreset
    let isCurrent: Bool
    let isDefault: Bool

    @State private var isHovering = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    private var settings: SettingsStore { .shared }
    private var isRenaming: Bool { model.renamingPresetID == preset.id }

    var body: some View {
        HStack(spacing: 9) {
            PresetThumbnail(style: preset.style)
            if isRenaming {
                TextField("Preset name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(Design.Typography.label.font)
                    .padding(.horizontal, Design.Space.xs)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                    .focused($nameFocused)
                    .onSubmit(commitRename)
                    .onExitCommand { model.renamingPresetID = nil }
                    .onAppear {
                        draft = preset.name
                        nameFocused = true
                    }
                    .onChange(of: nameFocused) { _, focused in if !focused && isRenaming { commitRename() } }
            } else {
                Text(preset.name)
                    .font(isCurrent ? Design.Typography.labelEmphasis.font : Design.Typography.label.font)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                // The badge and the options button share the trailing slot, so the badge sits on the
                // row's edge and gives way to the button on hover.
                ZStack(alignment: .trailing) {
                    if isDefault {
                        Text("Default")
                            .font(Design.Typography.caption.font)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Design.Space.xs)
                            .frame(height: Design.ControlHeight.mini - Design.Space.xs)
                            .background(Capsule().fill(Color.primary.opacity(Design.Segment.trackAlpha)))
                            .padding(.trailing, Design.Space.xxs)
                            .opacity(isHovering ? 0 : 1)
                    }
                    Menu {
                        menuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(Design.IconButton.Size.mini.symbolFont)
                            .frame(width: Design.ControlHeight.mini, height: Design.ControlHeight.mini)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .opacity(isHovering ? 1 : 0)
                    .help("Preset options")
                    .accessibilityLabel("Options for \(preset.name)")
                }
            }
        }
        .padding(.leading, Design.Space.xxs)
        .padding(.trailing, Design.Space.xxs)
        .frame(height: Design.ControlHeight.regular)
        .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(rowFill))
        .contentShape(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
        .onTapGesture { if !isRenaming { model.applyPreset(preset) } }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .contextMenu { menuItems }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.applyPreset(preset) }
    }

    private var rowFill: Color {
        if isCurrent { return Color.accentColor.opacity(0.14) }
        return Color.primary.opacity(isHovering ? 0.06 : 0)
    }

    @ViewBuilder private var menuItems: some View {
        Button("Apply") { model.applyPreset(preset) }
        Button("Rename\u{2026}") { model.renamingPresetID = preset.id }
        if isDefault {
            Button("Stop Using as Default") { settings.beautifyPresets.setDefault(nil) }
        } else {
            Button("Use as Default") { settings.beautifyPresets.setDefault(preset.id) }
        }
        Button("Update to Current Style") { settings.beautifyPresets.update(preset.id, to: model.document.style) }
            .disabled(isCurrent || !model.document.style.enabled)
        Divider()
        Button("Delete", role: .destructive) {
            if model.renamingPresetID == preset.id { model.renamingPresetID = nil }
            let before = settings.beautifyPresets
            settings.beautifyPresets.delete(preset.id)
            model.presetUndo = EditorModel.PresetUndo(name: preset.name, before: before, after: settings.beautifyPresets)
        }
    }

    private func commitRename() {
        settings.beautifyPresets.rename(preset.id, to: draft)
        model.renamingPresetID = nil
    }
}

/// A miniature of the framed result: background, padding, corners and shadow.
private struct PresetThumbnail: View {
    let style: BeautifyStyle

    var body: some View {
        let inset = min(7, 3 + style.padding / 24)
        BeautifyBackgroundFill(background: style.background, showsSymbol: false)
            .overlay {
                RoundedRectangle(cornerRadius: min(3.5, style.cornerRadius / 4 + 1), style: .continuous)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: min(3.5, style.cornerRadius / 4 + 1), style: .continuous).strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(style.shadow ? 0.25 : 0), radius: 1.5, y: 0.8)
                    .padding(inset)
            }
            .frame(width: 32, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
    }
}

// MARK: Swatches

struct BeautifyBackgroundFill: View {
    let background: BeautifyStyle.Background
    var showsSymbol = true

    var body: some View {
        switch background {
        case .none:
            ZStack {
                Color.primary.opacity(0.05)
                if showsSymbol {
                    Image(systemName: "circle.slash").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        case .solid(let color):
            color.swiftUIColor
        case .gradient(let from, let to):
            LinearGradient(colors: [from.swiftUIColor, to.swiftUIColor], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .balanced:
            LinearGradient(colors: [Color(white: 0.9), Color(white: 0.66)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .wallpaper(let id):
            if let image = BeautifyThumbnails.wallpaper(id) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.primary.opacity(0.08)
            }
        case .image(let url):
            if let image = BeautifyThumbnails.picture(url) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.primary.opacity(0.06)
                    if showsSymbol {
                        Image(systemName: "photo").font(.system(size: 12)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}

struct BackdropTile: View {
    let background: BeautifyStyle.Background
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            BeautifyBackgroundFill(background: background)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5))
                .padding(2)
                .overlay(
                    RoundedRectangle(cornerRadius: Design.Radius.sm + 2, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(isHovering ? 0.2 : 0), lineWidth: 2)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ChoosePictureTile: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.09 : 0.05))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .overlay(Image(systemName: "photo.badge.plus").font(.system(size: 14)).foregroundStyle(.secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help("Choose a picture\u{2026}")
        .accessibilityLabel("Choose a picture")
    }
}

struct ColourSwatch: View {
    let background: BeautifyStyle.Background
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BeautifyBackgroundFill(background: background)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm + 2, style: .continuous).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var helpText: String {
        switch background {
        case .none: "No background"
        case .gradient: "Gradient"
        default: "Solid color"
        }
    }
}

// MARK: Aspect and position controls

struct AspectChip: View {
    let aspect: BeautifyStyle.Aspect
    let customRatio: CGSize
    let isSelected: Bool
    /// Glyph over title, for a single row of narrow chips.
    var stacked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if stacked {
                    VStack(spacing: 3) {
                        glyph.frame(width: 14, height: 14)
                        title
                    }
                    .frame(height: Design.ControlHeight.small + 16)
                } else {
                    HStack(spacing: 6) {
                        glyph.frame(width: 14, height: 14)
                        title
                    }
                    .frame(height: Design.ControlHeight.small)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SegmentButtonStyle(isSelected: isSelected))
        .help(aspect == .auto ? "Fit the image" : aspect == .custom ? "Your own ratio" : "\(aspect.title) canvas")
        .accessibilityLabel(aspect == .auto ? "Automatic aspect ratio" : aspect.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var title: some View {
        Text(aspect.title)
            .font(Design.Typography.caption.font)
            .lineLimit(1)
    }

    @ViewBuilder private var glyph: some View {
        switch aspect {
        case .auto:
            Image(systemName: "aspectratio").font(.system(size: 11))
        case .custom:
            Image(systemName: "slider.horizontal.3").font(.system(size: 11))
        default:
            let ratio = aspect.ratio ?? 1
            RoundedRectangle(cornerRadius: Design.Radius.xs / 2, style: .continuous)
                .strokeBorder(lineWidth: 1.3)
                .frame(width: ratio >= 1 ? 14 : 14 * ratio, height: ratio >= 1 ? 14 / ratio : 14)
        }
    }
}

struct ChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipButtonBody(configuration: configuration)
    }
}

private struct ChipButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(isEnabled ? 1 : 0.35)
            .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(fill))
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: Motion.hover), value: isHovering)
    }

    private var fill: Color {
        guard isEnabled else { return Color.primary.opacity(0.04) }
        if configuration.isPressed { return Color.primary.opacity(Design.IconButton.pressedAlpha) }
        return Color.primary.opacity(isHovering ? 0.09 : 0.05)
    }
}

/// One option in a group on a segment track: the chosen one is raised, the rest show a hover fill.
private struct SegmentButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SegmentButtonBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct SegmentButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Design.Segment.knobRadius, style: .continuous)
        configuration.label
            .foregroundStyle(Color.primary.opacity(isSelected ? 1 : Design.Segment.idleAlpha))
            .background {
                if isSelected {
                    SegmentKnob()
                } else {
                    shape.fill(Color.primary.opacity(configuration.isPressed ? Design.IconButton.onAlpha : isHovering ? Design.IconButton.hoverAlpha : 0))
                }
            }
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: Motion.hover), value: isHovering)
    }
}

private struct RatioField: View {
    let value: CGFloat
    let label: String
    let set: (CGFloat) -> Void

    var body: some View {
        TextField(label, value: Binding(get: { Double(value) }, set: { set(CGFloat(min(max($0, 0.1), 100))) }), format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .multilineTextAlignment(.center)
            .frame(width: 52)
            .accessibilityLabel("Custom ratio \(label.lowercased())")
    }
}

/// Nine positions for the image on the canvas.
private struct AlignmentPad: View {
    let selection: BeautifyStyle.Alignment
    let set: (BeautifyStyle.Alignment) -> Void

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(0..<3) { column in
                        let alignment = BeautifyStyle.Alignment.allCases[row * 3 + column]
                        AlignmentCell(alignment: alignment, isSelected: alignment == selection) { set(alignment) }
                    }
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

private struct AlignmentCell: View {
    let alignment: BeautifyStyle.Alignment
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.accentColor)
                        .frame(width: 16, height: 11)
                } else {
                    Circle()
                        .fill(Color.primary.opacity(isHovering ? 0.55 : 0.28))
                        .frame(width: isHovering ? 6 : 5, height: isHovering ? 6 : 5)
                }
            }
            .frame(width: 24, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.snappy(duration: 0.16), value: isHovering)
        .animation(.snappy(duration: 0.2), value: isSelected)
        .help(alignment.title)
        .accessibilityLabel(alignment.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
