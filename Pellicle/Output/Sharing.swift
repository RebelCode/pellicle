import AppKit
import SwiftUI

/// The system Share menu for captures, from a button or as an item in a context menu.
enum Sharing {
    /// The picker shown last; kept until it closes, since the picker doesn't keep itself or its delegate alive.
    private static var current: (picker: NSSharingServicePicker, delegate: PickerDelegate)?

    /// Opens the Share menu under view. finished runs once it closes, whether or not a service was picked.
    static func show(_ items: [Any], from view: NSView, edge: NSRectEdge = .minY, finished: (() -> Void)? = nil) {
        guard !items.isEmpty, view.window != nil else {
            finished?()
            return
        }
        let picker = NSSharingServicePicker(items: items)
        let delegate = PickerDelegate {
            current = nil
            finished?()
        }
        picker.delegate = delegate
        current = (picker, delegate)
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
    }

    /// A "Share" item with the system's services in its submenu, for a context menu.
    static func menuItem(for items: [Any]) -> NSMenuItem {
        let picker = NSSharingServicePicker(items: items)
        let item = picker.standardShareMenuItem
        item.representedObject = picker
        return item
    }

    #if DEBUG
    /// What the Share item offers for these items, for checks that it has something in it.
    static func debugDescribe(_ items: [Any]) -> String {
        let item = NSSharingServicePicker(items: items).standardShareMenuItem
        if let submenu = item.submenu {
            submenu.delegate?.menuNeedsUpdate?(submenu)
            return "submenu: " + submenu.items.map(\.title).joined(separator: ", ")
        }
        return "\(item.title) action \(item.action.map(NSStringFromSelector) ?? "none") target \(item.target.map { "\(type(of: $0))" } ?? "none")"
    }
    #endif

    private final class PickerDelegate: NSObject, NSSharingServicePickerDelegate {
        private let closed: () -> Void

        init(closed: @escaping () -> Void) {
            self.closed = closed
        }

        func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            closed()
        }
    }
}

/// Holds the AppKit view behind a SwiftUI control, so the Share menu can open under it.
@MainActor
final class ShareAnchor {
    fileprivate(set) weak var view: NSView?
}

private struct ShareAnchorView: NSViewRepresentable {
    let anchor: ShareAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

extension View {
    /// Marks this view as where the Share menu opens.
    func shareAnchor(_ anchor: ShareAnchor) -> some View {
        background(ShareAnchorView(anchor: anchor))
    }
}
