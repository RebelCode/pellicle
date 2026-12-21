import AppKit
import Utilities

/// On-screen windows in front-to-back order, for click-to-capture: app windows and panels, and the open menus and
/// popovers a frozen frame still shows.
enum WindowPicker {
    struct Item {
        let id: CGWindowID
        let frame: NSRect
        let owner: String
        let pid: pid_t
        var kind: CapturableWindows.Kind = .window
        var title = ""
    }

    static func windowsOnScreen(includingMenus: Bool = false) -> [Item] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard let kind = CapturableWindows.kind(layer: info[kCGWindowLayer as String] as? Int ?? -1),
                  includingMenus || kind != .menu,
                  let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner != pid,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            let name = info[kCGWindowOwnerName as String] as? String ?? ""
            return Item(
                id: id, frame: Displays.appKitRect(fromGlobal: bounds), owner: name, pid: owner, kind: kind,
                title: info[kCGWindowName as String] as? String ?? ""
            )
        }
    }

    /// Windows that close as soon as Pellicle takes focus: open menus, and the front app's small untitled windows,
    /// which is what a popover is to the window server. They're captured while the overlay opens, before that happens.
    static func transient(in items: [Item], frontmost: pid_t?) -> [Item] {
        let picked = items.filter { item in
            if item.kind == .menu { return true }
            guard item.kind == .window, item.pid == frontmost, item.title.isEmpty,
                  let screen = Displays.screen(mostlyContaining: item.frame) else { return false }
            return item.frame.width <= screen.frame.width * 0.6 && item.frame.height <= screen.frame.height * 0.6
        }
        return Array(picked.prefix(6))
    }

    static func item(at point: NSPoint, in items: [Item]) -> Item? {
        items.first { $0.frame.contains(point) }
    }
}
