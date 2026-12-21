import AppKit
import SwiftUI

/// Pellicle's shared look. Surfaces read sizes, radii, type, materials, handles and icon buttons from here
/// instead of picking their own numbers. All values are points. Size labels follow the units rule in
/// `Dimensions` (PellicleKit Utilities): files in pixels, live screen area in points.
enum Design {
    /// The 4pt grid. Nothing in the chrome uses a gap off this list.
    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 6
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    enum ControlHeight {
        /// Badges, info pills, the loupe readout, inspector fields.
        static let mini: CGFloat = 24
        /// Corner buttons, HUD buttons, chips, History hover actions.
        static let small: CGFloat = 28
        /// Buttons inside 44pt floating bars, editor tool buttons.
        static let regular: CGFloat = 32
    }

    /// Floating bars: a 6pt inner inset, 4pt between items in a group, 12pt between groups with a 16pt divider.
    enum Bar {
        /// Recording setup and controls, the editor toolbar.
        static let floatingHeight: CGFloat = 44
        /// Pin bar, selection hint pill.
        static let compactHeight: CGFloat = 36
        static let inset: CGFloat = 6
        static let itemSpacing: CGFloat = 4
        static let groupSpacing: CGFloat = 12
        static let dividerHeight: CGFloat = 16
    }

    /// Five radii plus the window radius. Nested shapes stay concentric: outer = inner + inset.
    enum Radius {
        /// Keycaps, swatch squares, tiny tags.
        static let xs: CGFloat = 4
        /// Buttons, fields, chips, thumbnails inside cards, the video player.
        static let sm: CGFloat = 8
        /// Quick Access card, popover panels, History tiles, selection adjust bar, pin bar.
        static let md: CGFloat = 12
        /// 44pt floating bars: the 6pt inset plus an 8pt button.
        static let lg: CGFloat = 14
        /// Window highlight and cut-out in the selection overlay.
        static let window: CGFloat = 16

        /// Pills, badges, toasts.
        static func capsule(height: CGFloat) -> CGFloat { height / 2 }
    }

    struct TextStyle {
        enum Weight {
            case regular, medium, semibold

            var appKit: NSFont.Weight {
                switch self {
                case .regular: .regular
                case .medium: .medium
                case .semibold: .semibold
                }
            }

            var swiftUI: Font.Weight {
                switch self {
                case .regular: .regular
                case .medium: .medium
                case .semibold: .semibold
                }
            }
        }

        let size: CGFloat
        let weight: Weight
        var monospacedDigits = false

        var nsFont: NSFont {
            monospacedDigits
                ? .monospacedDigitSystemFont(ofSize: size, weight: weight.appKit)
                : .systemFont(ofSize: size, weight: weight.appKit)
        }

        var font: Font {
            let font = Font.system(size: size, weight: weight.swiftUI)
            return monospacedDigits ? font.monospacedDigit() : font
        }
    }

    /// Type for the floating chrome. Settings and History are plain SwiftUI windows and keep the system text styles.
    enum Typography {
        /// Badges, readouts, slider values, sizes.
        static let caption = TextStyle(size: 11, weight: .medium, monospacedDigits: true)
        /// Names under the glyphs in the All-In-One bar.
        static let micro = TextStyle(size: 10, weight: .medium)
        /// Secondary labels, hint text.
        static let label = TextStyle(size: 12, weight: .regular)
        /// Chip titles and labels that sit next to an icon.
        static let labelEmphasis = TextStyle(size: 12, weight: .medium)
        /// Primary text in panels, bar text, menu-like rows.
        static let body = TextStyle(size: 13, weight: .regular)
        /// Panel titles, the timer, primary button titles.
        static let emphasis = TextStyle(size: 13, weight: .semibold)
        /// Onboarding, About, permission.
        static var title: TextStyle {
            TextStyle(size: NSFont.preferredFont(forTextStyle: .title1).pointSize, weight: .semibold)
        }
    }

    /// The chosen option in a group of options: a raised knob on a recessed track. Toggles use the icon
    /// button's on fill, colour picks an accent ring and the active tool an accent fill.
    enum Segment {
        static let trackAlpha: CGFloat = 0.07
        static let inset: CGFloat = 2
        static let knobRadius = Radius.sm - inset
        static let shadow = Shadow(y: 0.5, blur: 1, opacity: 0.12)
        /// Options that aren't chosen stay near full contrast, a step under the chosen one.
        static let idleAlpha: CGFloat = 0.78

