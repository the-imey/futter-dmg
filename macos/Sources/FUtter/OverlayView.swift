import AppKit
import SwiftUI

struct OverlayView: View {
    @ObservedObject var model: AppModel

    private var cornerRadius: CGFloat {
        if model.overlayMode == .copied || model.capsuleWidth <= 140 {
            return model.capsuleHeight / 2
        }
        return min(48, model.capsuleHeight / 2)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if model.overlayVisible {
                capsule
                    .frame(width: model.capsuleWidth, height: model.capsuleHeight)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.84).combined(with: .opacity),
                        removal: .scale(scale: 0.90).combined(with: .opacity)
                    ))
            }
        }
        .frame(
            width: OverlayController.panelSize.width,
            height: OverlayController.panelSize.height,
            alignment: .bottom
        )
        .animation(.spring(response: 0.44, dampingFraction: 0.82), value: model.capsuleWidth)
        .animation(.spring(response: 0.44, dampingFraction: 0.82), value: model.capsuleHeight)
        .animation(.easeInOut(duration: 0.22), value: model.overlayVisible)
        .allowsHitTesting(false)
    }

    private var capsule: some View {
        ZStack {
            GlassSurface(cornerRadius: cornerRadius, mode: model.overlayMode, level: model.audioLevel)

            content
                .padding(.horizontal, model.liveWords.isEmpty ? 18 : 32)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.95),
                            Color.white.opacity(0.35),
                            Color.black.opacity(0.10)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.4
                )
        )
        .shadow(color: Color.black.opacity(0.16), radius: 28, x: 0, y: 12)
        .shadow(color: Color.white.opacity(0.60), radius: 1.5, x: 0, y: -1)
    }

    @ViewBuilder
    private var content: some View {
        switch model.overlayMode {
        case .copied:
            VStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 33, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.90))
                Text("Copied")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.58))
            }

        case .listening:
            if model.liveWords.isEmpty {
                WaveformBars(level: model.audioLevel, active: true, size: 58)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    if model.overlayIsRTL {
                        textArea
                        WaveformBars(level: model.audioLevel, active: true, size: 32)
                    } else {
                        WaveformBars(level: model.audioLevel, active: true, size: 32)
                        textArea
                    }
                }
            }

        case .idle:
            if let notice = model.overlayNotice, !notice.isEmpty {
                Text(notice)
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            } else {
                WaveformBars(level: 0, active: false, size: 58)
            }
        }
    }

    private var textArea: some View {
        let textWidth = max(70, model.capsuleWidth - 128)
        let font: Font = model.overlayIsRTL
            ? FontRegistry.persianFont(size: 27)
            : .system(size: 27, weight: .semibold, design: .rounded)
        return FlipWordsFlow(
            words: model.liveWords,
            maxWidth: textWidth,
            isRTL: model.overlayIsRTL,
            font: font
        )
        .frame(width: textWidth, alignment: model.overlayIsRTL ? .trailing : .leading)
    }
}

// MARK: - Glass material

private struct NativeBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
    }
}

private struct GlassSurface: View {
    let cornerRadius: CGFloat
    let mode: OverlayMode
    let level: Double

    var body: some View {
        ZStack {
            NativeBlurView(material: .underWindowBackground, blendingMode: .behindWindow)

            LinearGradient(
                colors: [
                    Color.white.opacity(0.94),
                    Color.white.opacity(0.78),
                    Color.white.opacity(0.88)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: mode != .listening)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    let intensity = 0.26 + 0.20 * min(1, max(0, level))
                    let radius = max(size.height, 110) * 0.86
                    let first = CGPoint(
                        x: size.width * (0.18 + 0.06 * sin(time * 0.85)),
                        y: size.height * (0.18 + 0.12 * cos(time * 0.70))
                    )
                    let second = CGPoint(
                        x: size.width * (0.82 + 0.05 * cos(time * 0.62)),
                        y: size.height * (0.88 + 0.08 * sin(time * 0.76))
                    )
                    drawGlow(in: &context, center: first, radius: radius, intensity: intensity)
                    drawGlow(in: &context, center: second, radius: radius * 0.8, intensity: intensity * 0.72)

                    var rim = Path()
                    rim.addRoundedRect(
                        in: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1),
                        cornerSize: CGSize(width: cornerRadius, height: cornerRadius)
                    )
                    context.stroke(
                        rim,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.55)
                            ]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: size.width, y: size.height)
                        ),
                        lineWidth: 1.2
                    )
                }
                .blendMode(.plusLighter)
            }
            .opacity(mode == .listening ? 1 : 0.65)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.black.opacity(0.055), lineWidth: 0.8)
                .padding(0.8)
        }
    }

    private func drawGlow(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, intensity: Double) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let path = Path(ellipseIn: rect)
        let gradient = Gradient(colors: [
            Color.white.opacity(intensity),
            Color.white.opacity(intensity * 0.28),
            Color.white.opacity(0)
        ])
        context.fill(
            path,
            with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
        )
    }
}

