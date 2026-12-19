import AppKit
import KeyboardShortcuts
import SwiftUI

enum OnboardingStep: String, CaseIterable {
    case welcome, shortcuts, ready
}

final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: OnboardingWindowController?

    /// First launch, or the relaunch after Screen Recording was granted. People who already granted access
    /// before this window existed are treated as set up.
    static func showIfNeeded() {
        let settings = SettingsStore.shared
        if let step = UserDefaults.standard.string(forKey: "pellicleOnboardingStep").flatMap(OnboardingStep.init(rawValue:)) {
            show(step: step)
        } else if !settings.hasCompletedOnboarding {
            if Permissions.hasScreenRecording {
                settings.hasCompletedOnboarding = true
            } else {
                show(step: .welcome)
            }
        }
    }

    static func show(step: OnboardingStep = .welcome, behindOthers: Bool = false) {
        let controller = shared ?? OnboardingWindowController(step: step)
        shared = controller
        controller.model.step = step
        guard let window = controller.window else { return }
        if behindOthers {
            window.orderBack(nil)
        } else {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    private let model: OnboardingModel

    private init(step: OnboardingStep) {
        model = OnboardingModel(step: step)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: OnboardingView.size.width, height: OnboardingView.size.height),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "Welcome to Pellicle"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        super.init(window: window)
        window.delegate = self
        let model = model
        model.finish = { [weak window] in window?.close() }
        let hosting = NSHostingController(rootView: OnboardingView(model: model))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(OnboardingView.size)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func windowWillClose(_ notification: Notification) {
        SettingsStore.shared.hasCompletedOnboarding = true
        Self.shared = nil
    }
}

@Observable
private final class OnboardingModel {
    var step: OnboardingStep
    var movesForward = true
    @ObservationIgnored var finish: () -> Void = {}

    init(step: OnboardingStep) {
        self.step = step
    }

    func go(to next: OnboardingStep) {
        let all = OnboardingStep.allCases
        movesForward = (all.firstIndex(of: next) ?? 0) > (all.firstIndex(of: step) ?? 0)
        step = next
    }
}

private struct OnboardingView: View {
    static let size = NSSize(width: 620, height: 548)

    @Bindable var model: OnboardingModel
    var access = ScreenAccess.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(model.step)
                    .transition(transition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .ignoresSafeArea()
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.32), value: model.step)
    }

    private var transition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let edge: Edge = model.movesForward ? .trailing : .leading
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .move(edge: edge == .trailing ? .leading : .trailing).combined(with: .opacity)
        )
    }

    @ViewBuilder private var page: some View {
        switch model.step {
        case .welcome: WelcomePage()
        case .shortcuts: ShortcutsPage()
        case .ready: ReadyPage()
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(OnboardingStep.allCases, id: \.self) { step in
                    Capsule()
                        .fill(step == model.step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: step == model.step ? 18 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \((OnboardingStep.allCases.firstIndex(of: model.step) ?? 0) + 1) of \(OnboardingStep.allCases.count)")
            Spacer()
            switch model.step {
            case .welcome:
                if access.state == .needsRestart {
                    Button("Restart Pellicle") { Permissions.relaunch(resumingOnboardingAt: .shortcuts) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    if access.state == .denied {
                        Button("Set Up Later") { model.go(to: .shortcuts) }
                    }
                    Button("Continue") { model.go(to: .shortcuts) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(access.state == .denied)
                }
            case .shortcuts:
                Button("Back") { model.go(to: .welcome) }
                Button("Continue") { model.go(to: .ready) }
                    .keyboardShortcut(.defaultAction)
            case .ready:
                Button("Back") { model.go(to: .shortcuts) }
                Button("Start Using Pellicle") { model.finish() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

/// Every step shares one frame: a hero in a fixed slot, then the title and subtitle, then the step's content,
/// so the title sits at the same height on each step and only the content changes as you move through.
private struct OnboardingPage<Hero: View, Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let hero: Hero
    @ViewBuilder let content: Content

    private static var heroHeight: CGFloat { 80 }

    var body: some View {
        VStack(spacing: 0) {
            hero
                .frame(height: Self.heroHeight)
            VStack(spacing: Design.Space.xs) {
                Text(title)
                    .font(Design.Typography.title.font)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, Design.Space.xl)
            content
                .padding(.top, Design.Space.xl)
        }
        .padding(.horizontal, 48)
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct WelcomePage: View {
    var body: some View {
        OnboardingPage(title: "Welcome to Pellicle", subtitle: AppInfo.tagline.replacingOccurrences(of: " for macOS", with: "\nfor macOS")) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 80, height: 80)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        } content: {
            ScreenAccessCard()
        }
    }
}

private struct ShortcutsPage: View {
    private static let names: [KeyboardShortcuts.Name] = [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordScreen]

    var body: some View {
        OnboardingPage(title: "Pick your shortcuts", subtitle: "Click a shortcut and press new keys to change it.") {
            ShortcutKeycaps()
        } content: {
            VStack(spacing: Design.Space.lg) {
                let bindings = Hotkeys.bindings.filter { Self.names.contains($0.name) }
                VStack(spacing: 0) {
                    ForEach(Array(bindings.enumerated()), id: \.element.name) { index, binding in
                        if index > 0 { Divider() }
                        HStack {
                            Text(SettingsLabel.sentenceCase(binding.title))
                            Spacer()
                            KeyboardShortcuts.Recorder(for: binding.name)
                        }
                        .frame(height: 40)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, Design.Space.xxs)
                .frame(width: 460)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous).strokeBorder(.separator.opacity(0.6)))
                Text("To use \u{21E7}\u{2318}3, \u{21E7}\u{2318}4 or \u{21E7}\u{2318}5, turn them off in System\u{00A0}Settings\u{00A0}\u{203A} Keyboard.\nMore shortcuts are in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 460)
            }
        }
    }
}

/// The Capture Area shortcut drawn as keycaps.
private struct ShortcutKeycaps: View {
    var body: some View {
        HStack(spacing: Design.Space.sm) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, height: 56)
                    .background(.background, in: RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous).strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.1), radius: 0.5, y: 1.5)
            }
        }
        .accessibilityHidden(true)
    }

    private var keys: [String] {
        let shortcut = KeyboardShortcuts.getShortcut(for: .captureArea)?.description ?? "\u{2325}\u{21E7}4"
        return shortcut.map(String.init)
    }
}

private struct ReadyPage: View {
    private let login = LaunchAtLogin.shared

    var body: some View {
        OnboardingPage(title: "You\u{2019}re all set", subtitle: "Pellicle lives in your menu bar.\nClick its icon to capture, record and find recent captures.") {
            MenuBarIllustration()
        } content: {
            HStack(spacing: 14) {
                Image(systemName: "power")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 38, height: 38)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Open Pellicle at login")
                        .font(.headline)
                    Text("It waits in the menu bar, ready for your next capture.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Design.Space.md)
                Toggle("Open Pellicle at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.md, style: .continuous).strokeBorder(.separator.opacity(0.6)))
        }
        .onAppear { login.refresh() }
    }
}

private struct MenuBarIllustration: View {
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 22)
                .background(.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: Design.Radius.xs, style: .continuous))
                .foregroundStyle(.tint)
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                .font(.system(size: 13, weight: .medium))
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .frame(height: 34)
        .background(.background.secondary, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.6)))
        .accessibilityHidden(true)
    }
}
