import AppKit
import AVFoundation
import MotionTrack
import Recording
import SwiftUI
import Trimming
import Utilities

struct VideoEditorActions {
    var copy: () -> Void
    var save: () -> Void
    var saveAs: () -> Void
    var done: () -> Void
}

struct VideoEditorView: View {
    /// Height the zoom lane adds under the filmstrip, with its gap.
    static let zoomLaneSpace = ZoomLaneView.height + Design.Space.xs

    @Bindable var model: VideoEditorModel
    let timeline: VideoTimelineView
    let zoomLane: ZoomLaneView
    let actions: VideoEditorActions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Stage(model: model)
                if model.showsBackdropPanel {
                    Divider()
                    VideoBackdropPanel(model: model)
                        .frame(width: 264)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            Divider()
            TimelineRow(model: model, timeline: timeline, zoomLane: zoomLane)
                .padding(.horizontal, Design.Space.lg)
                .padding(.top, Design.Space.md)
                .background(.bar)
            ControlsRow(model: model, actions: actions)
        }
    }
}

// MARK: Stage

private struct Stage: View {
    let model: VideoEditorModel

    var body: some View {
        ZStack {
            Color(nsColor: .editorCanvasBackground)
            PlayerRepresentable(player: model.player)
                .aspectRatio(model.canvasSize.width / max(model.canvasSize.height, 1), contentMode: .fit)
                .contentShape(Rectangle())
                .onTapGesture { if !model.isExporting { model.togglePlayback() } }
                .accessibilityLabel("Video preview")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.togglePlayback() }
                .overlay { StageHandles(model: model) }
                .padding(24)
        }
        .overlay(alignment: .bottom) {
            if model.fillsLayout && !model.isPlaying && !model.isExporting {
                Label("Drag the picture to reframe it", systemImage: "hand.draw")
                    .font(Design.Typography.caption.font)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Design.Space.sm)
                    .frame(height: Design.ControlHeight.mini)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.bottom, 6)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.fillsLayout && !model.isPlaying)
        .overlay(alignment: .topTrailing) {
            if model.rate != 0 && model.rate != 1 {
                Text(speedLabel)
                    .font(Design.Typography.caption.font)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Design.Space.sm)
                    .frame(height: Design.ControlHeight.mini)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(34)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.rate)
    }

    private var speedLabel: String {
        let value = abs(model.rate)
        let text = value == value.rounded() ? "\(Int(value))×" : String(format: "%.1f×", value)
        return model.rate < 0 ? "◀︎ " + text : text + " ▶︎"
    }
}

private struct PlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerView { PlayerView(player: player) }
    func updateNSView(_ nsView: PlayerView, context: Context) {}
}

/// The video with a shadow and square corners, like the image editor's canvas: what shows is what exports.
final class PlayerView: NSView {
    private let playerLayer: AVPlayerLayer

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.28
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        layer?.shadowPath = CGPath(rect: bounds, transform: nil)
        CATransaction.commit()
    }
}

// MARK: Timeline

private struct TimelineRow: View {
    @Bindable var model: VideoEditorModel
    let timeline: VideoTimelineView
    let zoomLane: ZoomLaneView

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.md) {
            PlayButton(isPlaying: model.isPlaying) { model.togglePlayback() }
                .disabled(model.isExporting)
                .frame(height: VideoTimelineView.stripLane)
            Text(model.isScrubbing ? Timecode.string(model.currentTime) : Timecode.string(model.currentTime, fractionDigits: 0))
                .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                .frame(minWidth: 48, alignment: .trailing)
                .frame(height: VideoTimelineView.stripLane)
                .help("Playhead")
            VStack(spacing: Design.Space.xs) {
                TimelineRepresentable(view: timeline)
                    .frame(height: VideoTimelineView.stripLane)
                ZoomLaneRepresentable(view: zoomLane)
                    .frame(height: ZoomLaneView.height)
            }
            Text(model.isScrubbing ? Timecode.string(model.trim.length) : Timecode.duration(model.trim.length))
                .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 48, alignment: .leading)
                .frame(height: VideoTimelineView.stripLane)
                .help(model.trim.isFullLength() ? "Length" : "Length after trimming, from \(Timecode.duration(model.duration))")
        }
    }
}

