import AppKit
import Recording
import SwiftUI

/// Colour, shape, size and motion of the click marks, with a preview drawn by the same code as the recording.
struct ClickHighlightOptions: View {
    @Binding var style: ClickHighlightStyle

    var body: some View {
        LabeledContent("Click color") {
            HStack(spacing: Design.Space.xxs) {
                ForEach(ClickHighlightStyle.Tint.allCases, id: \.self) { tint in
                    TintSwatch(tint: tint, isSelected: style.tint == tint) { style.tint = tint }
                }
            }
        }
        LabeledContent("Click style") {
            HStack(spacing: 10) {
                Picker("Shape", selection: $style.shape) {
                    Image(systemName: "circle").accessibilityLabel("Ring").help("Ring").tag(ClickHighlightStyle.Shape.ring)
                    Image(systemName: "circle.fill").accessibilityLabel("Filled").help("Filled").tag(ClickHighlightStyle.Shape.filled)
                }
                Picker("Size", selection: $style.size) {
                    Text("S").accessibilityLabel("Small").tag(ClickHighlightStyle.Size.small)
                    Text("M").accessibilityLabel("Medium").tag(ClickHighlightStyle.Size.medium)
                    Text("L").accessibilityLabel("Large").tag(ClickHighlightStyle.Size.large)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        Toggle(isOn: $style.animated) {
            Text("Animate clicks")
            Text(style.animated ? "Each click grows and fades." : "The mark stays while the button is held.")
        }
        LabeledContent("Preview") {
            ClickHighlightPreview(style: style)
                .frame(width: 180, height: 96)
                .accessibilityLabel("Preview of a highlighted click")
        }
    }
}

private struct TintSwatch: View {
    let tint: ClickHighlightStyle.Tint
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(nsColor: ClickHighlightMark.color(for: ClickHighlightStyle(tint: tint))))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .frame(width: 16, height: 16)
                .scaleEffect(isHovering && !isSelected ? 1.1 : 1)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.12), value: isHovering)
                .animation(.easeOut(duration: 0.12), value: isSelected)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(tint.name)
        .accessibilityLabel(tint.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ClickHighlightPreview: NSViewRepresentable {
    let style: ClickHighlightStyle

    func makeNSView(context: Context) -> ClickHighlightPreviewView {
        ClickHighlightPreviewView()
    }

    func updateNSView(_ view: ClickHighlightPreviewView, context: Context) {
        view.style = style
    }
}

/// A small desktop with the pointer in the middle, clicking about once a second.
final class ClickHighlightPreviewView: NSView {
    #if DEBUG
    /// Shows one mark that stays, so a screenshot always catches it.
    static var debugHold = false
    #endif

    var style = ClickHighlightStyle.standard {
        didSet { if style != oldValue { restart() } }
    }

    private let backdrop = CAGradientLayer()
    private let marks = CALayer()
    private let pointer = CALayer()
    private var timer: Timer?
    private static let interval: TimeInterval = 1.4
    private static let pressLength: TimeInterval = 0.5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let layer else { return }
        layer.cornerRadius = Design.Radius.sm
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 0.5
        backdrop.startPoint = CGPoint(x: 0, y: 1)
        backdrop.endPoint = CGPoint(x: 1, y: 0)
        layer.addSublayer(backdrop)
        layer.addSublayer(marks)
        let arrow = NSCursor.arrow
        pointer.contents = arrow.image
        layer.addSublayer(pointer)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        marks.frame = bounds
        let arrow = NSCursor.arrow
        let size = arrow.image.size
        // The hot spot is measured from the image's top left; the click lands under it.
        pointer.frame = CGRect(x: bounds.midX - arrow.hotSpot.x, y: bounds.midY - (size.height - arrow.hotSpot.y), width: size.width, height: size.height)
        pointer.contentsScale = window?.backingScaleFactor ?? 2
        marks.contentsScale = pointer.contentsScale
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            timer?.invalidate()
            timer = nil
        } else {
            restart()
        }
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        backdrop.colors = dark
            ? [NSColor(srgbRed: 0.2, green: 0.23, blue: 0.3, alpha: 1).cgColor, NSColor(srgbRed: 0.12, green: 0.14, blue: 0.19, alpha: 1).cgColor]
            : [NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1).cgColor, NSColor(srgbRed: 0.83, green: 0.87, blue: 0.93, alpha: 1).cgColor]
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    private func restart() {
        timer?.invalidate()
        timer = nil
        marks.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard window != nil else { return }
        layoutSubtreeIfNeeded()
        #if DEBUG
        if Self.debugHold {
            var still = style
            still.animated = false
            ClickHighlightMark.add(to: marks, at: CGPoint(x: bounds.midX, y: bounds.midY), style: still)
            return
        }
        #endif
        click()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.click() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func click() {
        guard let held = ClickHighlightMark.add(to: marks, at: CGPoint(x: bounds.midX, y: bounds.midY), style: style) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.pressLength))
            ClickHighlightMark.release(held)
        }
    }
}
