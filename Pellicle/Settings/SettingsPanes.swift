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

extension View {
    func paneStyle() -> some View {
        FittingPane { self }
    }

    func scrollingPaneStyle() -> some View {
        FittingPane { self }
    }
}

/// Sizes a pane to its content, and scrolls only when that's taller than the screen leaves room for.
private struct FittingPane<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        let limit = Self.maximumHeight
        ScrollView {
            content
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(width: paneWidth)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollDisabled((contentHeight ?? 0) <= limit)
        .frame(width: paneWidth, height: min(contentHeight ?? limit, limit))
    }

    /// The visible screen less the title bar, the tab toolbar and a margin.
    private static var maximumHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return max(400, screen - 160)
    }
}

struct GeneralPane: View {
    @Bindable private var settings = SettingsStore.shared
    @Bindable private var updater = Updater.shared
    private let login = LaunchAtLogin.shared

    var body: some View {
        Form {
            Section("App") {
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
                Toggle(isOn: $settings.showMenuBarIcon) {
                    Text("Show menu bar icon")
                    if !settings.showMenuBarIcon {
                        Text("Open Pellicle again from Finder or Spotlight to get back to Settings.")
                    }
                }
                Toggle("Play sounds", isOn: $settings.playSound)
                LabeledContent {
                    Button("Reset Warnings") { Warnings.resetAll() }
                        .disabled(settings.suppressedWarnings.isEmpty)
                } label: {
                    Text("Warnings")
                    Text(warningsNote)
                }
            }
            Section("Permissions") {
                ScreenAccessRow()
            }
            Section("Automation") {
                Toggle(isOn: $settings.allowURLAutomation) {
                    Text("Allow URL automation")
                    Text("Lets apps and websites start captures with pellicle:// links.")
                }
            }
            Section("Backup") {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Import\u{2026}") { SettingsTransfer.importBackup() }
                        Button("Export\u{2026}") { SettingsTransfer.export() }
                    }
                } label: {
                    Text("Settings")
                    Text("Keep your settings, shortcuts and beautify presets in a file, or bring them back from one.")
                }
            }
            Section("Updates") {
                Toggle(isOn: $updater.checksAutomatically) {
                    Text("Check for updates automatically")
                    Text("Pellicle looks for a new version once a day.")
                }
                LabeledContent {
                    Button("Check for Updates\u{2026}") { updater.checkForUpdates() }
                } label: {
                    Text("Version \(Self.version)")
                    Text(lastChecked)
                }
            }
        }
        .paneStyle()
        .onAppear {
            login.refresh()
            updater.refresh()
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    private var warningsNote: String {
        switch settings.suppressedWarnings.count {
        case 0: "Pellicle asks before it discards a recording or moves a file to the Trash."
        case 1: "1 warning is turned off. Reset to see it again."
        case let count: "\(count) warnings are turned off. Reset to see them again."
        }
    }

    private var lastChecked: String {
        guard let date = updater.lastChecked else { return "Not checked yet." }
        return "Last checked \(date.formatted(.relative(presentation: .named)))."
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
                Label {
                    Text("Allowed")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                .labelStyle(.titleAndIcon)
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
                        HStack {
                            Text(SettingsLabel.sentenceCase(binding.title))
                            Spacer()
                            ShortcutRecorder(name: binding.name)
                        }
                    }
                } header: {
                    Text(group == .areaThen ? "After an area capture" : SettingsLabel.sentenceCase(group.title))
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        KeyboardShortcuts.reset(Hotkeys.bindings.map(\.name))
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
        let name = settings.expandedFilename()
        return "\(name).\(settings.imageFormat.fileExtension)"
    }

    var body: some View {
        Form {
            Section {
                AfterCaptureGrid()
            } header: {
                Text("After capture")
            } footer: {
                Text(afterCaptureNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Picker(selection: startingPreset) {
                    Text("No frame").tag(UUID?.none)
                    if !settings.beautifyPresets.presets.isEmpty { Divider() }
                    ForEach(settings.beautifyPresets.presets) { preset in
                        Text(preset.name).tag(UUID?.some(preset.id))
                    }
                } label: {
                    Text("Start new captures with")
                    Text(beautifyNote)
                }
                .disabled(settings.beautifyPresets.presets.isEmpty)
                if settings.beautifyAutoApply != .never, settings.beautifyPresets.defaultPreset != nil {
                    Picker("Use it for", selection: $settings.beautifyAutoApply) {
                        Text("Every capture").tag(BeautifyAutoApply.all)
                        Text("Window captures").tag(BeautifyAutoApply.windows)
                    }
                    Toggle("Apply when copying and saving", isOn: $settings.beautifyAutoApplyOutside)
                }
            } header: {
                Text("Beautify")
            }
            Section {
                SaveFolderPicker()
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
                LabeledContent {
                    TextField("File name", text: $settings.filenameTemplate, prompt: Text(FilenameTemplate.defaultPattern))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .multilineTextAlignment(.leading)
                        .labelsHidden()
                        .frame(width: 280)
                        .help("Text in braces is a date format, like {yyyy-MM-dd} or {HH.mm.ss}. {#} is a number that goes up with every save, and {###} pads it to three digits.")
                } label: {
                    Text("File name")
                }
                if FilenameTemplate(settings.filenameTemplate).usesCounter {
                    LabeledContent {
                        HStack(spacing: 6) {
                            TextField("Next number", value: $settings.filenameCounter, format: .number.grouping(.never))
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .labelsHidden()
                                .frame(width: 72)
                            Stepper("Next number", value: $settings.filenameCounter, in: 0...999_999_999)
                                .labelsHidden()
                        }
                    } label: {
                        Text("Next number")
                        Text("The number {#} gives the next file saved to the folder.")
                    }
                }
                Toggle("Use UTC for the date and time", isOn: $settings.filenameUsesUTC)
                Toggle("Ask for name after capture", isOn: $settings.askForName)
                LabeledContent {
                    Text(preview)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } label: {
                    Text("Preview")
                    Text(FilenameTemplate(settings.filenameTemplate).usesCounter ? "Braces become the date, the time and the number." : "Braces become the date and time.")
                }
            } header: {
                Text("Saving")
            }
            Section("Options") {
                Toggle("Downscale Retina captures to 1x", isOn: Binding(
                    get: { settings.captureScale == .oneX },
                    set: { settings.captureScale = $0 ? .oneX : .native }
                ))
                LabeledContent {
                    HStack(spacing: Design.Space.xs) {
                        TextField("Seconds", value: selfTimerSeconds, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .labelsHidden()
                            .frame(width: 44)
                        Stepper("Seconds", value: selfTimerSeconds, in: SelfTimer.range)
                            .labelsHidden()
                        Text(settings.selfTimerSeconds == 1 ? "second" : "seconds")
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                    }
                } label: {
                    Text("Self-timer")
                    Text("Any length from 1 to 99 seconds.")
                }
                Toggle(isOn: $settings.convertToSRGB) {
                    Text("Convert to sRGB")
                    Text("Colours look the same in apps and browsers that ignore colour profiles.")
                }
                Toggle("Include window shadow", isOn: $settings.includeWindowShadow)
                Toggle("Show the pointer in screenshots", isOn: $settings.captureCursor)
                Toggle("Hide desktop icons and widgets", isOn: $settings.hideDesktopIcons)
                Toggle(isOn: $settings.snapToWindowEdges) {
                    Text("Snap to window edges")
                    Text("Hold Command while dragging to place an edge anywhere.")
                }
                if NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) {
                    Toggle(isOn: $settings.cropNotch) {
                        Text("Crop the notch from full-screen apps")
                        Text("Leaves out the black bar beside the camera.")
                    }
                }
                Toggle("Freeze the screen while selecting", isOn: $settings.freezeScreen)
                Toggle(isOn: $settings.confirmSelectionOnRelease) {
                    Text("Confirm selection on release")
                    Text("Turn off to resize the area with handles, type an exact size or pick an aspect ratio, then press Return.")
                }
            }
            Section("Capture Text") {
                Toggle(isOn: $settings.textCaptureDetectsLinks) {
                    Text("Detect links")
                    Text("Web and email addresses paste as links, and a capture that's a single link can be opened straight away.")
                }
                LabeledContent {
                    ShortcutRecorder(name: .captureTextWithoutLineBreaks)
                } label: {
                    Text("Without line breaks")
                    Text("Joins wrapped lines into paragraphs, for pasting into a single field.")
                }
            }
        }
        .scrollingPaneStyle()
    }

    /// Typed or stepped, the length stays within what the timer offers.
    private var selfTimerSeconds: Binding<Int> {
        Binding { settings.selfTimerSeconds } set: { settings.selfTimerSeconds = SelfTimer.clamped($0) }
    }

    /// "No frame" turns auto-apply off but keeps the default preset; picking a preset makes it the default.
    private var startingPreset: Binding<UUID?> {
        Binding {
            settings.beautifyAutoApply == .never ? nil : settings.beautifyPresets.defaultPreset?.id
        } set: { id in
            guard let id else {
                settings.beautifyAutoApply = .never
                return
            }
            settings.beautifyPresets.setDefault(id)
            if settings.beautifyAutoApply == .never { settings.beautifyAutoApply = .all }
        }
    }

    private var beautifyNote: String {
        if settings.beautifyPresets.presets.isEmpty {
            return "Save a preset in the editor\u{2019}s Beautify panel to start captures with it."
        }
        if settings.beautifyAutoApply == .never || settings.beautifyPresets.defaultPreset == nil {
            return "Captures open plain. Pick a preset to frame them."
        }
        return settings.beautifyAutoApplyOutside
            ? "Copies, saves and the thumbnail get the background straight away. The editor still opens with it as a style you can change or remove."
            : "The editor opens with the preset applied, ready to change or remove."
    }

    private var afterCaptureNote: String {
        if settings.afterCaptureUpload || settings.afterRecordingUpload, !UploadService.shared.isSetUp {
            return "Set up your storage in Upload settings, then captures upload as they're taken."
        }
        switch (settings.screenshotChoices.keepsNothing, settings.recordingChoices.keepsNothing) {
        case (true, true): return "With nothing ticked, captures are only kept in History."
        case (true, false): return "With nothing ticked, screenshots are only kept in History."
        case (false, true): return "With nothing ticked, recordings are only kept in History."
        case (false, false): return "Hold Control as you confirm a screenshot to only copy that one."
        }
    }

    private var qualityLabel: String {
        if settings.imageFormat == .webp && settings.imageQuality >= 1 { return "Lossless" }
        return "\(Int((settings.imageQuality * 100).rounded()))%"
    }

}

/// The after-capture settings as one table: a row per action, a column each for screenshots and recordings.
/// Recordings don't open in the editor or as a pin, so those two cells are empty.
private struct AfterCaptureGrid: View {
    @Bindable private var settings = SettingsStore.shared

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 10) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                header("Screenshots")
                header("Recordings")
            }
            row("Show Quick Access thumbnail", $settings.afterCaptureShowQuickAccess, $settings.afterRecordingShowQuickAccess)
            row("Copy to clipboard", $settings.afterCaptureCopy, $settings.afterRecordingCopy)
            row("Save to folder", $settings.afterCaptureSave, $settings.afterRecordingSave)
            row("Open annotation editor", $settings.afterCaptureAnnotate, nil)
            row("Pin to the screen", $settings.afterCapturePin, nil)
            row("Upload and copy link", $settings.afterCaptureUpload, $settings.afterRecordingUpload)
        }
    }

    private static let column: CGFloat = 96

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: Self.column)
            .gridColumnAlignment(.center)
    }

    private func row(_ title: String, _ screenshot: Binding<Bool>, _ recording: Binding<Bool>?) -> some View {
        GridRow(alignment: .center) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            checkbox(title, for: "screenshots", screenshot)
            if let recording {
                checkbox(title, for: "recordings", recording)
            } else {
                Color.clear.frame(width: Self.column, height: 1)
            }
        }
    }

    private func checkbox(_ title: String, for kind: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("\(title) for \(kind)")
            .frame(width: Self.column)
    }
}

