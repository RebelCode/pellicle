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
        #if DEBUG
        if let fraction = debugScroll {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { controller.scroll(to: fraction) }
        }
        #endif
    }

    #if DEBUG
    /// How far down to scroll the pane after it opens, 0 to 1, for screenshots of its lower sections.
    static var debugScroll: Double?

    private func scroll(to fraction: Double) {
        guard let scrollView = Self.firstScrollView(in: window?.contentView), let document = scrollView.documentView else { return }
        let range = max(document.frame.height - scrollView.contentView.bounds.height, 0)
        let y = document.isFlipped ? range * fraction : range * (1 - fraction)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private static func firstScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scrollView = view as? NSScrollView, scrollView.documentView != nil { return scrollView }
        return view.subviews.lazy.compactMap { firstScrollView(in: $0) }.first
    }
    #endif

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

    private func select(_ tab: SettingsTab) {
        guard let index = SettingsTab.allCases.firstIndex(of: tab) else { return }
        tabController.selectedTabViewItemIndex = index
        window?.title = tab.title
    }
}
