import Annotation
import SwiftUI

/// Background, padding, corners, shadow and canvas shape for a recording, with the same backgrounds Beautify offers.
struct VideoBackdropPanel: View {
    @Bindable var model: VideoEditorModel
    @State private var pictures = BeautifyImages.recent()
    /// What Auto Balance returns to when switched off.
    @State private var backgroundBeforeBalance: BeautifyStyle.Background?

    static let aspects: [BeautifyStyle.Aspect] = [.auto, .wide, .standard, .square, .story]
    private static let labelWidth: CGFloat = 52

    private var style: BeautifyStyle { model.backdrop }
    private let colours = BeautifyStyle.gradients + BeautifyStyle.solids

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xl) {
                Toggle(isOn: $model.backdrop.enabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Beautify").font(Design.Typography.emphasis.font)
                        Text("Frame the video for sharing").font(Design.Typography.label.font).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(EditorSwitchStyle())

                Group {
                    backgroundSection
                    frameSection
                    aspectSection
                }
                .opacity(style.enabled ? 1 : 0.55)
            }
            .padding(Design.Space.lg)
        }
        .background(.background)
        .disabled(model.isExporting)
    }

    /// Any change turns the backdrop on, so picking a look shows it.
    private func update(_ change: (inout BeautifyStyle) -> Void) {
        var next = model.backdrop
        change(&next)
        next.enabled = true
        model.backdrop = next
    }

    // MARK: Background

    private var backgroundSection: some View {
        SidebarSection(title: "Background") {
            Toggle(isOn: Binding(get: { style.background == .balanced }, set: setBalanced)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto Balance")
                    Text("Match the recording's edges").font(Design.Typography.label.font).foregroundStyle(.secondary)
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
                }
                ChoosePictureTile(action: choosePicture)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), alignment: .leading, spacing: 4) {
                ForEach(Array(colours.enumerated()), id: \.offset) { _, background in
                    ColourSwatch(background: background, isSelected: style.background == background) { setBackground(background) }
                }
            }
        }
    }

    private func setBackground(_ background: BeautifyStyle.Background) {
        update { $0.background = background }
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

    // MARK: Frame

    private var frameSection: some View {
        SidebarSection(title: "Frame") {
            VStack(alignment: .leading, spacing: 6) {
                sliderRow("Padding", \.padding, 0...240)
                sliderRow("Corners", \.cornerRadius, 0...60)
            }
            Toggle("Drop shadow", isOn: Binding(get: { style.shadow }, set: { value in update { $0.shadow = value } }))
                .toggleStyle(EditorSwitchStyle())
                .padding(.top, 2)
        }
    }

    private func sliderRow(_ title: String, _ keyPath: WritableKeyPath<BeautifyStyle, CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: Design.Space.md) {
            Text(title)
                .font(Design.Typography.label.font)
                .frame(width: Self.labelWidth, alignment: .leading)
            SliderRow(
                value: style[keyPath: keyPath], range: Double(range.lowerBound)...Double(range.upperBound), unit: " px",
                set: { value in update { $0[keyPath: keyPath] = value } },
                editingChanged: { _ in }
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    // MARK: Aspect ratio

    private var aspectSection: some View {
        SidebarSection(title: "Aspect ratio") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: Self.aspects.count), spacing: 0) {
                ForEach(Self.aspects, id: \.self) { aspect in
                    AspectChip(aspect: aspect, customRatio: style.customRatio, isSelected: style.aspect == aspect, stacked: true) {
                        update { $0.aspect = aspect }
                    }
                }
            }
            .segmentTrack()
            .animation(.snappy(duration: 0.2), value: style.aspect)
        }
    }
}
