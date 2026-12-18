import Annotation
import AppKit
import AVFoundation
import Imaging
import KeyboardShortcuts
import Naming
import Recording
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

    /// For panes taller than a small display: a fixed height that scrolls.
    func scrollingPaneStyle() -> some View {
        formStyle(.grouped)
            .frame(width: paneWidth, height: 640)
    }
}

struct GeneralPane: View {
    @Bindable private var settings = SettingsStore.shared
    private let login = LaunchAtLogin.shared

    var body: some View {
        Form {
            Section {
                Toggle("Open Pellicle at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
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
                ScreenAccessRow()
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

private struct ScreenAccessRow: View {
    var access = ScreenAccess.shared

    var body: some View {
        LabeledContent {
            switch access.state {
            case .denied:
                Button("Open System Settings\u{2026}") { Permissions.requestOrOpenSettings() }
            case .needsRestart:
                Button("Restart Pellicle") { Permissions.relaunch() }
            case .granted:
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Allowed")
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            Text("Screen Recording")
            Text(access.state == .needsRestart ? "Restart to start using the access you gave." : "Needed for screenshots and recordings.")
        }
        .task { await access.monitor() }
    }
}

struct ShortcutsPane: View {
    var body: some View {
        Form {
            ForEach(Hotkeys.Group.allCases, id: \.self) { group in
                Section {
                    ForEach(Hotkeys.bindings(in: group), id: \.name) { binding in
                        KeyboardShortcuts.Recorder(binding.title, name: binding.name)
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if group == Hotkeys.Group.allCases.last {
                        HStack {
                            Spacer()
                            Button("Restore Defaults") {
                                KeyboardShortcuts.reset(Hotkeys.bindings.map(\.name))
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .scrollingPaneStyle()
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
            Section {
                Toggle("Show Quick Access Overlay", isOn: $settings.afterCaptureShowQuickAccess)
                Toggle("Copy to clipboard", isOn: $settings.afterCaptureCopy)
                Toggle("Save to folder", isOn: $settings.afterCaptureSave)
                Toggle("Open annotation editor", isOn: $settings.afterCaptureAnnotate)
            } header: {
                Text("After capture")
            } footer: {
                Text("Hold Control as you confirm a capture to copy it instead.")
            }
            Section {
                Picker("Apply default preset", selection: $settings.beautifyAutoApply) {
                    Text("Never").tag(BeautifyAutoApply.never)
                    Text("To window captures").tag(BeautifyAutoApply.windows)
                    Text("To every capture").tag(BeautifyAutoApply.all)
                }
                Picker("Default preset", selection: Binding(
                    get: { settings.beautifyPresets.defaultID },
                    set: { settings.beautifyPresets.setDefault($0) }
                )) {
                    Text("None").tag(UUID?.none)
                    ForEach(settings.beautifyPresets.presets) { preset in
                        Text(preset.name).tag(UUID?.some(preset.id))
                    }
                }
                .disabled(settings.beautifyAutoApply == .never)
                Toggle("Apply when copying and saving", isOn: $settings.beautifyAutoApplyOutside)
                    .disabled(settings.beautifyAutoApply == .never)
            } header: {
                Text("Beautify")
            } footer: {
                Text(settings.beautifyAutoApply == .never || settings.beautifyPresets.defaultPreset == nil
                    ? "Save presets in the editor's Beautify panel, then choose which captures start with your default."
                    : settings.beautifyAutoApplyOutside
                    ? "Copies, saves and the thumbnail get the background straight away. The editor still opens with it as a style you can change or remove."
                    : "The editor opens with the preset applied, ready to change or remove.")
            }
            Section {
                LabeledContent("Save folder") {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: settings.saveFolder.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(.secondary)
                            .help(settings.saveFolder.path)
                        Button("Choose\u{2026}", action: chooseFolder)
                    }
                }
                Picker("Format", selection: $settings.imageFormat) {
                    ForEach(ImageFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if settings.imageFormat.isLossy {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $settings.imageQuality, in: 0.3...1)
                                .frame(width: 160)
                            Text(qualityLabel)
                                .monospacedDigit()
                                .frame(width: 58, alignment: .trailing)
                        }
                    }
                }
                TextField("File name", text: $settings.filenameTemplate)
                Toggle("Ask for name after capture", isOn: $settings.askForName)
                LabeledContent("Preview") {
                    Text(preview)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Saving")
            } footer: {
                Text("Text in braces is a date format, like {yyyy-MM-dd} or {HH.mm.ss}.")
            }
            Section("Options") {
                Toggle("Downscale Retina captures to 1x", isOn: Binding(
                    get: { settings.captureScale == .oneX },
                    set: { settings.captureScale = $0 ? .oneX : .native }
                ))
                Picker("Self-timer", selection: $settings.selfTimerSeconds) {
                    ForEach(withCurrent(SelfTimer.choices, settings.selfTimerSeconds), id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Toggle("Include window shadow", isOn: $settings.includeWindowShadow)
                Toggle("Hide desktop icons", isOn: $settings.hideDesktopIcons)
                Toggle("Freeze the screen while selecting", isOn: $settings.freezeScreen)
                Toggle("Confirm selection on release", isOn: $settings.confirmSelectionOnRelease)
                Text("Turn off to resize the area with handles, type an exact size or pick an aspect ratio, then press Return.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollingPaneStyle()
    }

    private var qualityLabel: String {
        if settings.imageFormat == .webp && settings.imageQuality >= 1 { return "Lossless" }
        return "\(Int((settings.imageQuality * 100).rounded()))%"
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
    @State private var microphones: [Microphones.Device] = []
    @State private var cameras: [Cameras.Device] = []
    @State private var cameraAccess = Cameras.access
    @State private var keystrokeAccess = KeystrokeAccess.isGranted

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
                Picker("Countdown", selection: $settings.recordingCountdown) {
                    Text("Off").tag(0)
                    ForEach(withCurrent([3, 5, 10], settings.recordingCountdown).filter { $0 > 0 }, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Toggle(isOn: $settings.recordingHideNotifications) {
                    Text("Leave notifications out")
                    Text("Keeps banners out of the file. A Focus also hides them on screen.")
                }
            }
            Section("Audio") {
                Picker("Microphone", selection: microphone) {
                    Text("None").tag("")
                    Divider()
                    Text("System Default").tag(Self.systemDefault)
                    ForEach(microphones, id: \.id) { Text($0.name).tag($0.id) }
                }
                Toggle("Record system audio", isOn: $settings.recordingSystemAudio)
            }
            Section("On screen") {
                Toggle("Show cursor", isOn: $settings.recordingShowCursor)
                Toggle("Highlight clicks", isOn: $settings.recordingHighlightClicks)
                Toggle("Show keystrokes", isOn: $settings.recordingKeystrokes)
                if settings.recordingKeystrokes {
                    Picker("Keys shown", selection: $settings.recordingKeystrokeMode) {
                        Text("Shortcuts only").tag(KeystrokeFeed.Mode.shortcuts)
                        Text("All keys").tag(KeystrokeFeed.Mode.allKeys)
                    }
                    if !keystrokeAccess {
                        AccessRow(title: "Input Monitoring", detail: "Lets Pellicle see which keys you press.", action: "Allow\u{2026}") {
                            KeystrokeAccess.requestOrOpenSettings()
                        }
                    }
                }
                Picker("Camera", selection: camera) {
                    Text("None").tag("")
                    Divider()
                    ForEach(cameras, id: \.id) { Text($0.name).tag($0.id) }
                }
                if cameraAccess == .denied {
                    AccessRow(title: "Camera access", detail: "Turned off for Pellicle in Privacy & Security.", action: "Open Settings\u{2026}") {
                        NSWorkspace.shared.open(Cameras.settingsURL)
                    }
                }
                if settings.recordingCamera {
                    LabeledContent("Camera style") {
                        HStack(spacing: 10) {
                            Picker("Shape", selection: $settings.recordingCameraShape) {
                                Image(systemName: "circle").accessibilityLabel("Circle").tag(CameraShape.circle)
                                Image(systemName: "rectangle").accessibilityLabel("Rounded rectangle").tag(CameraShape.roundedRect)
                            }
                            Picker("Size", selection: $settings.recordingCameraSize) {
                                Text("S").accessibilityLabel("Small").tag(CameraSize.small)
                                Text("M").accessibilityLabel("Medium").tag(CameraSize.medium)
                                Text("L").accessibilityLabel("Large").tag(CameraSize.large)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    Toggle("Mirror camera", isOn: $settings.recordingCameraMirror)
                }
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
        .task {
            microphones = Microphones.all
            cameras = Cameras.all
            while !Task.isCancelled {
                cameraAccess = Cameras.access
                keystrokeAccess = KeystrokeAccess.isGranted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static let systemDefault = "default"

    /// "" is no microphone, "default" follows the system, anything else is a device ID.
    private var microphone: Binding<String> {
        Binding {
            guard settings.recordingMicrophone else { return "" }
            guard let id = settings.recordingMicrophoneID, microphones.contains(where: { $0.id == id }) else { return Self.systemDefault }
            return id
        } set: { choice in
            settings.recordingMicrophone = !choice.isEmpty
            if !choice.isEmpty { settings.recordingMicrophoneID = choice == Self.systemDefault ? nil : choice }
        }
    }

    private var camera: Binding<String> {
        Binding {
            guard settings.recordingCamera, let device = Cameras.resolve(settings.recordingCameraID) else { return "" }
            return device.id
        } set: { choice in
            guard !choice.isEmpty else {
                settings.recordingCamera = false
                return
            }
            settings.recordingCameraID = choice
            switch Cameras.access {
            case .granted:
                settings.recordingCamera = true
            case .undetermined:
                Task {
                    settings.recordingCamera = await AVCaptureDevice.requestAccess(for: .video)
                    cameraAccess = Cameras.access
                }
            case .denied:
                cameraAccess = .denied
            }
        }
    }
}

private struct AccessRow: View {
    let title: String
    let detail: String
    let action: String
    let perform: () -> Void

    var body: some View {
        LabeledContent {
            Button(action, action: perform)
        } label: {
            Label {
                Text(title)
                Text(detail)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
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
