import AppKit
import Imaging
import KeyboardShortcuts
import SwiftUI

final class SettingsWindowController: NSWindowController {
    private static var shared: SettingsWindowController?

    static func show() {
        let controller = shared ?? SettingsWindowController()
        shared = controller
        controller.showWindow(nil)
        controller.window?.orderFrontRegardless()
    }

    private init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.title = "Pellicle Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

private struct SettingsView: View {
    @Bindable private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section("After capture") {
                Toggle("Show Quick Access Overlay", isOn: $settings.afterCaptureShowQuickAccess)
                Toggle("Copy to clipboard", isOn: $settings.afterCaptureCopy)
                Toggle("Save to folder", isOn: $settings.afterCaptureSave)
                Toggle("Open annotation editor", isOn: $settings.afterCaptureAnnotate)
            }
            Section("Capture") {
                Picker("Format", selection: $settings.imageFormat) {
                    Text("PNG").tag(ImageFormat.png)
                    Text("JPEG").tag(ImageFormat.jpeg)
                }
                Picker("Scale", selection: $settings.captureScale) {
                    Text("Native (Retina)").tag(CaptureScale.native)
                    Text("1x").tag(CaptureScale.oneX)
                }
                TextField("File name", text: $settings.filenameTemplate)
                Toggle("Include window shadow", isOn: $settings.includeWindowShadow)
                Toggle("Hide desktop icons", isOn: $settings.hideDesktopIcons)
                Toggle("Play sound", isOn: $settings.playSound)
            }
            Section("Quick Access") {
                Picker("Position", selection: $settings.quickAccessCorner) {
                    Text("Bottom left").tag(QuickAccessCorner.bottomLeft)
                    Text("Bottom right").tag(QuickAccessCorner.bottomRight)
                }
                Picker("Close after", selection: $settings.quickAccessAutoClose) {
                    Text("Never").tag(0)
                    ForEach([5, 10, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }
            Section("Shortcuts") {
                ForEach(Hotkeys.bindings, id: \.name) { binding in
                    KeyboardShortcuts.Recorder(binding.title, name: binding.name)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
    }
}
