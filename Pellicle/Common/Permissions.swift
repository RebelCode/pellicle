import AppKit
import CoreGraphics
import SwiftUI

enum Permissions {
    private static let requestedKey = "didRequestScreenCaptureAccess"
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    static var hasScreenRecording: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Asks macOS once (which also lists Pellicle in System Settings); after that, opens System Settings.
    static func requestOrOpenSettings() {
        if !UserDefaults.standard.bool(forKey: requestedKey) {
            UserDefaults.standard.set(true, forKey: requestedKey)
            if CGRequestScreenCaptureAccess() { return }
        }
        NSWorkspace.shared.open(settingsURL)
    }
}

final class PermissionWindowController: NSWindowController {
    private static var shared: PermissionWindowController?

    static func show() {
        let controller = shared ?? PermissionWindowController()
        shared = controller
        controller.window?.layoutIfNeeded()
        controller.window?.center()
        controller.window?.orderFrontRegardless()
        if NSApp.isActive {
            controller.window?.makeKey()
        }
    }

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 240),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Screen Recording Permission"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: PermissionView(
            openSettings: {
                Permissions.requestOrOpenSettings()
            },
            close: { [weak window] in
                window?.close()
            }
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

private struct PermissionView: View {
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.dashed.badge.record")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.tint)
            Text("Pellicle needs Screen Recording access")
                .font(.headline)
            Text("Turn on Pellicle in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen the app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Later", action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Open System Settings", action: openSettings)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28)
        .padding(.top, 30)
        .padding(.bottom, 22)
        .frame(width: 440)
    }
}
