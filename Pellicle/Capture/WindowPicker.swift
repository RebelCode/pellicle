import AppKit

/// On-screen application windows in front-to-back order, for click-to-capture.
enum WindowPicker {
    struct Item {
        let id: CGWindowID
        let frame: NSRect
        let owner: String
        let pid: pid_t
    }

    static func windowsOnScreen() -> [Item] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner != pid,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            let name = info[kCGWindowOwnerName as String] as? String ?? ""
            return Item(id: id, frame: Displays.appKitRect(fromGlobal: bounds), owner: name, pid: owner)
        }
    }

    static func item(at point: NSPoint, in items: [Item]) -> Item? {
        items.first { $0.frame.contains(point) }
    }
}