private struct ZoomLaneRepresentable: NSViewRepresentable {
    let view: ZoomLaneView
    func makeNSView(context: Context) -> ZoomLaneView { view }
    func updateNSView(_ nsView: ZoomLaneView, context: Context) {}
}

/// Sits in the export row once something is trimmed.
private struct ResetTrimButton: View {
    let model: VideoEditorModel

    var body: some View {
        Button {
            withAnimation(.snappy(duration: Motion.layout)) { model.resetTrim() }
        } label: {
            Label("Reset Trim", systemImage: "arrow.uturn.backward")
                .font(Design.Typography.labelEmphasis.font)
                .padding(.horizontal, Design.Space.sm)
        }
        .buttonStyle(IconButtonStyle(size: .small))
        .help("Keep the whole recording. ⌘Z undoes a trim.")
        .fixedSize()
    }
}

private struct TimelineRepresentable: NSViewRepresentable {
    let view: VideoTimelineView
    func makeNSView(context: Context) -> VideoTimelineView { view }
    func updateNSView(_ nsView: VideoTimelineView, context: Context) {}
}

private struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                // The triangle's visual centre sits left of its box.
                .offset(x: isPlaying ? 0 : 1.5)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.primary.opacity(isHovering && isEnabled ? 0.14 : 0.08)))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isPlaying ? "Pause (Space)" : "Play (Space)")
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

// MARK: Controls

private struct ControlsRow: View {
    @Bindable var model: VideoEditorModel
    let actions: VideoEditorActions

    private var noun: String { model.format == .gif ? "GIF" : "video" }

