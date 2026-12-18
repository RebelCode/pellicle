import AppKit
import Imaging
import KeyboardShortcuts
import Naming
import SwiftUI
import Utilities

private let paneWidth: CGFloat = 520

private extension View {
    func paneStyle() -> some View {
        formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: paneWidth)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralPane: View {
    @Bindable private var settings = SettingsStore.shared
    private let login = LaunchAtLogin.shared

    var body: some View {
        Form {
            Section {
                Toggle("Launch Pellicle at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                if login.needsApproval {
                    HStack {
                        Text("Approve Pellicle in System Settings to finish.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { login.openLoginItemsSettings() }
                    }
                }
                Toggle("Show menu bar icon", isOn: $settings.showMenuBarIcon)
                Toggle("Play sounds", isOn: $settings.playSound)
            } footer: {
                if !settings.showMenuBarIcon {
                    Text("With the icon hidden, open Pellicle again from Finder or Spotlight to get back to Settings.")
                }
            }
            Section {
                Toggle("Allow URL automation", isOn: $settings.allowURLAutomation)
            } footer: {
                Text("Any app or website that opens a pellicle:// link can then start captures and recordings.")
            }
        }
        .paneStyle()
        .onAppear { login.refresh() }
    }
}

struct ShortcutsPane: View {
    var body: some View {
        Form {
            Section {
                ForEach(Hotkeys.bindings, id: \.name) { binding in
                    KeyboardShortcuts.Recorder(binding.title, name: binding.name)
                }
            }
            Section("Quick Access") {
                ForEach(Hotkeys.quickAccessBindings, id: \.name) { binding in
                    KeyboardShortcuts.Recorder(binding.title, name: binding.name)
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        KeyboardShortcuts.reset((Hotkeys.bindings + Hotkeys.quickAccessBindings).map(\.name))
                    }
                }
            }
        }
        .paneStyle()
    }
}

struct CapturePane: View {
    @Bindable private var settings = SettingsStore.shared

    private var preview: String {
        let name = FilenameTemplate(settings.filenameTemplate).expand()
        return "\(name).\(settings.imageFormat.fileExtension)"
    }

    var body: some View {
        Form {
            Section("After capture") {
                Toggle("Show Quick Access Overlay", isOn: $settings.afterCaptureShowQuickAccess)
                Toggle("Copy to clipboard", isOn: $settings.afterCaptureCopy)
                Toggle("Save to folder", isOn: $settings.afterCaptureSave)
                Toggle("Open annotation editor", isOn: $settings.afterCaptureAnnotate)
            }
            Section("Saving") {
                LabeledContent("Save folder") {
                    HStack {
                        Text(abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                Picker("Format", selection: $settings.imageFormat) {
                    Text("PNG").tag(ImageFormat.png)
                    Text("JPEG").tag(ImageFormat.jpeg)
                }
                .pickerStyle(.segmented)
                if settings.imageFormat == .jpeg {
                    LabeledContent("JPEG quality") {
                        HStack {
                            Slider(value: $settings.jpegQuality, in: 0.3...1)
                                .frame(width: 160)
                            Text("\(Int((settings.jpegQuality * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
                TextField("File name", text: $settings.filenameTemplate)
                LabeledContent("Preview") {
                    Text(preview)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Text("Anything in braces is a date format, such as {yyyy-MM-dd} or {HH.mm.ss}.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Capture") {
                Picker("Scale", selection: $settings.captureScale) {
                    Text("Native (Retina)").tag(CaptureScale.native)
                    Text("1x").tag(CaptureScale.oneX)
                }
                Toggle("Include window shadow", isOn: $settings.includeWindowShadow)
                Toggle("Hide desktop icons", isOn: $settings.hideDesktopIcons)
                Toggle("Confirm selection on release", isOn: $settings.confirmSelectionOnRelease)
            }
        }
        .paneStyle()
    }

    private var abbreviatedPath: String {
        (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.saveFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveFolder = url
        }
    }
}

struct QuickAccessPane: View {
    @Bindable private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                Picker("Position", selection: $settings.quickAccessCorner) {
                    Text("Bottom left").tag(QuickAccessCorner.bottomLeft)
                    Text("Bottom right").tag(QuickAccessCorner.bottomRight)
                }
                Picker("Size", selection: $settings.quickAccessSize) {
                    ForEach(QuickAccessSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Close after", selection: $settings.quickAccessAutoClose) {
                    Text("Never").tag(0)
                    ForEach(withCurrent([5, 10, 30, 60], settings.quickAccessAutoClose), id: \.self) {
                        Text("\($0) seconds").tag($0)
                    }
                }
            } footer: {
                Text("Swipe a thumbnail towards the screen edge to close it, or away from the edge to save it. While the pointer is over it, ⌘C copies, ⌘S saves, Space opens Quick Look and Esc closes. Option-click Copy to keep it open.")
            }
        }
        .paneStyle()
    }
}

struct RecordingPane: View {
    @Bindable private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section("Video") {
                Picker("Codec", selection: $settings.recordingCodec) {
                    Text("H.264").tag(RecordingCodec.h264)
                    Text("HEVC").tag(RecordingCodec.hevc)
                }
                Picker("Frame rate", selection: $settings.recordingFPS) {
                    ForEach(withCurrent([30, 60], settings.recordingFPS), id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle("Show cursor", isOn: $settings.recordingShowCursor)
                Toggle("Highlight clicks", isOn: $settings.recordingHighlightClicks)
            }
            Section("Audio") {
                Toggle("Record system audio", isOn: $settings.recordingSystemAudio)
                Toggle("Record microphone", isOn: $settings.recordingMicrophone)
            }
            Section("GIF") {
                Picker("Frame rate", selection: $settings.gifFPS) {
                    ForEach(withCurrent([10, 15, 20, 25, 30], settings.gifFPS), id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Maximum width", selection: $settings.gifMaxWidth) {
                    ForEach(withCurrent([480, 640, 800, 1024, 1280], settings.gifMaxWidth), id: \.self) { Text("\($0) px").tag($0) }
                }
            }
        }
        .paneStyle()
    }
}

struct HistoryPane: View {
    @Bindable private var settings = SettingsStore.shared
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section {
                Picker("Keep last", selection: $settings.historyLimit) {
                    Text("Off").tag(0)
                    ForEach(withCurrent([25, 50, 100, 250, 500, 1000], settings.historyLimit), id: \.self) {
                        Text("\($0) captures").tag($0)
                    }
                }
            }
            Section {
                HStack {
                    Button("Open History") {
                        AppCoordinator.shared.perform(.openHistory, userInitiated: true)
                    }
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmingClear = true }
                }
            }
        }
        .paneStyle()
        .confirmationDialog("Clear all history?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { HistoryStore.shared.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every capture from History. Files you saved elsewhere aren't touched.")
        }
    }
}

private func withCurrent(_ options: [Int], _ current: Int) -> [Int] {
    options.contains(current) || current == 0 ? options : (options + [current]).sorted()
}