// MARK: - Waveform

struct WaveformBars: View {
    let level: Double
    let active: Bool
    let size: CGFloat

    private let bases: [CGFloat] = [0.56, 0.80, 1.0, 0.74, 0.48]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !active)) { timeline in
            HStack(alignment: .center, spacing: size * 0.105) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.92))
                        .frame(
                            width: max(3.5, size * 0.108),
                            height: barHeight(index: index, time: timeline.date.timeIntervalSinceReferenceDate)
                        )
                }
            }
            .frame(width: max(size, size * 1.16), height: size)
        }
    }

    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        let base = bases[index]
        let modulation: CGFloat
        if active {
            let wobble = 0.68 + 0.32 * CGFloat(abs(sin(time * 7.5 + Double(index) * 1.37)))
            modulation = base * (0.62 + 0.52 * CGFloat(min(1, max(0, level))) * wobble)
        } else {
            modulation = base
        }
        return max(size * 0.16, size * min(1, modulation))
    }
}

// MARK: - Flip words and wrapping

private struct JoinWordKey: LayoutValueKey {
    static let defaultValue = false
}

private struct FlipInModifier: ViewModifier {
    let angle: Double
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .rotation3DEffect(
                .degrees(angle),
                axis: (x: 1, y: 0, z: 0),
                anchor: .center,
                perspective: 0.55
            )
    }
}

struct FlipWordsFlow: View {
    let words: [DisplayWord]
    let maxWidth: CGFloat
    let isRTL: Bool
    let font: Font

    var body: some View {
        FlowLayout(spacing: 7, isRTL: isRTL) {
            ForEach(words) { word in
                Text(word.text)
                    .font(font)
                    .foregroundStyle(Color.black.opacity(0.90))
                    .fixedSize()
                    .layoutValue(key: JoinWordKey.self, value: word.join)
                    .transition(.asymmetric(
                        insertion: .modifier(active: FlipInModifier(angle: 82, opacity: 0), identity: FlipInModifier(angle: 0, opacity: 1)),
                        removal: .modifier(active: FlipInModifier(angle: -70, opacity: 0), identity: FlipInModifier(angle: 0, opacity: 1))
                    ))
                    .id(word.id)
            }
        }
        .frame(width: maxWidth, alignment: isRTL ? .trailing : .leading)
        .animation(.spring(response: 0.38, dampingFraction: 0.80), value: words)
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 7
    var isRTL = false

    private struct Item {
        let index: Int
        let size: CGSize
        let gap: CGFloat
    }

    private struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var result: [Row] = []
        var current = Row()
        var x: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let isJoined = subviews[index][JoinWordKey.self]
            let gap: CGFloat = current.items.isEmpty ? 0 : (isJoined ? 0 : spacing)
            if !current.items.isEmpty && x + gap + size.width > maxWidth {
                result.append(current)
                current = Row()
                x = 0
                let newGap: CGFloat = 0
                current.items.append(Item(index: index, size: size, gap: newGap))
                x = size.width
                current.width = x
                current.height = size.height
                continue
            }
            current.items.append(Item(index: index, size: size, gap: gap))
            x += gap + size.width
            current.width = x
            current.height = max(current.height, size.height)
        }
        if !current.items.isEmpty {
            result.append(current)
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let laidOut = rows(for: subviews, maxWidth: maxWidth)
        let height = laidOut.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, laidOut.count - 1))
        let width = laidOut.map(\.width).max() ?? 0
        return CGSize(width: min(maxWidth, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laidOut = rows(for: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in laidOut {
            var x = isRTL ? bounds.maxX - row.width : bounds.minX
            for item in row.items {
                x += item.gap
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width
            }
            y += row.height + spacing
        }
    }
}