        /// White in light, white at 0.18 in dark.
        static var fill: NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.18) : .white
            }
        }
    }

    /// One glyph per action across Quick Access, pin, History and the editor.
    enum Symbol {
        static let copy = "doc.on.doc"
        static let save = "square.and.arrow.down"
        static let annotate = "pencil.tip.crop.circle"
        static let pin = "pin"
        static let close = "xmark"
        static let ocr = "text.viewfinder"
        static let editVideo = "film"
        static let reveal = "folder"
        static let delete = "trash"
        static let share = "square.and.arrow.up"
        static let upload = "icloud.and.arrow.up"
        static let link = "link"
    }

    /// A drop shadow given as a design-tool spec: offset down by `y`, blurred by `blur`.
    struct Shadow {
        let y: CGFloat
        let blur: CGFloat
        let opacity: Float

        /// Layer shadow radius is half the design blur, the same mapping SwiftUI's `radius` uses.
        /// The offset is negative because AppKit layers aren't flipped, so down is -y.
        func apply(to layer: CALayer) {
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = opacity
            layer.shadowRadius = blur / 2
            layer.shadowOffset = CGSize(width: 0, height: -y)
        }

        /// For drawing with NSBezierPath. NSShadow offsets ignore the view's flip, so down is -y here too.
        var nsShadow: NSShadow {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(CGFloat(opacity))
            shadow.shadowBlurRadius = blur
            shadow.shadowOffset = NSSize(width: 0, height: -y)
            return shadow
        }

        var color: Color { .black.opacity(Double(opacity)) }
        var radius: CGFloat { blur / 2 }
    }

    /// The one material for chrome that floats over arbitrary content: Quick Access card, recording bars,
    /// pin bar, countdown, toasts, selection bars, loupe readout, scroll HUD.
    enum Floating {
        static let material: NSVisualEffectView.Material = .popover
        static let blending: NSVisualEffectView.BlendingMode = .behindWindow
        static let hairlineWidth: CGFloat = 0.5
        static let ambientShadow = Shadow(y: 8, blur: 24, opacity: 0.18)
        static let contactShadow = Shadow(y: 1, blur: 2, opacity: 0.12)
        static let shadows = [ambientShadow, contactShadow]
        /// Room to leave around a surface inside its window so the ambient shadow isn't clipped.
        static let shadowOutset: CGFloat = ambientShadow.y + ambientShadow.blur

        static func hairlineColor(for appearance: NSAppearance) -> NSColor {
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)
        }

        /// Gives a bare effect view the floating material, radius and hairline. The hairline colour is read
        /// once, so a view styled this way has to call `updateHairline` when its appearance changes;
        /// `FloatingSurface` does that and also draws the shadow pair.
        static func style(_ view: NSVisualEffectView, cornerRadius: CGFloat) {
            view.material = material
            view.blendingMode = blending
            view.state = .active
            view.wantsLayer = true
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            view.layer?.borderWidth = hairlineWidth
            updateHairline(view)
        }

        static func updateHairline(_ view: NSView) {
            view.layer?.borderColor = hairlineColor(for: view.effectiveAppearance).cgColor
        }
    }

    /// The hairline around a capture shown on its own, in a Quick Access card or a pin. It separates a light
    /// capture from a light desktop and a dark one from a dark desktop, one device pixel wide.
    enum CaptureEdge {
        static func color(for appearance: NSAppearance) -> NSColor {
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark ? NSColor.white.withAlphaComponent(0.2) : NSColor.black.withAlphaComponent(0.16)
        }

        static func width(backingScale: CGFloat) -> CGFloat { 1 / backingScale }
    }

    /// Icon buttons in the chrome: an 8pt rounded fill on hover and press, and a fill for the on state of a
    /// toggle so it never reads by colour alone. Fills are `labelColor` at these alphas.
    enum IconButton {
        enum Size {
            case mini, small, regular

            var height: CGFloat {
                switch self {
                case .mini: ControlHeight.mini
                case .small: ControlHeight.small
                case .regular: ControlHeight.regular
                }
            }

            var symbolPointSize: CGFloat {
                switch self {
                case .mini: 11
                case .small: 13
                case .regular: 15
                }
            }

            var symbolWeight: TextStyle.Weight {
                self == .mini ? .semibold : .medium
            }

            var symbolConfiguration: NSImage.SymbolConfiguration {
                NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: symbolWeight.appKit)
            }

            var symbolFont: Font { .system(size: symbolPointSize, weight: symbolWeight.swiftUI) }
        }

        static let cornerRadius = Radius.sm
        static let hoverAlpha: CGFloat = 0.08
        static let onAlpha: CGFloat = 0.12
        static let pressedAlpha: CGFloat = 0.16

        static func fillAlpha(hovered: Bool, pressed: Bool, on: Bool = false) -> CGFloat {
            if pressed { return pressedAlpha }
            if on { return hovered ? pressedAlpha : onAlpha }
            return hovered ? hoverAlpha : 0
        }
    }

    /// One handle for editor selection, crop and the selection overlay: an 8pt white dot with a 1.5pt
    /// accent ring and a small shadow, hit-tested over 12pt.
    enum Handle {
        static let diameter: CGFloat = 8
        static let ringWidth: CGFloat = 1.5
        static let hitSize: CGFloat = 12
        static let shadow = Shadow(y: 0.5, blur: 1, opacity: 0.3)

        static func rect(at center: CGPoint) -> CGRect {
            CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        }

        static func hitRect(at center: CGPoint) -> CGRect {
            CGRect(x: center.x - hitSize / 2, y: center.y - hitSize / 2, width: hitSize, height: hitSize)
        }

        /// Draws into the current graphics context.
        static func draw(at center: CGPoint, accent: NSColor = .controlAccentColor) {
            let rect = rect(at: center)
            NSGraphicsContext.saveGraphicsState()
            shadow.nsShadow.set()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect).fill()
            NSGraphicsContext.restoreGraphicsState()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: ringWidth / 2, dy: ringWidth / 2))
            ring.lineWidth = ringWidth
            accent.setStroke()
            ring.stroke()
        }
    }
}

