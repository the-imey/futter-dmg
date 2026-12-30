import AppKit
import SwiftUI

enum Palette {
    static let ink = Color(white: 0.09)
    static let secondary = Color(white: 0.38)
    static let tertiary = Color(white: 0.55)
    static let hairline = Color.black.opacity(0.10)
    static let panelTint = Color.white.opacity(0.32)
    static let solidPanel = Color(white: 0.95)
    static let controlFill = Color.black.opacity(0.055)
    static let controlHover = Color.black.opacity(0.10)
    static let selectionFill = Color.black.opacity(0.12)
    static let backdrop = Color(red: 0.91, green: 0.918, blue: 0.93)
    static let slate = Color(white: 0.42)
    static let slateDeep = Color(white: 0.15)
    static let progress = Color(white: 0.48)
    static let sage = Color(red: 0.40, green: 0.61, blue: 0.49)
    static let amber = Color(red: 0.80, green: 0.58, blue: 0.29)
    static let error = Color(red: 0.72, green: 0.22, blue: 0.22)
}

enum Theme {
    static let background = Color.white
    static let ink = Palette.ink
    static let secondaryInk = Palette.secondary
    static let tertiaryInk = Palette.tertiary
    static let hairline = Palette.hairline
    static let glassTint = Palette.panelTint
    static let radius: CGFloat = 24
    static let controlRadius: CGFloat = 14
}

struct VibrancyBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
    }
}

struct WindowBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifted = false

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                Palette.backdrop

                orb(Color.white.opacity(0.94), size: max(w, h) * 1.05)
                    .position(x: drifted ? w * 0.22 : w * 0.34, y: drifted ? h * 0.21 : h * 0.31)
                orb(Palette.slate.opacity(0.16), size: max(w, h) * 0.98)
                    .position(x: drifted ? w * 0.79 : w * 0.72, y: drifted ? h * 0.83 : h * 0.68)
                orb(Color(red: 0.95, green: 0.94, blue: 0.92).opacity(0.85), size: max(w, h) * 0.8)
                    .position(x: drifted ? w * 0.58 : w * 0.50, y: drifted ? h * 0.10 : h * 0.04)

                LinearGradient(
                    colors: [
                        Color.white.opacity(0.24),
                        Color.clear,
                        Color.black.opacity(0.05)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4)) { drifted = true }
        }
        .accessibilityHidden(true)
    }

    private func orb(_ color: Color, size: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color, color.opacity(0.45), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            .frame(width: size, height: size)
    }
}

private struct GlassPanelModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let radius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    private var border: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.80), Color.black.opacity(0.07)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(border, lineWidth: 0.8) }
                .shadow(color: .black.opacity(0.10), radius: 24, x: 0, y: 12)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    @ViewBuilder
    private func fallback<V: View>(_ content: V) -> some View {
        content
            .background {
                if reduceTransparency {
                    shape.fill(Palette.solidPanel)
                } else {
                    ZStack {
                        shape.fill(.regularMaterial)
                        shape.fill(Palette.panelTint)
                    }
                }
            }
            .overlay { shape.strokeBorder(border, lineWidth: 0.8) }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.10), radius: 24, x: 0, y: 12)
    }
}

private struct PanelSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let radius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    private var border: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.68), Color.black.opacity(0.065)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    shape.fill(Palette.solidPanel)
                } else {
                    ZStack {
                        shape.fill(.thinMaterial)
                        shape.fill(Palette.panelTint)
                    }
                }
            }
            .overlay { shape.strokeBorder(border, lineWidth: 0.8) }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.09), radius: 22, x: 0, y: 10)
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 28) -> some View {
        modifier(GlassPanelModifier(radius: cornerRadius))
    }

    func panelSurface(cornerRadius: CGFloat = 28) -> some View {
        modifier(PanelSurfaceModifier(radius: cornerRadius))
    }
}

struct GlassPanel<Content: View>: View {
    var padding: CGFloat = 22
    var cornerRadius: CGFloat = Theme.radius
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .glassPanel(cornerRadius: cornerRadius)
    }
}

struct Wordmark: View {
    var size: CGFloat = 24

    var body: some View {
        Text("FUtter")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Palette.ink)
            .tracking(-0.4)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 13.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, compact ? 14 : 19)
            .frame(height: compact ? 34 : 40)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: configuration.isPressed
                                ? [Color(white: 0.10), Color(white: 0.04)]
                                : [Color(white: 0.24), Color(white: 0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.20), radius: 10, x: 0, y: 5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 13.5, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 34 : 38)
            .background(
                Capsule(style: .continuous)
                    .fill(configuration.isPressed ? Palette.controlHover : Palette.controlFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct PlainIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? Palette.controlHover : Color.clear)
            )
    }
}

struct StatusBadge: View {
    let text: String
    let tone: Tone

    enum Tone {
        case neutral, ready, warning, error
    }

    private var colors: (background: Color, foreground: Color) {
        switch tone {
        case .neutral:
            return (Palette.controlFill, Palette.secondary)
        case .ready:
            return (Palette.sage.opacity(0.18), Palette.sage)
        case .warning:
            return (Palette.amber.opacity(0.18), Palette.amber)
        case .error:
            return (Palette.error.opacity(0.14), Palette.error)
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(colors.foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(colors.background))
    }
}

struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.08))
                Capsule()
                    .fill(Palette.progress)
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
                    .animation(.easeInOut(duration: 0.22), value: value)
            }
        }
        .frame(height: 6)
    }
}
