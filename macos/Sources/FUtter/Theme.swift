import AppKit
import SwiftUI

enum Theme {
    static let background = Color.white
    static let ink = Color.black
    static let secondaryInk = Color.black.opacity(0.58)
    static let tertiaryInk = Color.black.opacity(0.38)
    static let hairline = Color.black.opacity(0.08)
    static let glassTint = Color.white.opacity(0.74)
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
    var body: some View {
        ZStack {
            VibrancyBackground(material: .underWindowBackground, blendingMode: .behindWindow)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.88),
                    Color.white.opacity(0.70),
                    Color.white.opacity(0.82)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // A quiet white-on-white highlight keeps the glass from looking flat.
            RadialGradient(
                colors: [Color.white.opacity(0.72), Color.clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassPanel<Content: View>: View {
    var padding: CGFloat = 22
    var cornerRadius: CGFloat = Theme.radius
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                ZStack {
                    VibrancyBackground(material: .popover, blendingMode: .behindWindow)
                    Color.white.opacity(0.62)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), Color.black.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.07), radius: 18, x: 0, y: 8)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.white)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 8 : 11)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(configuration.isPressed ? 0.72 : 0.92))
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.black.opacity(0.86))
            .padding(.horizontal, compact ? 12 : 18)
            .padding(.vertical, compact ? 8 : 10)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.55 : 0.78))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.black.opacity(0.10), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PlainIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.black.opacity(configuration.isPressed ? 0.45 : 0.68))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(configuration.isPressed ? 0.06 : 0.035))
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
        case .neutral: return (Color.black.opacity(0.06), Color.black.opacity(0.62))
        case .ready: return (Color.black.opacity(0.90), Color.white)
        case .warning: return (Color.black.opacity(0.09), Color.black.opacity(0.72))
        case .error: return (Color(red: 0.45, green: 0.08, blue: 0.08).opacity(0.12), Color(red: 0.45, green: 0.08, blue: 0.08))
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(colors.foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(colors.background))
    }
}

struct BrandMark: View {
    var size: CGFloat = 38

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.06), lineWidth: 0.8)
            )
    }
}

struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.08))
                Capsule()
                    .fill(Color.black.opacity(0.88))
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
                    .animation(.easeInOut(duration: 0.22), value: value)
            }
        }
        .frame(height: 6)
    }
}
