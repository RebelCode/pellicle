/// Which on-screen windows a click can capture, and which desktop furniture a capture leaves out.
public enum CapturableWindows {
    public enum Kind: Equatable, Sendable {
        /// An ordinary app window.
        case window
        /// A floating, modal or utility panel, such as an inspector or a sheet-like panel.
        case panel
        /// An open menu, context menu or popover.
        case menu
    }

    /// The kind of window a window-server layer holds. Layers that belong to the system, such as the Dock,
    /// the menu bar and its status items, the desktop and the screen saver, give nil.
    public static func kind(layer: Int) -> Kind? {
        switch layer {
        case 0: .window
        // Floating and torn-off menus (3), modal panels (8) and utility windows (19).
        case 3, 8, 19: .panel
        // Pop-up menus (101) and the popovers and context menus apps open at that level.
        case 101: .menu
        default: nil
        }
    }

    public struct Window: Equatable, Sendable {
        public let id: UInt32
        public let owner: Int32
        public let layer: Int

        public init(id: UInt32, owner: Int32, layer: Int) {
            self.id = id
            self.owner = owner
            self.layer = layer
        }
    }

    public struct Exclusion: Equatable, Sendable {
        /// Apps left out of the capture.
        public var apps: Set<Int32> = []
        /// Windows of those apps that stay in all the same.
        public var keptWindows: Set<UInt32> = []
    }

    /// Hiding the desktop leaves out Finder's icons and the desktop widgets but keeps Finder windows and notification
    /// banners; hiding notifications leaves out the banners but keeps the widgets. Desktop-level windows sit below layer 0.
    public static func exclusion(windows: [Window], finder: Int32?, notificationCenter: Int32?, hideDesktop: Bool, hideNotifications: Bool) -> Exclusion {
        var exclusion = Exclusion()
        if hideDesktop, let finder {
            exclusion.apps.insert(finder)
            exclusion.keptWindows.formUnion(windows.filter { $0.owner == finder && $0.layer >= 0 }.map(\.id))
        }
        if hideDesktop || hideNotifications, let notificationCenter {
            exclusion.apps.insert(notificationCenter)
            let kept = windows.filter { window in
                guard window.owner == notificationCenter else { return false }
                return window.layer < 0 ? !hideDesktop : !hideNotifications
            }
            exclusion.keptWindows.formUnion(kept.map(\.id))
        }
        return exclusion
    }
}
