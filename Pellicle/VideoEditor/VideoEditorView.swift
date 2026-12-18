import AppKit
import AVFoundation
import SwiftUI
import Trimming

struct VideoEditorActions {
    var copy: () -> Void
    var save: () -> Void
    var saveAs: () -> Void
}

struct VideoEditorView: View {
    @Bindable var model: VideoEditorModel
    let timeline: VideoTimelineView
    let actions: VideoEditorActions

    var body: some View {
        VStack(spacing: 0) {
            Stage(model: model)
            Divider()
            VStack(spacing: 8) {
                TimelineRow(model: model, timeline: timeline)
                ControlsRow(model: model, actions: actions)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 14)
            .background(.bar)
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
                .aspectRatio(model.pixelSize.width / max(model.pixelSize.height, 1), contentMode: .fit)
                .padding(24)
                .contentShape(Rectangle())
                .onTapGesture { if !model.isExporting { model.togglePlayback() } }
                .accessibilityLabel("Video preview")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.togglePlayback() }
        }
        .overlay(alignment: .topTrailing) {
            if model.rate != 0 && model.rate != 1 {
                Text(speedLabel)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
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

/// The video with soft rounded corners and a shadow, like the image editor's canvas.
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
        playerLayer.cornerRadius = 6
        playerLayer.cornerCurve = .continuous
        playerLayer.masksToBounds = true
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
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 6, cornerHeight: 6, transform: nil)
        CATransaction.commit()
    }
}

// MARK: Timeline

private struct TimelineRow: View {
    @Bindable var model: VideoEditorModel
    let timeline: VideoTimelineView

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            PlayButton(isPlaying: model.isPlaying) { model.togglePlayback() }
                .frame(height: VideoTimelineView.stripLane)
                .disabled(model.isExporting)
            Text(Timecode.string(model.currentTime))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .frame(minWidth: 58, alignment: .trailing)
                .frame(height: VideoTimelineView.stripLane)
                .help("Playhead")
            TimelineRepresentable(view: timeline)
                .frame(height: VideoTimelineView.bubbleLane + VideoTimelineView.stripLane)
            Text(Timecode.string(model.trim.length))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 58, alignment: .leading)
                .frame(height: VideoTimelineView.stripLane)
                .help(model.trim.isFullLength() ? "Length" : "Length after trimming, from \(Timecode.string(model.duration))")
        }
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

    var body: some View {
        HStack(spacing: 10) {
            AudioControl(model: model)
                .disabled(model.isExporting)
            Spacer(minLength: 12)
            if let progress = model.exportProgress {
                ExportProgress(progress: progress, format: model.format) { model.cancelExport() }
                    .transition(.opacity)
            } else {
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
                    HStack(spacing: 6) {
                        Text(model.exportSummary).monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .help("Export options")
                .popover(isPresented: $model.showsExportOptions, arrowEdge: .top) {
                    ExportOptions(model: model)
                }
                Divider().frame(height: 20).padding(.horizontal, 2)
                Button("Copy", action: actions.copy)
                    .help("Copy the exported file (⌘C)")
                Button("Save As…", action: actions.saveAs)
                    .help("Choose where to save (⇧⌘S)")
                Button("Save", action: actions.save)
                    .buttonStyle(.borderedProminent)
                    .help("Save to the capture folder (⌘S)")
            }
        }
        .controlSize(.large)
        .frame(height: 32)
        .animation(.easeOut(duration: 0.18), value: model.isExporting)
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
                        .font(.system(size: 13, weight: .medium))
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
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 36, height: 28)
                Text("No audio")
                    .font(.system(size: 12))
            }
            .foregroundStyle(.secondary)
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

private struct ExportProgress: View {
    let progress: Double
    let format: VideoExportFormat
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Exporting \(format.title)")
                .font(.system(size: 12, weight: .medium))
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .controlSize(.small)
                .frame(width: 180)
            Text("\(Int((progress * 100).rounded(.down)))%")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
            Button("Cancel", action: cancel)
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
                Text("Original · \(dimensions(Int(model.pixelSize.width), Int(model.pixelSize.height)))").tag(0)
                ForEach(model.availableShortSides, id: \.self) { side in
                    let size = ExportSizing.size(width: Int(model.pixelSize.width), height: Int(model.pixelSize.height), shortSide: side)
                    Text("\(side)p · \(dimensions(size.width, size.height))").tag(side)
                }
            }
        case .gif:
            Picker("Frame rate", selection: $model.gifFPS) {
                ForEach(model.availableGIFFrameRates, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Width", selection: $model.gifWidth) {
                Text("Original · \(Int(model.pixelSize.width)) px").tag(0)
                ForEach(model.availableGIFWidths, id: \.self) { Text("\($0) px").tag($0) }
            }
        }
    }

    private var footnote: String {
        let length = "Exports \(Timecode.string(model.trim.length)) of \(Timecode.string(model.duration))."
        switch model.format {
        case .mp4: return length + " HEVC makes smaller files; H.264 plays everywhere."
        case .gif: return length + " A lower frame rate or width makes a smaller GIF."
        }
    }

    private func dimensions(_ width: Int, _ height: Int) -> String {
        "\(width) × \(height)"
    }
}
