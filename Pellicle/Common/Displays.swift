import AppKit

/// Converts between AppKit screen coordinates (origin bottom-left of the main display, y up)
/// and global display coordinates (origin top-left of the main display, y down) used by
/// CoreGraphics, ScreenCaptureKit and Capture.sourceRect.
enum Displays {
    static var mainHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    static func globalRect(fromAppKit rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func appKitRect(fromGlobal rect: CGRect) -> NSRect {
        NSRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func globalPoint(fromAppKit point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    static func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// The screen that holds most of the rect (AppKit coordinates).
    static func screen(mostlyContaining rect: NSRect) -> NSScreen? {
        NSScreen.screens.max { area($0.frame.intersection(rect)) < area($1.frame.intersection(rect)) }
    }

    private static func area(_ rect: NSRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Stays the same for a display across reconnects and restarts, unlike displayID.
    var persistentID: String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
