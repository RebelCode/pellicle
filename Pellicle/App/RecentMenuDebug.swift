#if DEBUG
import AppKit
import OSLog

/// pellicle://debug/recent-menu?seed=<dir>&appearance=light|dark&highlight=<row>
/// Seeds History from the folder, then lays the Recent Captures submenu's own items (their titles, subtitles and
/// tile images) out in a panel the way the menu draws them, since a real menu can't open without taking the keyboard.
enum RecentMenuDebug {
    static func show(highlight: Int?) {
        let store = HistoryStore.shared
        store.load()
        Task {
            // Seeded records land one by one; wait for them to settle, then for their pictures.
            var count = -1
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(250))
                if store.isLoaded, store.records.count == count { break }
                count = store.records.count
            }
            let menu = StatusMenu()
            _ = menu.debugRecentItems()
            try? await Task.sleep(for: .seconds(1.5))
            let items = menu.debugRecentItems().filter { !$0.isAlternate && !$0.isHidden }
            Logger.pellicle.info("recent-menu: \(items.count) items")
            present(items, highlight: highlight, keeping: menu)
        }
    }

    private static var panels: [NSPanel] = []
    private static var menus: [StatusMenu] = []

    private static func present(_ items: [NSMenuItem], highlight: Int?, keeping menu: StatusMenu) {
        let sketch = MenuSketchView(items: items, highlight: highlight)
        let size = sketch.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: 80, y: 120), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.maskImage = roundedMask(radius: 10)
        sketch.frame = effect.bounds
        effect.addSubview(sketch)
        panel.contentView = effect
        panel.orderFront(nil)
        panels.append(panel)
        menus.append(menu)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Draws menu items with the metrics of a macOS menu: rows of image, title and subtitle, separators, and one
/// row in its highlighted state when asked.
private final class MenuSketchView: NSView {
    private let items: [NSMenuItem]
    private let highlight: Int?
    private static let width: CGFloat = 248
    private static let inset: CGFloat = 5
    private static let leading: CGFloat = 14

    init(items: [NSMenuItem], highlight: Int?) {
        self.items = items
        self.highlight = highlight
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var fittingSize: NSSize {
        NSSize(width: Self.width, height: items.map(rowHeight).reduce(Self.inset * 2, +))
    }

    private func rowHeight(_ item: NSMenuItem) -> CGFloat {
        if item.isSeparatorItem { return 11 }
        if let image = item.image { return max(image.size.height + 8, 22) }
        return item.subtitle == nil ? 22 : 34
    }

    override func draw(_ dirtyRect: NSRect) {
        var y = Self.inset
        for (index, item) in items.enumerated() {
            let height = rowHeight(item)
            let row = NSRect(x: Self.inset, y: y, width: bounds.width - Self.inset * 2, height: height)
            if item.isSeparatorItem {
                NSColor.separatorColor.setFill()
                NSRect(x: Self.leading, y: row.midY - 0.5, width: bounds.width - Self.leading * 2, height: 1).fill()
            } else {
                drawRow(item, in: row, highlighted: index == highlight)
            }
            y += height
        }
    }

    private func drawRow(_ item: NSMenuItem, in row: NSRect, highlighted: Bool) {
        if highlighted {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: row, xRadius: 6, yRadius: 6).fill()
        }
        var x = Self.leading
        if let image = item.image {
            image.draw(in: NSRect(x: x, y: (row.midY - image.size.height / 2).rounded(), width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: item.isEnabled ? 1 : 0.5, respectFlipped: true, hints: nil)
            x += image.size.width + 8
        }
        let titleColor: NSColor = !item.isEnabled ? .disabledControlTextColor : highlighted ? .selectedMenuItemTextColor : .labelColor
        let title = NSAttributedString(string: item.title, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: titleColor])
        guard let subtitle = item.subtitle else {
            let size = title.size()
            title.draw(at: NSPoint(x: x, y: (row.midY - size.height / 2).rounded()))
            return
        }
        let detailColor: NSColor = highlighted ? NSColor.selectedMenuItemTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
        let detail = NSAttributedString(string: subtitle, attributes: [.font: NSFont.menuFont(ofSize: 11), .foregroundColor: detailColor])
        let titleHeight = title.size().height
        let total = titleHeight + detail.size().height
        let top = (row.midY - total / 2).rounded()
        title.draw(at: NSPoint(x: x, y: top))
        detail.draw(at: NSPoint(x: x, y: top + titleHeight))
    }
}
#endif
