import AppKit
import CoreText
import QuartzCore

enum OverlayTextLayoutEngine {
    static func attributedString(
        _ text: String,
        font: NSFont,
        isRTL: Bool,
        color: NSColor
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = isRTL ? .right : .left
        paragraph.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    static func joined(_ words: [DisplayWord]) -> String {
        var result = ""
        for (index, word) in words.enumerated() {
            if index == 0 {
                result = word.text
            } else if word.join {
                result += word.text
            } else {
                result += " " + word.text
            }
        }
        return result
    }

    static func measure(
        text: String,
        font: NSFont,
        isRTL: Bool,
        maxWidth: CGFloat
    ) -> CGSize {
        guard !text.isEmpty, maxWidth > 0 else { return .zero }
        let attributed = attributedString(text, font: font, isRTL: isRTL, color: .labelColor)
        let line = CTLineCreateWithAttributedString(attributed)
        let singleWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        if singleWidth <= maxWidth {
            return CGSize(width: ceil(singleWidth), height: max(1, lineHeight))
        }
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var fit = CFRange()
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            nil,
            CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            &fit
        )
        return CGSize(width: ceil(min(maxWidth, size.width)), height: ceil(size.height))
    }
}

/// Draws the complete transcript with Core Text so Persian, English, numbers
/// and punctuation keep their natural bidi order across wrapped lines. Only
/// the lines that changed receive a short 3D flip animation.
final class OverlayTextSurface: NSView {
    private var text = ""
    private var font: NSFont = OverlayMetrics.liveFont(languageCode: "en")
    private var isRTL = false
    private var dirtyRects: [CGRect] = []
    private var flipGeneration = 0

    override var isOpaque: Bool { false }

    func setText(_ newText: String, font: NSFont, isRTL: Bool, animated: Bool) {
        let oldText = text
        guard newText != oldText || self.font != font || self.isRTL != isRTL else { return }
        let oldUTF16 = Array(oldText.utf16)
        let newUTF16 = Array(newText.utf16)
        var common = 0
        while common < oldUTF16.count && common < newUTF16.count && oldUTF16[common] == newUTF16[common] {
            common += 1
        }

        text = newText
        self.font = font
        self.isRTL = isRTL
        clearFlip()
        needsDisplay = true

        guard animated, !newText.isEmpty, !oldText.isEmpty, bounds.width > 1, bounds.height > 1 else {
            needsDisplay = true
            return
        }
        let rects = changedLineRects(commonPrefix: common)
        guard !rects.isEmpty, let image = renderImage() else { return }
        dirtyRects = rects
        let generation = flipGeneration
        needsDisplay = true

        let scale = currentScale()
        for rect in rects {
            let pixelRect = CGRect(
                x: floor(rect.minX * scale),
                y: floor((bounds.height - rect.maxY) * scale),
                width: ceil(rect.width * scale),
                height: ceil(rect.height * scale)
            ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard !pixelRect.isNull, let cropped = image.cropping(to: pixelRect) else { continue }
            let flip = CALayer()
            flip.name = "futter-flip"
            flip.frame = rect
            flip.contents = cropped
            flip.contentsScale = scale
            flip.contentsGravity = .resize
            flip.masksToBounds = true
            wantsLayer = true
            layer?.addSublayer(flip)

            var transform = CATransform3DIdentity
            transform.m34 = -1.0 / 260.0
            transform = CATransform3DRotate(transform, CGFloat(74) * .pi / 180, 1, 0, 0)
            let flipAnimation = CABasicAnimation(keyPath: "transform")
            flipAnimation.fromValue = NSValue(caTransform3D: transform)
            flipAnimation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            flipAnimation.duration = 0.28
            flipAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            flip.add(flipAnimation, forKey: "flipIn")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.25
            fade.toValue = 1.0
            fade.duration = 0.20
            flip.add(fade, forKey: "fadeIn")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
            guard let self, self.flipGeneration == generation else { return }
            self.clearFlip()
        }
    }

    private func clearFlip() {
        flipGeneration += 1
        layer?.sublayers?.filter { $0.name == "futter-flip" }.forEach { $0.removeFromSuperlayer() }
        dirtyRects = []
        needsDisplay = true
    }

    private func currentScale() -> CGFloat {
        max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0, bounds.height > 0 else { return }
        systemText(in: context, clipDirty: !dirtyRects.isEmpty)
    }

    private func systemText(in context: CGContext, clipDirty: Bool) {
        guard !text.isEmpty else { return }
        context.saveGState()
        context.textMatrix = .identity
        if clipDirty {
            let clip = CGMutablePath()
            clip.addRect(bounds)
            for rect in dirtyRects {
                clip.addRect(rect)
            }
            context.addPath(clip)
            context.clip(using: .evenOdd)
        }
        let attributed = OverlayTextLayoutEngine.attributedString(
            text,
            font: font,
            isRTL: isRTL,
            color: NSColor(calibratedWhite: 0.10, alpha: 0.92)
        )
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            path,
            nil
        )
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    private func changedLineRects(commonPrefix: Int) -> [CGRect] {
        guard !text.isEmpty else { return [] }
        let attributed = OverlayTextLayoutEngine.attributedString(
            text,
            font: font,
            isRTL: isRTL,
            color: .black
        )
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            CGPath(rect: bounds, transform: nil),
            nil
        )
        let lines = CTFrameGetLines(frame) as NSArray
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var result: [CGRect] = []
        for index in 0..<lines.count {
            guard let line = lines[index] as? CTLine else { continue }
            let range = CTLineGetStringRange(line)
            guard range.location + range.length > commonPrefix else { continue }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let origin = origins[index]
            let rect = CGRect(
                x: origin.x - 1,
                y: origin.y - descent - 1,
                width: width + 2,
                height: ascent + descent + leading + 2
            ).intersection(bounds)
            if !rect.isNull && rect.width > 0 && rect.height > 0 {
                result.append(rect)
            }
        }
        return result
    }

    private func renderImage() -> CGImage? {
        let scale = currentScale()
        let pixelWidth = max(1, Int(ceil(bounds.width * scale)))
        let pixelHeight = max(1, Int(ceil(bounds.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let graphics = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let context = graphics.cgContext
        context.scaleBy(x: scale, y: scale)
        context.clear(CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height))
        systemText(in: context, clipDirty: false)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
