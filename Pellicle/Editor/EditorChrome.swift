import Annotation
import AppKit
import SwiftUI

struct EditorActions {
    var copy: () -> Void
    var save: () -> Void
    var saveAs: () -> Void
    var done: () -> Void
    var fileForDragging: () -> URL?
}

extension RGBAColor {
    var swiftUIColor: Color { Color(cgColor: cgColor) }
}

// MARK: Toolbar

struct EditorToolsBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(EditorTool.allCases) { tool in
                if tool == .arrow || tool == .pixelate || tool == .crop {
                    Divider().frame(height: 18).padding(.horizontal, 4)
                }
                ToolButton(tool: tool, isSelected: model.tool == tool) { model.tool = tool }
            }
        }
        .fixedSize()
    }
}

private struct ToolButton: View {
    let tool: EditorTool
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 26)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(isHovering ? 0.08 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("\(tool.title) (\(String(tool.shortcut).uppercased()))")
        .accessibilityLabel(tool.title)
    }
}

struct EditorTrailingBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)") { model.undo() }
                .disabled(!model.canUndo)
            IconButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)") { model.redo() }
                .disabled(!model.canRedo)
            Divider().frame(height: 18).padding(.horizontal, 4)
            IconButton(symbol: "wand.and.sparkles", help: "Beautify", isOn: model.showsBeautify) {
                withAnimation(.snappy(duration: 0.2)) { model.showsBeautify.toggle() }
            }
        }
        .fixedSize()
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    var isOn = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 26)
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                .opacity(isEnabled ? 1 : 0.35)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isOn ? 0.1 : (isHovering && isEnabled ? 0.08 : 0)))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: Content

struct EditorContentView: View {
    @Bindable var model: EditorModel
    let canvas: EditorCanvasView
    let actions: EditorActions

    var body: some View {
        VStack(spacing: 0) {
            StyleStrip(model: model)
            Divider()
            HStack(spacing: 0) {
                CanvasRepresentable(canvas: canvas)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showsBeautify {
                    Divider()
                    BeautifyPanel(model: model)
                        .frame(width: 264)
                        .transition(.move(edge: .trailing))
                }
            }
            Divider()
            BottomBar(model: model, actions: actions)
        }
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    let canvas: EditorCanvasView
    func makeNSView(context: Context) -> EditorCanvasView { canvas }
    func updateNSView(_ nsView: EditorCanvasView, context: Context) {}
}

private struct StyleStrip: View {
    @Bindable var model: EditorModel

    private var contextKind: AnnotationItem.Kind? {
        model.selectedItem?.kind ?? model.tool.kind
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(PaletteColor.presets) { preset in
                    Swatch(color: preset.color.swiftUIColor, isSelected: model.color == preset.color, help: preset.name) {
                        model.setColor(preset.color)
                    }
                }
                CustomColorButton(isSelected: !PaletteColor.presets.contains { $0.color == model.color }, size: 18) {
                    ColorPanelBridge.shared.open(initial: model.color, target: .annotation, for: model)
                }
            }
            Divider().frame(height: 20)
            HStack(spacing: 2) {
                ForEach(EditorModel.strokeWidths, id: \.self) { width in
                    WidthButton(width: width, isSelected: model.strokeWidth == width) { model.setStrokeWidth(width) }
                }
            }
            if contextKind == .rectangle || contextKind == .ellipse {
                Divider().frame(height: 20)
                OptionToggle(title: "Fill", symbol: model.filled ? "square.fill" : "square", isOn: model.filled) {
                    model.setFilled(!model.filled)
                }
            }
            if contextKind == .rectangle {
                OptionToggle(title: "Rounded", symbol: "app", isOn: model.roundedCorners) {
                    model.setRoundedCorners(!model.roundedCorners)
                }
            }
            if contextKind == .text {
                Divider().frame(height: 20)
                OptionToggle(title: "Background", symbol: "character.textbox", isOn: model.textBackground) {
                    model.setTextBackground(!model.textBackground)
                }
            }
            Spacer(minLength: 0)
            Text("\(Int((model.zoom * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .help("Zoomed to fit the window")
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(.bar)
    }
}

private struct Swatch: View {
    let color: Color
    let isSelected: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct WidthButton: View {
    let width: CGFloat
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color.primary)
                .frame(width: 3 + width * 0.9, height: 3 + width * 0.9)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.primary.opacity(0.12) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Size \(Int(width))")
        .accessibilityLabel("Size \(Int(width))")
    }
}

private struct OptionToggle: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct BottomBar: View {
    @Bindable var model: EditorModel
    let actions: EditorActions

    var body: some View {
        HStack(spacing: 10) {
            DragHandle(fileForDragging: actions.fileForDragging)
                .frame(width: 112, height: 30)
                .help("Drag the image into another app")
            Spacer(minLength: 0)
            Button("Copy", action: actions.copy)
                .help("Copy to clipboard (⇧⌘C)")
            Button("Save", action: actions.save)
                .help("Save to the capture folder (⌘S)")
            Button("Save As…", action: actions.saveAs)
                .help("Choose where to save (⇧⌘S)")
            Button("Done", action: actions.done)
                .buttonStyle(.borderedProminent)
                .help("Copy and close")
        }
        .controlSize(.large)
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(.bar)
    }
}

// MARK: Beautify

private struct BeautifyPanel: View {
    @Bindable var model: EditorModel

