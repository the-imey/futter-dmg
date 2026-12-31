import AppKit
import QuartzCore

final class OverlayView: NSView {
    private let blurView = NSVisualEffectView()
    private let glassView = OverlayGlassView()
    private let waveformView = OverlayWaveformView()
    private let textSurface = OverlayTextSurface()
    private let noticeField = NSTextField(labelWithString: "")
    private let copiedView = NSImageView()

    private var currentMode: OverlayMode = .idle
    private var currentWords: [DisplayWord] = []
    private var currentNotice: String?
    private var currentFont: NSFont = OverlayMetrics.liveFont(languageCode: "en")
    private var currentIsRTL = false
    private var cornerRadius: CGFloat = OverlayMetrics.baseHeight / 2
    private var animationTimer: Timer?
    private var animationTime: TimeInterval = CACurrentMediaTime()
    private var isOverlayVisible = false

    var level: Double = 0 {
        didSet {
            guard animationTimer == nil else { return }
            let activeMode = currentMode == .listening || currentMode == .processing
            waveformView.level = activeMode ? level : 0
            waveformView.needsDisplay = true
            glassView.level = level
            glassView.needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animationTimer?.invalidate()
    }

    private func setupViews() {
        blurView.material = .underWindowBackground
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.isEmphasized = true
        blurView.wantsLayer = true
        blurView.layer?.masksToBounds = true
        addSubview(blurView)

        glassView.wantsLayer = true
        addSubview(glassView)

        waveformView.wantsLayer = true
        addSubview(waveformView)

        textSurface.wantsLayer = true
        textSurface.isHidden = true
        addSubview(textSurface)

        noticeField.isHidden = true
        noticeField.isEditable = false
        noticeField.isSelectable = false
        noticeField.isBezeled = false
        noticeField.drawsBackground = false
        noticeField.isBordered = false
        noticeField.lineBreakMode = .byWordWrapping
        noticeField.maximumNumberOfLines = 4
        noticeField.alignment = .center
        noticeField.cell?.wraps = true
        noticeField.cell?.isScrollable = false
        noticeField.wantsLayer = true
        addSubview(noticeField)

        copiedView.imageScaling = .scaleProportionallyUpOrDown
        copiedView.isHidden = true
        addSubview(copiedView)

        waveformView.isHidden = true
    }

    func setOverlayVisible(_ visible: Bool) {
        isOverlayVisible = visible
        updateTimer()
    }

    func apply(snapshot: OverlaySnapshot) {
        currentMode = snapshot.mode
        currentNotice = snapshot.notice
        currentFont = OverlayMetrics.liveFont(languageCode: snapshot.languageCode)
        currentIsRTL = snapshot.isRTL
        glassView.mode = snapshot.mode

        let desiredWords = snapshot.mode == .listening
            ? OverlayMetrics.fittingWords(snapshot.words, languageCode: snapshot.languageCode)
            : []
        currentWords = desiredWords
        let text = OverlayTextLayoutEngine.joined(desiredWords)

        if snapshot.mode == .idle, let notice = snapshot.notice, !notice.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byWordWrapping
            noticeField.attributedStringValue = NSAttributedString(
                string: notice,
                attributes: [
                    .font: OverlayMetrics.noticeFont(),
                    .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 0.82),
                    .paragraphStyle: paragraph
                ]
            )
            noticeField.isHidden = false
        } else {
            noticeField.isHidden = true
        }

        if snapshot.mode == .copied {
            copiedView.image = PixelIconPath.nsImage(
                "check",
                size: OverlayMetrics.copiedIconSize,
                color: NSColor(srgbRed: 0.40, green: 0.61, blue: 0.49, alpha: 1.0)
            )
            copiedView.isHidden = false
        } else {
            copiedView.isHidden = true
        }