    var body: some View {
        ExportBar(leadingInset: Design.Space.lg) {
            HStack(spacing: Design.Space.md) {
                AudioControl(model: model)
                Divider().frame(height: Design.Bar.dividerHeight)
                BackdropButton(model: model)
                MotionButton(model: model)
                if model.hasOverlays { OverlaysButton(model: model) }
            }
            .disabled(model.isExporting)
        } trailing: {
            if let progress = model.exportProgress {
                ExportProgress(progress: progress, format: model.format) { model.cancelExport() }
                    .transition(.opacity)
            } else {
                HStack(spacing: Design.Space.md) {
                    if !model.trim.isFullLength() {
                        ResetTrimButton(model: model)
                            .transition(.opacity)
                    }
                    Picker("Format", selection: $model.format) {
                        ForEach(VideoExportFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Export as MP4 or GIF")
                    Button {
                        model.showsExportOptions.toggle()
                    } label: {
                        HStack(spacing: Design.Space.xs) {
                            Text(model.exportSummary).monospacedDigit()
                            Image(systemName: "chevron.down")
                                .font(Design.IconButton.Size.mini.symbolFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Export options")
                    .popover(isPresented: $model.showsExportOptions, arrowEdge: .top) {
                        ExportOptions(model: model)
                            .presentationBackground(Color(nsColor: .windowBackgroundColor))
                    }
                    Divider().frame(height: Design.Bar.dividerHeight)
                    ExportButtons(
                        copyHelp: "Copy the \(noun) (⌘C)",
                        saveHelp: "Save to the capture folder (⌘S)",
                        doneHelp: "Copy the \(noun) and close (⌘↩)",
                        copy: actions.copy, save: actions.save, done: actions.done
                    ) {
                        Button(model.format == .gif ? "Save GIF As\u{2026}" : "Save Video As\u{2026}", action: actions.saveAs)
                            .keyboardShortcut("s", modifiers: [.command, .shift])
                    }
                }
                .controlSize(.large)
            }
        }
        .animation(.easeOut(duration: Motion.layout), value: model.isExporting)
        .animation(.easeOut(duration: Motion.hover), value: model.trim.isFullLength())
    }
}

/// Drag targets over the preview: the camera bubble, which moves where it's dropped, and, while an export is cropped
/// to fill a layout, the picture itself, which slides to choose what stays in frame.
private struct StageHandles: View {
    @Bindable var model: VideoEditorModel
    @State private var draggingCamera = false
    @State private var draggingFill = false
    @State private var hoveringCamera = false

    var body: some View {
        GeometryReader { geometry in
            let content = model.contentRectInCanvas
            let picture = CGRect(
                x: content.minX * geometry.size.width, y: content.minY * geometry.size.height,
                width: content.width * geometry.size.width, height: content.height * geometry.size.height
            )
            ZStack(alignment: .topLeading) {
                if model.fillsLayout {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: picture.width, height: picture.height)
                        .offset(x: picture.minX, y: picture.minY)
                        .pointerStyle(draggingFill ? .grabActive : .grabIdle)
                        .onTapGesture { if !model.isExporting { model.togglePlayback() } }
                        .gesture(fillDrag(preview: picture.size))
                        .accessibilityLabel("Reframe")
                        .accessibilityHint("Drag to choose what stays in the frame")
                }
                if let bubble = model.cameraFrameAtPlayhead, !model.isExporting {
                    let frame = CGRect(
                        x: picture.minX + bubble.minX * picture.width, y: picture.minY + bubble.minY * picture.height,
                        width: bubble.width * picture.width, height: bubble.height * picture.height
                    )
                    RoundedRectangle(cornerRadius: model.cameraLayout.cornerRadius(height: frame.height), style: .continuous)
                        .strokeBorder(Color.white.opacity(hoveringCamera || draggingCamera ? 0.9 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .contentShape(Rectangle())
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .onHover { hoveringCamera = $0 }
                        .pointerStyle(draggingCamera ? .grabActive : .grabIdle)
                        .gesture(cameraDrag(preview: picture.size))
                        .help("Drag to move the camera")
                        .accessibilityLabel("Camera")
                        .accessibilityHint("Drag to move it")
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }

    private func cameraDrag(preview: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if !draggingCamera {
                    draggingCamera = true
                    model.beginCameraDrag()
                }
                model.dragCamera(by: value.translation, preview: preview)
            }
            .onEnded { _ in
                draggingCamera = false
                model.endCameraDrag()
            }
    }

    private func fillDrag(preview: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if !draggingFill {
                    draggingFill = true
                    model.beginFillDrag()
                }
                model.dragFill(by: value.translation, preview: preview)
            }
            .onEnded { _ in
                draggingFill = false
                model.endFillDrag()
            }
    }
}

/// Opens the background panel; lit while a backdrop is on, so a framed export never comes as a surprise.
private struct BackdropButton: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) { model.showsBackdropPanel.toggle() }
        } label: {
            Image(systemName: "photo.artframe")
                .foregroundStyle(model.backdrop.enabled ? Color.accentColor : Color.primary)
        }
        .buttonStyle(IconButtonStyle(size: .small, isOn: model.showsBackdropPanel))
        .help("Background, padding and shadow")
        .accessibilityLabel("Beautify")
        .accessibilityAddTraits(model.showsBackdropPanel ? .isSelected : [])
    }
}

private struct AudioControl: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        if model.hasAudio {
            HStack(spacing: 4) {
                Button {
                    model.isMuted.toggle()
                } label: {
                    Image(systemName: symbol)
                        .font(Design.IconButton.Size.small.symbolFont)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(model.isMuted ? Color.secondary : Color.primary)
                        // As wide as the play button above, so the two icons share a centre line.
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.isMuted ? "Unmute, keep the audio (M)" : "Mute, export without audio (M)")
                .accessibilityLabel(model.isMuted ? "Unmute" : "Mute")
                Slider(value: Binding(
                    get: { Double(model.isMuted ? 0 : model.volume) },
                    set: { value in
                        model.volume = Float(value)
                        if model.isMuted && value > 0 { model.isMuted = false }
                    }
                ), in: 0...1)
                .controlSize(.small)
                .frame(width: 92)
                .help("Volume, used for playback and export")
                .accessibilityLabel("Volume")
            }
        } else {
            HStack(spacing: 4) {
                Image(systemName: "speaker.slash")
                    .font(Design.IconButton.Size.small.symbolFont)
                    .frame(width: 36, height: 28)
                Text("No audio")
                    .font(Design.Typography.label.font)
            }
            .foregroundStyle(.tertiary)
            .help("This recording has no sound")
        }
    }

    private var symbol: String {
        if model.isMuted || model.volume == 0 { return "speaker.slash.fill" }
        if model.volume < 0.34 { return "speaker.wave.1.fill" }
        if model.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

/// Opens the cursor and zoom options, and says in a few words what's on.
private struct MotionButton: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Button {
            model.showsMotionOptions.toggle()
        } label: {
            Image(systemName: model.hasTrack ? "cursorarrow.motionlines" : "plus.magnifyingglass")
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        }
        .buttonStyle(IconButtonStyle(size: .small, isOn: model.showsMotionOptions))
        .help(model.hasTrack ? "Cursor and zoom" : "Zoom")
        .accessibilityLabel(model.hasTrack ? "Cursor and zoom" : "Zoom")
        .accessibilityAddTraits(model.showsMotionOptions ? .isSelected : [])
        .popover(isPresented: $model.showsMotionOptions, arrowEdge: .top) {
            MotionOptions(model: model)
                .presentationBackground(Color(nsColor: .windowBackgroundColor))
        }
    }

    /// Lit while the export will change the picture: a zoom, or a cursor drawn differently from the recording's own.
    private var isActive: Bool {
        !model.zooms.isEmpty || (model.hasTrack && model.cursorStyle.isVisible)
    }
}

private struct MotionOptions: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Form {
            if model.hasTrack {
                Section("Cursor") {
                    Toggle("Show cursor", isOn: style(\.isVisible))
                    Group {
                        Picker("Style", selection: style(\.shape)) {
                            ForEach(CursorStyle.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Size") {
                            HStack(spacing: Design.Space.sm) {
                                Slider(value: Binding(get: { model.cursorStyle.size }, set: { value in
                                    var next = model.cursorStyle
                                    next.size = (value * 4).rounded() / 4
                                    model.setCursorStyle(next)
                                }), in: CursorStyle.sizeRange)
                                .controlSize(.small)
                                .accessibilityLabel("Cursor size")
                                Text(ZoomLaneView.depthLabel(model.cursorStyle.size))
                                    .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                        Toggle("Smooth movement", isOn: style(\.smoothing))
                        Toggle("Hide when idle", isOn: style(\.hidesWhenIdle))
                            .help("Fade the cursor out while it rests, and back in when it moves")
                    }
                    .disabled(!model.cursorStyle.isVisible)
                    Toggle("Ripple on clicks", isOn: style(\.clickRipple))
                    LabeledContent("Colour") {
                        CursorColorRow(selection: style(\.color))
                    }
                    .disabled(!model.cursorStyle.clickRipple && !(model.cursorStyle.isVisible && model.cursorStyle.shape == .highlight))
                    .help("The ripple and highlight colour")
                }
            }
            Section("Motion blur") {
                Toggle("Blur fast movement", isOn: blur(\.isOn))
                    .help("Blur zooms, pans and quick cursor moves, as a camera would")
                LabeledContent("Strength") {
                    HStack(spacing: Design.Space.sm) {
                        Slider(value: blur(\.strength), in: 0.1...1)
                            .controlSize(.small)
                            .accessibilityLabel("Blur strength")
                        Text("\(Int((model.motionBlur.strength * 100).rounded()))%")
                            .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .disabled(!model.motionBlur.isOn)
            }
            Section {
                if model.hasTrack {
                    Toggle("Zoom in on clicks", isOn: Binding(get: { model.autoZoom }, set: { model.setAutoZoom($0) }))
                }
                LabeledContent("Depth") {
                    HStack(spacing: Design.Space.sm) {
                        Slider(value: Binding(get: { model.autoZoomDepth }, set: { model.setAutoZoomDepth(($0 * 4).rounded() / 4) }), in: 1.25...3)
                            .controlSize(.small)
                        Text(ZoomLaneView.depthLabel(model.autoZoomDepth))
                            .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Button("Add Zoom at Playhead") { model.addZoom(at: model.currentTime) }
            } header: {
                Text("Zoom")
            } footer: {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func style<Value>(_ keyPath: WritableKeyPath<CursorStyle, Value>) -> Binding<Value> {
        Binding(get: { model.cursorStyle[keyPath: keyPath] }, set: { value in
            var style = model.cursorStyle
            style[keyPath: keyPath] = value
            model.setCursorStyle(style)
        })
    }

    private func blur<Value>(_ keyPath: WritableKeyPath<MotionBlur, Value>) -> Binding<Value> {
        Binding(get: { model.motionBlur[keyPath: keyPath] }, set: { value in
            var blur = model.motionBlur
            blur[keyPath: keyPath] = value
            model.setMotionBlur(blur)
        })
    }

    private var footnote: String {
        let lane = "Click the lane under the filmstrip to add a zoom, drag it to move or resize it, right-click it to change its depth. Z adds one at the playhead."
        guard model.hasTrack else { return "Zooms centre on the picture. " + lane }
        return "Zooms on clicks centre on where you clicked; ones you add follow the cursor. " + lane
    }
}

/// The ripple and highlight colour: the Mac's accent colour, or one of a few that read over any screen.
private struct CursorColorRow: View {
    @Binding var selection: CursorColor?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 6) {
            swatch(nil, fill: Color.accentColor, label: "Accent colour")
            ForEach(CursorColor.swatches, id: \.self) { color in
                swatch(color, fill: Color(.sRGB, red: color.red, green: color.green, blue: color.blue), label: Self.name(of: color))
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    private func swatch(_ color: CursorColor?, fill: Color, label: String) -> some View {
        let selected = selection == color
        return Button {
            selection = color
        } label: {
            Circle()
                .fill(fill)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                .frame(width: 16, height: 16)
                .padding(2)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func name(of color: CursorColor) -> String {
        switch CursorColor.swatches.firstIndex(of: color) {
        case 0: "Yellow"
        case 1: "Red"
        case 2: "Green"
        case 3: "Purple"
        default: "White"
        }
    }
}

/// Opens the keystroke and camera options for a recording that kept them apart from its picture.
private struct OverlaysButton: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Button {
            model.showsOverlayOptions.toggle()
        } label: {
            Image(systemName: model.hasCamera ? "person.crop.square" : "keyboard")
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        }
        .buttonStyle(IconButtonStyle(size: .small, isOn: model.showsOverlayOptions))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(model.showsOverlayOptions ? .isSelected : [])
        .popover(isPresented: $model.showsOverlayOptions, arrowEdge: .top) {
            OverlayOptions(model: model)
                .presentationBackground(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var title: String {
        switch (model.hasKeystrokes, model.hasCamera) {
        case (true, true): "Keystrokes and camera"
        case (false, true): "Camera"
        default: "Keystrokes"
        }
    }

    private var isActive: Bool {
        (model.hasKeystrokes && model.keystrokeLook.isVisible) || (model.hasCamera && model.cameraLayout.isVisible)
    }
}

private struct OverlayOptions: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Form {
            if model.hasKeystrokes {
                Section("Keystrokes") {
                    Toggle("Show keystrokes", isOn: keys(\.isVisible))
                    Group {
                        Picker("Position", selection: keys(\.position)) {
                            ForEach(KeystrokePosition.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Size", selection: keys(\.size)) {
                            ForEach(KeystrokeSize.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Picker("Style", selection: keys(\.style)) {
                            ForEach(KeystrokeStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .disabled(!model.keystrokeLook.isVisible)
                }
            }
            if model.hasCamera {
                Section {
                    Toggle("Show camera", isOn: camera(\.isVisible))
                    Group {
                        Picker("Shape", selection: camera(\.shape)) {
                            ForEach(CameraLayout.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Size") {
                            HStack(spacing: Design.Space.sm) {
                                Slider(value: camera(\.size), in: CameraLayout.sizeRange)
                                    .controlSize(.small)
                                    .accessibilityLabel("Camera size")
                                Text("\(Int((model.cameraLayout.size * 100).rounded()))%")
                                    .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                        Toggle("Mirror", isOn: camera(\.mirrored))
                    }
                    .disabled(!model.cameraLayout.isVisible)
                } header: {
                    Text("Camera")
                } footer: {
                    Text("Drag the camera in the preview to move it. Where it filled the recording, it still does.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func keys<Value>(_ keyPath: WritableKeyPath<KeystrokeLook, Value>) -> Binding<Value> {
        Binding(get: { model.keystrokeLook[keyPath: keyPath] }, set: { value in
            var look = model.keystrokeLook
            look[keyPath: keyPath] = value
            model.setKeystrokeLook(look)
        })
    }

    private func camera<Value>(_ keyPath: WritableKeyPath<CameraLayout, Value>) -> Binding<Value> {
        Binding(get: { model.cameraLayout[keyPath: keyPath] }, set: { value in
            var layout = model.cameraLayout
            layout[keyPath: keyPath] = value
            model.setCameraLayout(layout)
        })
    }
}

private struct ExportProgress: View {
    let progress: Double
    let format: VideoExportFormat
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: Design.Space.md) {
            Text("Exporting \(format.title)")
                .font(Design.Typography.labelEmphasis.font)
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .controlSize(.small)
                .frame(width: 180)
            Text("\(Int((progress * 100).rounded(.down)))%")
                .font(Design.Typography.labelEmphasis.font.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
            Button("Cancel", action: cancel)
                .controlSize(.large)
                .help("Stop exporting (Esc)")
        }
    }
}

private struct ExportOptions: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        Form {
            Section {
                fields
            } footer: {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var fields: some View {
        Picker("Layout", selection: Binding(get: { model.exportLayout }, set: { model.setExportLayout($0, fill: model.fillsLayout) })) {
            ForEach(ExportLayout.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        if model.exportLayout != .original {
            Picker("Frame", selection: Binding(get: { model.fillsLayout }, set: { model.setExportLayout(model.exportLayout, fill: $0) })) {
                Text("Fit on background").tag(false)
                Text("Crop to fill").tag(true)
            }
            .pickerStyle(.segmented)
        }
        switch model.format {
        case .mp4:
            Picker("Codec", selection: $model.codec) {
                ForEach(RecordingCodec.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Quality", selection: $model.quality) {
                ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Size", selection: $model.shortSide) {
                Text("Original · \(Dimensions.pixels(Int(model.canvasSize.width), Int(model.canvasSize.height)))").tag(0)
                ForEach(model.availableShortSides, id: \.self) { side in
                    let size = ExportSizing.size(width: Int(model.canvasSize.width), height: Int(model.canvasSize.height), shortSide: side)
                    Text("\(side)p · \(Dimensions.pixels(size.width, size.height))").tag(side)
                }
            }
        case .gif:
            Picker("Frame rate", selection: $model.gifFPS) {
                ForEach(model.availableGIFFrameRates, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Width", selection: $model.gifWidth) {
                Text("Original · \(Int(model.canvasSize.width)) px").tag(0)
                ForEach(model.availableGIFWidths, id: \.self) { Text("\($0) px").tag($0) }
            }
        }
    }

    private var footnote: String {
        let length = "Exports \(Timecode.duration(model.trim.length)) of \(Timecode.duration(model.duration))."
        let reframe = model.fillsLayout ? " Drag the preview to choose what stays in frame." : ""
        switch model.format {
        case .mp4: return length + reframe + " HEVC makes smaller files; H.264 plays everywhere."
        case .gif: return length + reframe + " A lower frame rate or width makes a smaller GIF."
        }
    }
}
