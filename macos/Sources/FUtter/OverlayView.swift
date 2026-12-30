import AppKit
import QuartzCore

final class OverlayView: NSView {
    private let blurView = NSVisualEffectView()
    private let glassView = OverlayGlassView()
    private let waveformView = OverlayWaveformView()
    private let noticeField = NSTextField(labelWithString: "")
    private let copiedView = NSImageView()

    private var wordViews: [String: NSTextField] = [:]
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
            waveformView.level = currentMode == .listening ? level : 0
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

        noticeField.isHidden = true
        copiedView.isHidden = true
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
        waveformView.active = snapshot.mode == .listening

        let desiredWords = snapshot.mode == .listening ? snapshot.words : []
        updateWordViews(desiredWords)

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
            let configuration = NSImage.SymbolConfiguration(
                pointSize: OverlayMetrics.copiedIconSize,
                weight: .semibold
            )
            copiedView.image = NSImage(
                systemSymbolName: "checkmark.circle.fill",
                accessibilityDescription: "Copied"
            )?.withSymbolConfiguration(configuration)
            copiedView.contentTintColor = NSColor(srgbRed: 0.40, green: 0.61, blue: 0.49, alpha: 1.0)
            copiedView.isHidden = false
        } else {
            copiedView.isHidden = true
        }

        if snapshot.mode != .listening {
            waveformView.level = 0
        }
        glassView.level = level
        glassView.time = animationTime
        glassView.needsDisplay = true
        updateTimer()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func updateWordViews(_ words: [DisplayWord]) {
        currentWords = words
        let desiredIDs = Set(words.map(\.id))
        let staleIDs = wordViews.keys.filter { !desiredIDs.contains($0) }
        for id in staleIDs {
            wordViews[id]?.removeFromSuperview()
            wordViews.removeValue(forKey: id)
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: currentFont,
            .foregroundColor: NSColor(calibratedWhite: 0.10, alpha: 0.90)
        ]

        for word in words {
            if let existing = wordViews[word.id] {
                existing.attributedStringValue = NSAttributedString(string: word.text, attributes: attributes)
            } else {
                let label = NSTextField(labelWithString: "")
                label.isEditable = false
                label.isSelectable = false
                label.isBezeled = false
                label.drawsBackground = false
                label.isBordered = false
                label.lineBreakMode = .byClipping
                label.maximumNumberOfLines = 1
                label.wantsLayer = true
                label.attributedStringValue = NSAttributedString(string: word.text, attributes: attributes)
                addSubview(label)
                wordViews[word.id] = label
                animateFlipIn(label)
            }
        }
    }

    private func animateFlipIn(_ view: NSTextField) {
        guard let layer = view.layer else { return }
        var from = CATransform3DIdentity
        from.m34 = -1.0 / 500.0
        from = CATransform3DRotate(from, CGFloat(82) * .pi / 180, 1, 0, 0)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1

        let transformAnimation = CABasicAnimation(keyPath: "transform")
        transformAnimation.fromValue = NSValue(caTransform3D: from)
        transformAnimation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        transformAnimation.duration = 0.34
        transformAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(transformAnimation, forKey: "flipIn")

        let opacityAnimation = CABasicAnimation(keyPath: "opacity")
        opacityAnimation.fromValue = 0
        opacityAnimation.toValue = 1
        opacityAnimation.duration = 0.24
        layer.add(opacityAnimation, forKey: "fadeIn")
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
        let showWaveform = !showCopied && !showNotice

        copiedView.isHidden = !showCopied
        noticeField.isHidden = !showNotice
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

            let textLayout = OverlayMetrics.layoutWords(
                currentWords,
                maxTextWidth: textAreaWidth,
                font: currentFont,
                isRTL: currentIsRTL
            )
            let textTop = (bounds.height - textLayout.size.height) / 2
            for placement in textLayout.placements {
                guard let label = wordViews[placement.word.id] else { continue }
                label.frame = CGRect(
                    x: textAreaX + placement.frame.minX,
                    y: bounds.height - textTop - placement.frame.maxY,
                    width: placement.frame.width,
                    height: placement.frame.height
                )
            }
        } else if showWaveform {
            let size = OverlayMetrics.largeWaveSize
            waveformView.frame = centeredRect(size: CGSize(width: size, height: size), in: bounds)
        }

        waveformView.time = animationTime
        waveformView.level = currentMode == .listening ? level : 0
        waveformView.needsDisplay = true
        glassView.time = animationTime
        glassView.level = level
        glassView.needsDisplay = true
    }

    private func computedCornerRadius(for size: CGSize) -> CGFloat {
        if currentMode == .copied || size.width <= OverlayMetrics.baseHeight * 1.16 {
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
        let shouldAnimate = isOverlayVisible && currentMode == .listening
        if shouldAnimate {
            if animationTimer == nil {
                animationTime = CACurrentMediaTime()
                let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.animationTime = CACurrentMediaTime()
                    self.waveformView.time = self.animationTime
                    self.waveformView.level = self.level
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
            waveformView.level = currentMode == .listening ? level : 0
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
        let path = CGPath(
            roundedRect: bounds,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        context.saveGState()
        context.addPath(path)
        context.clip()

        let tintColors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.94),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.78),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.88)
        ] as CFArray
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: tintColors,
            locations: [0, 0.5, 1]
        ) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: bounds.height),
                end: CGPoint(x: bounds.width, y: 0),
                options: []
            )
        }

        context.saveGState()
        context.setBlendMode(.plusLighter)
        let modeFactor: CGFloat = mode == .listening ? 1.0 : 0.65
        let intensity = modeFactor * (0.26 + 0.20 * CGFloat(min(1, max(0, level))))
        let glowRadius = max(bounds.height, 110 * OverlayMetrics.scale) * 0.86
        let firstCenter = CGPoint(
            x: bounds.width * (0.18 + 0.06 * CGFloat(sin(time * 0.85))),
            y: bounds.height * (0.18 + 0.12 * CGFloat(cos(time * 0.70)))
        )
        let secondCenter = CGPoint(
            x: bounds.width * (0.82 + 0.05 * CGFloat(cos(time * 0.62))),
            y: bounds.height * (0.88 + 0.08 * CGFloat(sin(time * 0.76)))
        )
        let glowColors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: intensity),
            CGColor(red: 1, green: 1, blue: 1, alpha: intensity * 0.28),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0)
        ] as CFArray
        if let radial = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: glowColors,
            locations: [0, 0.45, 1]
        ) {
            context.drawRadialGradient(
                radial,
                startCenter: firstCenter,
                startRadius: 0,
                endCenter: firstCenter,
                endRadius: glowRadius,
                options: []
            )
            context.drawRadialGradient(
                radial,
                startCenter: secondCenter,
                startRadius: 0,
                endCenter: secondCenter,
                endRadius: glowRadius * 0.8,
                options: []
            )
        }
        context.restoreGState()
        context.restoreGState()

        let rimInset: CGFloat = 0.5
        let rimRect = bounds.insetBy(dx: rimInset, dy: rimInset)
        let rimRadius = max(0, radius - rimInset)
        let rimPath = CGPath(
            roundedRect: rimRect,
            cornerWidth: rimRadius,
            cornerHeight: rimRadius,
            transform: nil
        )
        context.saveGState()
        context.addPath(rimPath)
        context.setLineWidth(max(0.5, 1.4 * OverlayMetrics.scale))
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
        context.strokePath()
        context.restoreGState()

        let innerInset: CGFloat = 0.8
        let innerRect = bounds.insetBy(dx: innerInset, dy: innerInset)
        let innerRadius = max(0, radius - innerInset)
        let innerPath = CGPath(
            roundedRect: innerRect,
            cornerWidth: innerRadius,
            cornerHeight: innerRadius,
            transform: nil
        )
        context.saveGState()
        context.addPath(innerPath)
        context.setLineWidth(0.6)
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.055))
        context.strokePath()
        context.restoreGState()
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
        let size = min(bounds.width, bounds.height)
        guard size > 0 else { return }
        let bases: [CGFloat] = [0.56, 0.80, 1.0, 0.74, 0.48]
        let barWidth = max(1.1, size * 0.108)
        let spacing = max(0.75, size * 0.105)
        let totalWidth = barWidth * 5 + spacing * 4
        let startX = (bounds.width - totalWidth) / 2

        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.92))
        for index in 0..<5 {
            let base = bases[index]
            let modulation: CGFloat
            if active {
                let wobble = 0.68 + 0.32 * CGFloat(abs(sin(time * 7.5 + Double(index) * 1.37)))
                modulation = base * (0.62 + 0.52 * CGFloat(min(1, max(0, level))) * wobble)
            } else {
                modulation = base
            }
            let height = max(size * 0.16, size * min(1, modulation))
            let rect = CGRect(
                x: startX + CGFloat(index) * (barWidth + spacing),
                y: (bounds.height - height) / 2,
                width: barWidth,
                height: height
            )
            context.addPath(CGPath(
                roundedRect: rect,
                cornerWidth: barWidth / 2,
                cornerHeight: barWidth / 2,
                transform: nil
            ))
            context.fillPath()
        }
    }
}