    private var style: BeautifyStyle { model.document.style }
    private let backgrounds: [BeautifyStyle.Background] = [.none] + BeautifyStyle.gradients + BeautifyStyle.solids

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Beautify").font(.headline)
                    Spacer()
                    Toggle("Beautify", isOn: Binding(
                        get: { style.enabled },
                        set: { value in
                            model.checkpoint()
                            model.document.style.enabled = value
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }

                section("Background") {
                    let columns = Array(repeating: GridItem(.fixed(30), spacing: 8), count: 6)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(Array(backgrounds.enumerated()), id: \.offset) { _, background in
                            BackgroundSwatch(background: background, isSelected: style.background == background) { setBackground(background) }
                        }
                        CustomColorButton(isSelected: !backgrounds.contains(style.background), size: 26) {
                            var initial = RGBAColor.white
                            if case .solid(let color) = style.background { initial = color }
                            ColorPanelBridge.shared.open(initial: initial, target: .background, for: model)
                        }
                        .padding(2)
                    }
                }

                section("Padding") {
                    slider(value: \.padding, range: 0...160, unit: "pt")
                }
                section("Corner radius") {
                    slider(value: \.cornerRadius, range: 0...40, unit: "pt")
                }
                Toggle("Drop shadow", isOn: Binding(
                    get: { style.shadow },
                    set: { value in model.updateStyle { $0.shadow = value } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)

                section("Aspect ratio") {
                    Picker("Aspect ratio", selection: Binding(
                        get: { style.aspect },
                        set: { value in model.updateStyle { $0.aspect = value } }
                    )) {
                        ForEach(BeautifyStyle.Aspect.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .padding(16)
        }
        .background(.background)
    }

    private func setBackground(_ background: BeautifyStyle.Background) {
        model.updateStyle { $0.background = background }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func slider(value keyPath: WritableKeyPath<BeautifyStyle, CGFloat>, range: ClosedRange<CGFloat>, unit: String) -> some View {
        HStack(spacing: 10) {
            Slider(value: Binding(
                get: { style[keyPath: keyPath] },
                set: { value in model.updateStyle(checkpointFirst: false) { $0[keyPath: keyPath] = value.rounded() } }
            ), in: range) { editing in
                if editing { model.checkpoint() } else { model.discardCheckpointIfUnchanged() }
            }
            .controlSize(.small)
            Text("\(Int(style[keyPath: keyPath]))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        }
    }
}

private struct BackgroundSwatch: View {
    let background: BeautifyStyle.Background
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            fill
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    @ViewBuilder private var fill: some View {
        switch background {
        case .none:
            ZStack {
                Color.primary.opacity(0.05)
                Image(systemName: "circle.slash").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        case .solid(let color):
            color.swiftUIColor
        case .gradient(let from, let to):
            LinearGradient(colors: [from.swiftUIColor, to.swiftUIColor], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var helpText: String {
        switch background {
        case .none: "No background"
        case .solid: "Solid colour"
        case .gradient: "Gradient"
        }
    }
}

private struct CustomColorButton: View {
    let isSelected: Bool
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Custom colour")
        .accessibilityLabel("Custom colour")
    }
}

enum ColorPanelTarget {
    case annotation, background
}

/// The shared NSColorPanel edits whichever editor is in front, and only the target that editor last opened it for.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()

    func open(initial: RGBAColor, target: ColorPanelTarget, for model: EditorModel) {
        model.colorPanelTarget = target
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = NSColor(cgColor: initial.cgColor) ?? .systemRed
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.orderFront(nil)
    }

    func disconnect() {
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let model = EditorWindowController.frontmostModel, let target = model.colorPanelTarget,
              let color = sender.color.usingColorSpace(.sRGB) else { return }
        let picked = RGBAColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        switch target {
        case .annotation: model.setColor(picked, coalescing: true)
        case .background: model.setBackgroundColor(picked)
        }
    }
}

// MARK: Drag out

private struct DragHandle: NSViewRepresentable {
    let fileForDragging: () -> URL?

    func makeNSView(context: Context) -> DragHandleView {
        DragHandleView(fileForDragging: fileForDragging)
    }

    func updateNSView(_ nsView: DragHandleView, context: Context) {
        nsView.fileForDragging = fileForDragging
    }
}

final class DragHandleView: NSView, NSDraggingSource {
    var fileForDragging: () -> URL?
    private var isHovering = false { didSet { needsDisplay = true } }

    init(fileForDragging: @escaping () -> URL?) {
        self.fileForDragging = fileForDragging
        super.init(frame: .zero)
        setAccessibilityLabel("Drag image")
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        NSColor.labelColor.withAlphaComponent(isHovering ? 0.1 : 0.05).setFill()
        path.fill()
        let border = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        border.setLineDash([3, 2], count: 2, phase: 0)
        NSColor.secondaryLabelColor.withAlphaComponent(0.5).setStroke()
        border.stroke()

        let symbol = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(hierarchicalColor: .labelColor)))
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor]
        let title = "Drag" as NSString
        let titleSize = title.size(withAttributes: attributes)
        let iconSize = symbol?.size ?? .zero
        let total = iconSize.width + 6 + titleSize.width
        var x = bounds.midX - total / 2
        if let symbol {
            symbol.draw(in: NSRect(x: x, y: bounds.midY - iconSize.height / 2, width: iconSize.width, height: iconSize.height))
            x += iconSize.width + 6
        }
        title.draw(at: NSPoint(x: x, y: bounds.midY - titleSize.height / 2), withAttributes: attributes)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = fileForDragging() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(contentsOf: url)
        let size = preview.map { fit($0.size, in: NSSize(width: 160, height: 120)) } ?? bounds.size
        let location = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: location.x - size.width / 2, y: location.y - size.height / 2, width: size.width, height: size.height), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    private func fit(_ size: NSSize, in box: NSSize) -> NSSize {
        guard size.width > 0, size.height > 0 else { return box }
        let factor = min(box.width / size.width, box.height / size.height, 1)
        return NSSize(width: size.width * factor, height: size.height * factor)
    }
}
