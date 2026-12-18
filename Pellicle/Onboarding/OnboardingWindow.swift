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
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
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
        window.setContentSize(NSSize(width: 620, height: 520))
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
        .frame(width: 620, height: 520)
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

private struct PageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title.weight(.semibold))
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WelcomePage: View {
    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            PageHeader(title: "Welcome to Pellicle", subtitle: "Screenshots, annotation and screen recording, right from your menu bar.")
            ScreenAccessCard()
                .padding(.top, 6)
        }
        .padding(.horizontal, 48)
        .padding(.top, 28)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

private struct ShortcutsPage: View {
    private static let names: [KeyboardShortcuts.Name] = [.captureArea, .captureWindow, .captureFullscreen, .captureText, .recordScreen]

    var body: some View {
        VStack(spacing: 18) {
            PageHeader(title: "Pick your shortcuts", subtitle: "Click a shortcut and press new keys to change it.")
            Form {
                Section {
                    ForEach(Hotkeys.bindings.filter { Self.names.contains($0.name) }, id: \.name) { binding in
                        KeyboardShortcuts.Recorder(binding.title, name: binding.name)
                    }
                } footer: {
                    Text("macOS keeps \u{21E7}\u{2318}3, \u{21E7}\u{2318}4 and \u{21E7}\u{2318}5 for its own screenshots. To give them to Pellicle, turn them off in System Settings \u{203A} Keyboard \u{203A} Keyboard Shortcuts first. More shortcuts are in Settings.")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: 500)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 36)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ReadyPage: View {
    private let login = LaunchAtLogin.shared

    var body: some View {
        VStack(spacing: 22) {
            MenuBarIllustration()
            PageHeader(title: "You\u{2019}re all set", subtitle: "Pellicle lives in your menu bar. Click its icon for every capture, recording and your recent captures.")
            Toggle("Open Pellicle at login", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                .toggleStyle(.checkbox)
                .padding(.top, 4)
        }
        .padding(.horizontal, 56)
        .frame(maxHeight: .infinity, alignment: .center)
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
                .background(.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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
