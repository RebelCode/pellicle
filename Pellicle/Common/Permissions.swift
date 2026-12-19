import AppKit
import CoreGraphics
import Observation
import SwiftUI

enum Permissions {
    private static let requestedKey = "didRequestScreenCaptureAccess"
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    static var hasScreenRecording: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static var hasAskedBefore: Bool {
        UserDefaults.standard.bool(forKey: requestedKey)
    }

    /// Asks macOS once (which also lists Pellicle in System Settings); after that, opens System Settings.
    static func requestOrOpenSettings() {
        if !hasAskedBefore {
            UserDefaults.standard.set(true, forKey: requestedKey)
            if CGRequestScreenCaptureAccess() { return }
        }
        NSWorkspace.shared.open(settingsURL)
    }

    /// Quits and opens Pellicle again once this process has exited, passing the onboarding step to resume at.
    static func relaunch(resumingOnboardingAt step: OnboardingStep? = nil) {
        var arguments = [Bundle.main.bundlePath]
        if let step { arguments += ["--args", "-pellicleOnboardingStep", step.rawValue] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$@\"", "\(getpid())"] + arguments
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            HUD.show("Couldn't restart. Quit and open Pellicle again.", symbol: "exclamationmark.triangle")
        }
    }
}

/// Screen Recording access as the user sees it. macOS only applies a new grant to a fresh process,
/// so access granted after launch reads as needing a restart.
@Observable
final class ScreenAccess {
    enum State: String {
        case denied
        case needsRestart
        case granted
    }

    static let shared = ScreenAccess()

    private(set) var state: State
    @ObservationIgnored private let grantedAtLaunch = Permissions.hasScreenRecording
    #if DEBUG
    @ObservationIgnored var debugState: State? { didSet { refresh() } }
    #endif

    private init() {
        state = grantedAtLaunch ? .granted : .denied
    }

    func refresh() {
        #if DEBUG
        if let debugState {
            state = debugState
            return
        }
        #endif
        if grantedAtLaunch {
            state = .granted
        } else if Permissions.hasScreenRecording || Self.canReadOtherWindowTitles() {
            state = .needsRestart
        } else {
            state = .denied
        }
    }

    /// Re-checks every second until the calling task is cancelled.
    func monitor() async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Window titles of other apps are only visible with Screen Recording access, and unlike the preflight
    /// call they reflect a grant made while Pellicle is running.
    private static func canReadOtherWindowTitles() -> Bool {
        let ownPID = Int(getpid())
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? Int != ownPID,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let owner = window[kCGWindowOwnerName as String] as? String,
                  !["Dock", "Window Server", "WindowServer", "Control Centre", "Control Center"].contains(owner),
                  let name = window[kCGWindowName as String] as? String else { return false }
            return !name.isEmpty
        }
    }
}

struct ScreenAccessCard: View {
    var access = ScreenAccess.shared
    @State private var hasRequested = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "rectangle.dashed.badge.record")
                .font(.title3.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Screen Recording")
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            status
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous).strokeBorder(.separator.opacity(0.6)))
        .animation(.easeOut(duration: 0.2), value: access.state)
        .task { await access.monitor() }
    }

    private var detail: String {
        switch access.state {
        case .denied where hasRequested || Permissions.hasAskedBefore:
            "Turn on Pellicle in System Settings. It notices as soon as you do."
        case .denied:
            "Pellicle needs this to see what\u{2019}s on your screen. Captures stay on your Mac."
        case .needsRestart:
            "Access is on. Restart Pellicle so macOS applies it."
        case .granted:
            "Turned on in Privacy\u{00A0}&\u{00A0}Security."
        }
    }

    @ViewBuilder private var status: some View {
        switch access.state {
        case .denied:
            Button(hasRequested || Permissions.hasAskedBefore ? "Open Settings\u{2026}" : "Allow\u{2026}") {
                hasRequested = true
                Permissions.requestOrOpenSettings()
            }
        case .needsRestart, .granted:
            Label {
                Text("Allowed")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            .labelStyle(.titleAndIcon)
            .font(.callout.weight(.medium))
        }
    }
}

final class PermissionWindowController: NSWindowController {
    private static var shared: PermissionWindowController?

    static func show(behindOthers: Bool = false) {
        let controller = shared ?? PermissionWindowController()
        shared = controller
        controller.window?.layoutIfNeeded()
        controller.window?.center()
        if behindOthers {
            controller.window?.orderBack(nil)
            return
        }
        controller.window?.orderFrontRegardless()
        if NSApp.isActive {
            controller.window?.makeKey()
        }
    }

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 260),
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
        window.contentViewController = NSHostingController(rootView: PermissionView(close: { [weak window] in window?.close() }))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

private struct PermissionView: View {
    let close: () -> Void
    var access = ScreenAccess.shared

    var body: some View {
        VStack(spacing: Design.Space.xl) {
            VStack(spacing: Design.Space.xs) {
                Text(title)
                    .font(Design.Typography.title.font)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Design.Space.md) {
                ScreenAccessCard()
                PrivacySettingsPreview()
            }
            HStack {
                Spacer()
                if access.state == .needsRestart {
                    Button("Later", action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Restart Pellicle") { Permissions.relaunch() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(access.state == .granted ? "Done" : "Later", action: close)
                        .keyboardShortcut(access.state == .granted ? .defaultAction : .cancelAction)
                }
            }
        }
        .padding(.horizontal, Design.Space.xxl)
        .padding(.top, 36)
        .padding(.bottom, Design.Space.xl)
        .frame(width: 540)
        .ignoresSafeArea()
        .animation(.easeOut(duration: Motion.layout), value: access.state)
    }

    private var title: String {
        switch access.state {
        case .denied: "Allow Pellicle to see your screen"
        case .needsRestart: "Restart Pellicle to finish"
        case .granted: "Pellicle can see your screen"
        }
    }

    private var subtitle: String {
        switch access.state {
        case .denied: "You only need to do this once."
        case .needsRestart: "macOS applies the access you gave the next time Pellicle opens."
        case .granted: "Screenshots and recordings are ready to go."
        }
    }
}

/// The switch the user is looking for in System Settings, drawn small. It flips on as soon as access is
/// granted, and clicking it does what the card's button does.
struct PrivacySettingsPreview: View {
    var access = ScreenAccess.shared

    private var isOn: Bool { access.state != .denied }

    var body: some View {
        Button {
            Permissions.requestOrOpenSettings()
        } label: {
            VStack(alignment: .leading, spacing: Design.Space.sm) {
                Text("Privacy\u{00A0}&\u{00A0}Security \u{203A} Screen\u{00A0}&\u{00A0}System\u{00A0}Audio\u{00A0}Recording")
                    .font(Design.Typography.label.font)
                    .foregroundStyle(.secondary)
                HStack(spacing: Design.Space.sm) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 24, height: 24)
                    Text("Pellicle")
                        .font(Design.Typography.body.font)
                        .foregroundStyle(.primary)
                    Spacer()
                    MiniSwitch(isOn: isOn)
                }
                .padding(.horizontal, Design.Space.sm)
                .frame(height: 36)
                .background(.background, in: RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous).strokeBorder(.separator.opacity(0.6)))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous).strokeBorder(.separator.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isOn)
        .animation(.snappy(duration: 0.3), value: isOn)
        .accessibilityHidden(true)
    }
}

private struct MiniSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
            .frame(width: 32, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.2), radius: 0.5, y: 0.5)
                    .padding(2)
            }
    }
}
