import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, shortcuts, capture, quickAccess, recording, history

    var title: String {
        switch self {
        case .general: "General"
        case .shortcuts: "Shortcuts"
        case .capture: "Capture"
        case .quickAccess: "Quick Access"
        case .recording: "Recording"
        case .history: "History"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .capture: "camera.viewfinder"
        case .quickAccess: "square.stack"
        case .recording: "record.circle"
        case .history: "clock.arrow.circlepath"
        }
    }

    init?(name: String) {
        let key = name.lowercased().filter { $0.isLetter }
        guard let match = Self.allCases.first(where: { $0.rawValue.lowercased() == key }) else { return nil }
        self = match
    }

    @ViewBuilder var pane: some View {
        switch self {
        case .general: GeneralPane()
        case .shortcuts: ShortcutsPane()
        case .capture: CapturePane()
        case .quickAccess: QuickAccessPane()
        case .recording: RecordingPane()
        case .history: HistoryPane()
        }
    }
}

private final class SettingsTabController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        view.window?.title = tabViewItem?.label ?? "Settings"
        // A pane opens with nothing focused, so the file name field doesn't come up with its text selected.
        DispatchQueue.main.async { [weak self] in self?.view.window?.makeFirstResponder(nil) }
    }
}

final class SettingsWindowController: NSWindowController {
    private static var shared: SettingsWindowController?

    private let tabController = SettingsTabController()

    /// Opens the window. With behindOthers the window is ordered back and the app is not activated.
    static func show(tab: SettingsTab? = nil, behindOthers: Bool = false) {
        let controller = shared ?? SettingsWindowController()
        shared = controller
        if let tab {
            controller.select(tab)
        }
        if behindOthers {
            controller.window?.orderBack(nil)
        } else {
            controller.showWindow(nil)
            controller.window?.orderFrontRegardless()
        }
    }

    private init() {
        tabController.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: tab.pane)
            host.sizingOptions = [.preferredContentSize]
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.identifier = tab.rawValue
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabController.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabController)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.title = SettingsTab.general.title
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    #if DEBUG
    /// Scrolls the open pane to its end, for screenshots of the rows below the fold.
    static func debugScrollToEnd() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            guard let content = shared?.window?.contentView else { return }
            for scroll in scrollViews(in: content) {
                guard let document = scroll.documentView else { continue }
                let end = NSPoint(x: 0, y: document.isFlipped ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0)
                scroll.contentView.scroll(to: end)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView { return [scroll] }
        return view.subviews.flatMap { scrollViews(in: $0) }
    }
    #endif

    private func select(_ tab: SettingsTab) {
        guard let index = SettingsTab.allCases.firstIndex(of: tab) else { return }
        tabController.selectedTabViewItemIndex = index
        window?.title = tab.title
    }
}