        let waveformActive = snapshot.mode == .listening || snapshot.mode == .processing
        waveformView.active = waveformActive
        waveformView.level = snapshot.mode == .processing ? 0.35 : level
        glassView.level = level
        glassView.time = animationTime
        glassView.needsDisplay = true
        updateTimer()
        needsLayout = true
        layoutSubtreeIfNeeded()
        textSurface.setText(
            text,
            font: currentFont,
            isRTL: currentIsRTL,
            animated: snapshot.mode == .listening && isOverlayVisible
        )
    }

    override func layout() {
        super.layout()
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        cornerRadius = computedCornerRadius(for: bounds.size)
        blurView.frame = bounds
        blurView.layer?.cornerRadius = cornerRadius
        blurView.layer?.masksToBounds = true
        glassView.frame = bounds
        glassView.cornerRadius = cornerRadius
        glassView.needsDisplay = true

        let showCopied = currentMode == .copied
        let showNotice = currentMode == .idle && (currentNotice?.isEmpty == false)
        let showWords = currentMode == .listening && !currentWords.isEmpty
        let showWaveform = !showCopied && !showNotice && !showWords

        copiedView.isHidden = !showCopied
        noticeField.isHidden = !showNotice
        textSurface.isHidden = !showWords
        waveformView.isHidden = !showWaveform

        if showCopied {
            let iconSize = OverlayMetrics.copiedIconSize
            copiedView.frame = centeredRect(size: CGSize(width: iconSize, height: iconSize), in: bounds)
        }

        if showNotice, let notice = currentNotice, !notice.isEmpty {
            let textWidth = max(1, bounds.width - OverlayMetrics.noticeHorizontalPadding)
            let measuredHeight = OverlayMetrics.noticeTextHeight(notice, width: textWidth)
            let textHeight = min(max(1, bounds.height - 2), measuredHeight)
            noticeField.frame = CGRect(
                x: (bounds.width - textWidth) / 2,
                y: (bounds.height - textHeight) / 2,
                width: textWidth,
                height: textHeight
            )
        }

        if showWords {
            let waveSize = OverlayMetrics.smallWaveSize
            let gap = OverlayMetrics.contentSpacing
            let outer = OverlayMetrics.horizontalPadding / 2
            let textAreaWidth = OverlayMetrics.textAreaWidth(forCapsuleWidth: bounds.width)
            let textAreaX: CGFloat
            let waveX: CGFloat
            if currentIsRTL {
                textAreaX = outer
                waveX = bounds.width - outer - waveSize
            } else {
                textAreaX = outer + waveSize + gap
                waveX = outer
            }
            waveformView.frame = CGRect(
                x: waveX,
                y: (bounds.height - waveSize) / 2,
                width: waveSize,
                height: waveSize
            )
            let text = OverlayTextLayoutEngine.joined(currentWords)
            let measured = OverlayTextLayoutEngine.measure(
                text: text,
                font: currentFont,
                isRTL: currentIsRTL,
                maxWidth: textAreaWidth
            )
            let availableHeight = max(1, bounds.height - OverlayMetrics.verticalPadding)
            let textHeight = min(max(1, ceil(measured.height)), availableHeight)
            textSurface.frame = CGRect(
                x: textAreaX,
                y: (bounds.height - textHeight) / 2,
                width: max(1, textAreaWidth),
                height: textHeight
            )
        } else if showWaveform {
            let size = OverlayMetrics.largeWaveSize
            waveformView.frame = centeredRect(size: CGSize(width: size, height: size), in: bounds)
        }

        waveformView.time = animationTime
        waveformView.level = currentMode == .processing ? 0.35 : (currentMode == .listening ? level : 0)
        waveformView.needsDisplay = true
        glassView.time = animationTime
        glassView.level = level
        glassView.needsDisplay = true
    }

    private func computedCornerRadius(for size: CGSize) -> CGFloat {
        if currentMode == .copied || currentMode == .processing || size.width <= OverlayMetrics.baseHeight * 1.16 {
            return size.height / 2
        }
        return min(48 * OverlayMetrics.scale, size.height / 2)
    }

    private func centeredRect(size: CGSize, in bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func updateTimer() {
        let shouldAnimate = isOverlayVisible && (currentMode == .listening || currentMode == .processing)
        if shouldAnimate {
            if animationTimer == nil {
                animationTime = CACurrentMediaTime()
                let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.animationTime = CACurrentMediaTime()
                    self.waveformView.time = self.animationTime
                    self.waveformView.level = self.currentMode == .processing ? 0.35 : self.level
                    self.waveformView.needsDisplay = true
                    self.glassView.time = self.animationTime
                    self.glassView.level = self.level
                    self.glassView.needsDisplay = true
                }
                RunLoop.main.add(timer, forMode: .common)
                animationTimer = timer
            }
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
            animationTime = CACurrentMediaTime()
            waveformView.time = animationTime
            waveformView.level = currentMode == .processing ? 0.35 : (currentMode == .listening ? level : 0)
            waveformView.needsDisplay = true
            glassView.time = animationTime
            glassView.level = level
            glassView.needsDisplay = true
        }
    }
}

// MARK: - Glass surface

private final class OverlayGlassView: NSView {
    var mode: OverlayMode = .idle
    var level: Double = 0
    var time: TimeInterval = 0
    var cornerRadius: CGFloat = OverlayMetrics.baseHeight / 2

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(cornerRadius, min(bounds.width, bounds.height) / 2)
        let shape = CGPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: max(0, radius - 0.5),
            cornerHeight: max(0, radius - 0.5),
            transform: nil
        )
        context.addPath(shape)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.70))
        context.fillPath()

        context.addPath(shape)
        context.setLineWidth(1.0)
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.14))
        context.strokePath()
    }
}

// MARK: - Waveform

private final class OverlayWaveformView: NSView {
    var level: Double = 0
    var active = false
    var time: TimeInterval = 0

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return }
        let pulse: CGFloat = active ? 1.0 + 0.12 * CGFloat(min(1, max(0, level))) : 1.0
        let drawSide = side * pulse
        let rect = CGRect(
            x: bounds.midX - drawSide / 2,
            y: bounds.midY - drawSide / 2,
            width: drawSide,
            height: drawSide
        )
        guard let path = PixelIconPath.cgPath("audio-waveform", in: rect) else { return }
        context.addPath(path)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.92))
        context.fillPath()
    }
}