/// The save folder as a pop-up: the common folders, the current one if it's elsewhere, Other… and Show in Finder.
private struct SaveFolderPicker: View {
    @Bindable private var settings = SettingsStore.shared

    private enum Choice: Hashable {
        case folder(String)
        case other
        case reveal
    }

    private static let common: [URL] = [.desktopDirectory, .documentsDirectory, .downloadsDirectory, .picturesDirectory]

    private var current: String { settings.saveFolder.standardizedFileURL.path }

    private var folders: [String] {
        let common = Self.common.map(\.standardizedFileURL.path)
        return common.contains(current) ? common : [current] + common
    }

    var body: some View {
        Picker(selection: choice) {
            ForEach(folders, id: \.self) { path in
                Label {
                    Text(FileManager.default.displayName(atPath: path))
                } icon: {
                    Image(nsImage: Self.icon(for: path))
                }
                .tag(Choice.folder(path))
            }
            Divider()
            Text("Other\u{2026}").tag(Choice.other)
            Text("Show in Finder").tag(Choice.reveal)
        } label: {
            Text("Save folder")
        }
        .help((current as NSString).abbreviatingWithTildeInPath)
    }

    private var choice: Binding<Choice> {
        Binding {
            .folder(current)
        } set: { choice in
            switch choice {
            case .folder(let path):
                settings.saveFolder = URL(fileURLWithPath: path, isDirectory: true)
            case .other:
                DispatchQueue.main.async(execute: chooseFolder)
            case .reveal:
                NSWorkspace.shared.activateFileViewerSelecting([settings.saveFolder])
            }
        }
    }