/// Timing shared by every surface. Under Reduce Motion, movement collapses to a fade.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Hover fills and fades, ease-out.
    static let hover: TimeInterval = 0.15
    /// Layout changes.
    static let layout: TimeInterval = 0.2
    /// Panels and cards arriving, on the existing slide curve.
    static let entrance: TimeInterval = 0.28
}

/// A floating surface: the shared material, radius and hairline, with the ambient and contact shadows drawn
/// as layers so they match on every surface. Leave `Design.Floating.shadowOutset` around it inside its window
/// and turn the window's own shadow off.
class FloatingSurface: NSView {
    let content = NSVisualEffectView()
    var cornerRadius: CGFloat {
        didSet { needsLayout = true }
    }

    let shadowLayers = Design.Floating.shadows.map { _ in CALayer() }

    init(cornerRadius: CGFloat = Design.Radius.md) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        for (layer, shadow) in zip(shadowLayers, Design.Floating.shadows) {
            shadow.apply(to: layer)
            self.layer?.addSublayer(layer)
        }
        Design.Floating.style(content, cornerRadius: cornerRadius)
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = bounds
        content.layer?.cornerRadius = cornerRadius
        let path = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        for layer in shadowLayers {
            layer.frame = bounds
            layer.shadowPath = path
        }
        CATransaction.commit()
        Design.Floating.updateHairline(content)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        Design.Floating.updateHairline(content)
    }
}

/// SwiftUI counterpart of the chrome's icon buttons. Pass `isOn` only for toggles.
struct IconButtonStyle: ButtonStyle {
    var size: Design.IconButton.Size = .regular
    var isOn: Bool?

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, size: size, isOn: isOn)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: Design.IconButton.Size
    let isOn: Bool?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let alpha = isEnabled
            ? Design.IconButton.fillAlpha(hovered: isHovered, pressed: configuration.isPressed, on: isOn ?? false)
            : 0
        configuration.label
            .font(size.symbolFont)
            .foregroundStyle(foreground)
            .frame(minWidth: size.height, minHeight: size.height)
            .background(
                RoundedRectangle(cornerRadius: Design.IconButton.cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .labelColor).opacity(alpha))
            )
            .contentShape(RoundedRectangle(cornerRadius: Design.IconButton.cornerRadius, style: .continuous))
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: Motion.hover), value: isHovered)
    }

    private var foreground: Color {
        if !isEnabled { return Color(nsColor: .tertiaryLabelColor) }
        if isOn == false { return Color(nsColor: .secondaryLabelColor) }
        return Color(nsColor: .labelColor)
    }
}