    private static func icon(for path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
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

enum SettingsLabel {
    private static let names: Set<String> = ["Quick", "Access", "Pellicle", "GIF"]

    /// Command titles are Title Case in menus; Settings rows and headers use sentence case. "Capture Full
    /// Screen" becomes "Capture full screen" and "All-in-One" becomes "All-in-one"; Quick Access, Pellicle and
    /// GIF keep their capitals.
    static func sentenceCase(_ title: String) -> String {
        title.split(separator: " ", omittingEmptySubsequences: false).enumerated().map { index, word in
            let word = String(word)
            if names.contains(word) { return word }
            if index == 0 {
                guard let hyphen = word.firstIndex(of: "-") else { return word }
                return String(word[...hyphen]) + word[word.index(after: hyphen)...].lowercased()
            }
            return word.lowercased()
        }.joined(separator: " ")
    }
}

struct QuickAccessPane: View {
    @Bindable private var settings = SettingsStore.shared
    @State private var screens = QuickAccessPane.connectedScreens()

    var body: some View {
        Form {
            Section {
                LabeledContent("Position") {
                    CornerPicker(selection: $settings.quickAccessCorner)
                }
                Picker("Show on", selection: $settings.quickAccessDisplay) {
                    Text("Display with the pointer").tag(QuickAccessDisplay.pointer)
                    Text("Display of the capture").tag(QuickAccessDisplay.capture)
                    Text("Main display").tag(QuickAccessDisplay.main)
                    if screens.count > 1 || isChosenDisplayMissing {
                        Divider()
                        ForEach(screens, id: \.id) { screen in
                            Text(screen.name).tag(QuickAccessDisplay.display(screen.id))
                        }
                        if case .display(let id) = settings.quickAccessDisplay, isChosenDisplayMissing {
                            Text("Disconnected display").tag(QuickAccessDisplay.display(id))
                        }
                    }
                }
                Picker("Size", selection: $settings.quickAccessSize) {
                    ForEach(QuickAccessSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(selection: $settings.quickAccessAutoClose) {
                    Text("Never").tag(0)
                    ForEach(withCurrent([5, 10, 30, 60], settings.quickAccessAutoClose), id: \.self) {
                        Text("\($0) seconds").tag($0)
                    }
                } label: {
                    Text("Close after")
                }
            } header: {
                Text("Thumbnail")
            } footer: {
                Text("Swipe a thumbnail toward the screen edge to close it, or away to save it. Hover and press \u{2318}C to copy, \u{2318}S to save, \u{2318}T to copy its text or Space to preview.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Pinned screenshots") {
                Toggle(isOn: $settings.pinShowsBorder) {
                    Text("Show border")
                    Text("A thin edge that keeps a pin apart from the window behind it.")
                }
                .onChange(of: settings.pinShowsBorder) { PinController.shared.refreshBorders() }
            }
        }
        .paneStyle()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = Self.connectedScreens()
        }
    }

    private var isChosenDisplayMissing: Bool {
        guard case .display(let id) = settings.quickAccessDisplay else { return false }
        return !screens.contains { $0.id == id }
    }

    private struct Screen {
        let id: String
        let name: String
    }

    private static func connectedScreens() -> [Screen] {
        NSScreen.screens.compactMap { screen in
            screen.persistentID.map { Screen(id: $0, name: screen.localizedName) }
        }
    }
}

/// A miniature screen with a slot in each corner; the chosen corner holds a small card stack.
private struct CornerPicker: View {
    @Binding var selection: QuickAccessCorner
    @Environment(\.colorScheme) private var colorScheme

    private static let size = CGSize(width: 132, height: 84)
    private static let inset: CGFloat = 7
    private static let slot = CGSize(width: 30, height: 19)
    private static let screenShape = RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous)

    var body: some View {
        ZStack {
            Self.screenShape.fill(screenFill)
            VStack(spacing: 0) {
                // A menu bar strip, so top and bottom read at a glance.
                Rectangle().fill(.primary.opacity(colorScheme == .dark ? 0.16 : 0.1)).frame(height: 6)
                Spacer(minLength: 0)
            }
            .clipShape(Self.screenShape)
            ForEach(QuickAccessCorner.allCases, id: \.self) { corner in
                slot(corner)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(for: corner))
                    .padding(.horizontal, Self.inset)
                    .padding(.top, Self.inset + 6)
                    .padding(.bottom, Self.inset)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(Self.screenShape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
        .padding(.vertical, Design.Space.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Position")
    }

    private var screenFill: some ShapeStyle {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(white: 0.24), Color(white: 0.17)]
                : [Color(white: 0.93), Color(white: 0.86)],
            startPoint: .top, endPoint: .bottom
        )
    }

    private func alignment(for corner: QuickAccessCorner) -> Alignment {
        switch corner {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    private func slot(_ corner: QuickAccessCorner) -> some View {
        let chosen = selection == corner
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { selection = corner }
        } label: {
            ZStack(alignment: corner.isTop ? .top : .bottom) {
                if chosen {
                    // The card behind, peeking out on the side away from the corner, as the stack grows.
                    shape.fill(Color.accentColor.opacity(0.35))
                        .frame(width: Self.slot.width - 6, height: Self.slot.height)
                        .offset(y: corner.isTop ? 4 : -4)
                }
                shape.fill(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.001)))
                    .overlay(shape.strokeBorder(chosen ? Color.white.opacity(0.5) : Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: chosen ? 0.5 : 1, dash: chosen ? [] : [2.5, 2])))
                    .shadow(color: .black.opacity(chosen ? 0.18 : 0), radius: 1, y: 0.5)
                    .frame(width: Self.slot.width, height: Self.slot.height)
            }
            .frame(width: Self.slot.width, height: Self.slot.height + 4, alignment: corner.isTop ? .top : .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(corner.title)
        .accessibilityLabel(corner.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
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
                    ForEach(withCurrent(RecordingFrameRate.choices(maximumDisplayRate: Self.fastestDisplay), settings.recordingFPS), id: \.self) {
                        Text("\($0) fps").tag($0)
                    }
                }
                Picker("Resolution", selection: $settings.recordingResolution) {
                    Text("Full (Retina)").tag(RecordingResolution.native)
                    Text("Standard (1x)").tag(RecordingResolution.oneX)
                    Divider()
                    Text("Up to 4K (2160p)").tag(RecordingResolution.p2160)
                    Text("Up to 1440p").tag(RecordingResolution.p1440)
                    Text("Up to 1080p").tag(RecordingResolution.p1080)
                    Text("Up to 720p").tag(RecordingResolution.p720)
                }
                Picker("Countdown", selection: $settings.recordingCountdown) {
                    Text("Off").tag(0)
                    ForEach(withCurrent([3, 5, 10], settings.recordingCountdown).filter { $0 > 0 }, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Toggle(isOn: $settings.recordingHideNotifications) {
                    Text("Hide notifications while recording")
                    Text("Keeps banners out of the file. A Focus also hides them on screen.")
                }
                Toggle("Dim the screen while paused", isOn: $settings.recordingDimWhilePaused)
            }
            Section("Audio") {
                Picker("Microphone", selection: microphone) {
                    Text("None").tag("")
                    Divider()
                    Text("System Default").tag(Self.systemDefault)
                    ForEach(microphones, id: \.id) { Text($0.name).tag($0.id) }
                }
                Toggle("Record system audio", isOn: $settings.recordingSystemAudio)
                Toggle(isOn: $settings.recordingMonoAudio) {
                    Text("Record in mono")
                    Text("Mixes every channel into one, so a mic on one input of an interface plays in both ears.")
                }
                Toggle(isOn: $settings.recordingSilenceWarning) {
                    Text("Warn when the microphone is silent")
                    Text("The recording bar says so when the mic hears nothing for a few seconds.")
                }
                .disabled(!settings.recordingMicrophone)
            }
            Section("On screen") {
                Toggle("Show cursor", isOn: $settings.recordingShowCursor)
                Toggle("Highlight clicks", isOn: $settings.recordingHighlightClicks)
                if settings.recordingHighlightClicks {
                    ClickHighlightOptions(style: $settings.recordingClickStyle)
                }
                Toggle("Show keystrokes", isOn: $settings.recordingKeystrokes)
                if settings.recordingKeystrokes {
                    Picker("Keys shown", selection: $settings.recordingKeystrokeMode) {
                        Text("Shortcuts only").tag(KeystrokeFeed.Mode.shortcuts)
                        Text("All keys").tag(KeystrokeFeed.Mode.allKeys)
                    }
                    Picker("Position", selection: $settings.recordingKeystrokePosition) {
                        ForEach(KeystrokePosition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    LabeledContent("Keystroke style") {
                        HStack(spacing: 10) {
                            Picker("Style", selection: $settings.recordingKeystrokeStyle) {
                                Text("Dark").tag(KeystrokeStyle.dark)
                                Text("Light").tag(KeystrokeStyle.light)
                            }
                            Picker("Size", selection: $settings.recordingKeystrokeSize) {
                                Text("S").accessibilityLabel("Small").tag(KeystrokeSize.small)
                                Text("M").accessibilityLabel("Medium").tag(KeystrokeSize.medium)
                                Text("L").accessibilityLabel("Large").tag(KeystrokeSize.large)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    if !keystrokeAccess {
                        AccessRow(title: "Input Monitoring", detail: "Lets Pellicle see which keys you press.", action: "Allow\u{2026}") {
                            KeystrokeAccess.requestOrOpenSettings()
                        }
                    }
                }
                Picker(selection: camera) {
                    Text("None").tag("")
                    Divider()
                    ForEach(cameras, id: \.id) { Text($0.name).tag($0.id) }
                } label: {
                    Text("Camera")
                    if settings.recordingCamera {
                        Text("Works with Presenter Overlay too.")
                    }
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
    private static var fastestDisplay: Int { NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60 }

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
            Section("Library") {
                Picker(selection: $settings.historyLimit) {
                    Text("Off").tag(0)
                    ForEach(withCurrent([25, 50, 100, 250, 500, 1000], settings.historyLimit), id: \.self) {
                        Text("\($0) captures").tag($0)
                    }
                } label: {
                    Text("Keep last")
                    Text("Older captures make room for new ones. [Open\u{00A0}History](pellicle-settings:history)")
                }
                Picker(selection: $settings.historyRetention) {
                    ForEach(HistoryRetention.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Remove captures")
                    Text("Older captures leave History by themselves.")
                }
                LabeledContent {
                    Button {
                        confirmingClear = true
                    } label: {
                        Text("Clear History\u{2026}")
                            .foregroundStyle(.red)
                    }
                } label: {
                    Text("Clear history")
                    Text("Saved files stay where they are.")
                }
            }
            Section("Search") {
                Toggle(isOn: Binding(get: { settings.historyTextSearch }, set: { HistoryStore.shared.setTextSearch($0) })) {
                    Text("Make screenshot text searchable")
                    Text("Pellicle reads it on this Mac. Turning this off forgets it.")
                }
            }
        }
        .paneStyle()
        .onChange(of: settings.historyRetention) { HistoryStore.shared.prune() }
        .onChange(of: settings.historyLimit) { HistoryStore.shared.prune() }
        .environment(\.openURL, OpenURLAction { _ in
            AppCoordinator.shared.perform(.openHistory, userInitiated: true)
            return .handled
        })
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


/// The shortcut recorder, showing a quiet "None" for an empty shortcut until the pointer is over it, so a pane
/// of unset shortcuts doesn't read as a column of buttons.
struct ShortcutRecorder: NSViewRepresentable {
    let name: KeyboardShortcuts.Name

    func makeNSView(context: Context) -> ShortcutRecorderView {
        ShortcutRecorderView(name: name)
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        view.recorder.shortcutName = name
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShortcutRecorderView, context: Context) -> CGSize? {
        nsView.recorder.intrinsicContentSize
    }
}

final class ShortcutRecorderView: NSView {
    let recorder: KeyboardShortcuts.RecorderCocoa
    private let prompt: String?
    private var hovering = false

    init(name: KeyboardShortcuts.Name) {
        recorder = KeyboardShortcuts.RecorderCocoa(for: name)
        prompt = recorder.placeholderString
        super.init(frame: .zero)
        recorder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(recorder)
        NSLayoutConstraint.activate([
            recorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            recorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            recorder.topAnchor.constraint(equalTo: topAnchor),
            recorder.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(self, selector: #selector(editingEnded), name: NSControl.textDidEndEditingNotification, object: recorder)
        updatePlaceholder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize { recorder.intrinsicContentSize }

    override var firstBaselineOffsetFromTop: CGFloat { recorder.firstBaselineOffsetFromTop }

    override var lastBaselineOffsetFromBottom: CGFloat { recorder.lastBaselineOffsetFromBottom }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updatePlaceholder()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updatePlaceholder()
    }

    /// The recorder puts its own prompt back when recording ends, so the quiet one goes back on a turn later.
    @objc private func editingEnded() {
        DispatchQueue.main.async { [weak self] in self?.updatePlaceholder() }
    }

    private func updatePlaceholder() {
        guard recorder.currentEditor() == nil else { return }
        recorder.placeholderString = hovering ? prompt : "None"
    }
}
