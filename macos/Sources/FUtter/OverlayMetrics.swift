import AppKit
import CoreGraphics

/// Shared measurements for the floating dictation overlay.
///
/// Everything is one quarter of the previous 120 pt circle / 900 pt wide /
/// 480 pt tall overlay, so changing `scale` resizes the whole widget
/// proportionally.
enum OverlayMetrics {
    static let scale: CGFloat = 0.25
    static let baseHeight: CGFloat = 120 * scale
    static let maxWidth: CGFloat = 900 * scale
    static let maxHeight: CGFloat = 480 * scale
    static let fontSize: CGFloat = 7.5
    static let noticeFontSize: CGFloat = 7.5
    static let smallWaveSize: CGFloat = 30 * scale * 1.3
    static let largeWaveSize: CGFloat = 58 * scale * 1.3
    static let horizontalPadding: CGFloat = 128 * scale
    static let noticeHorizontalPadding: CGFloat = 80 * scale
    static let verticalPadding: CGFloat = 64 * scale
    static let contentSpacing: CGFloat = 14 * scale
    static let wordSpacing: CGFloat = 7 * scale
    static let rowSpacing: CGFloat = 2 * scale
    static let copiedIconSize: CGFloat = 13 * 1.3
    static let bottomGap: CGFloat = 12
}

struct OverlaySnapshot {
    let mode: OverlayMode
    let notice: String?
    let words: [DisplayWord]
    let languageCode: String
    let isRTL: Bool
    let targetPID: pid_t?
}

struct OverlayWordPlacement {
    let word: DisplayWord
    let frame: CGRect
}

struct OverlayTextLayout {
    let placements: [OverlayWordPlacement]
    let size: CGSize
}

extension OverlayMetrics {
    static func isRTL(languageCode: String) -> Bool {
        ["fa", "ar", "ur", "he"].contains(languageCode)
    }

    static func roundedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let rounded = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: rounded, size: size) ?? base
        }
        return base
    }

    static func liveFont(languageCode: String) -> NSFont {
        if isRTL(languageCode: languageCode) {
            return FontRegistry.persianNSFont(size: fontSize * 1.3, weight: .medium)
        }
        return roundedFont(size: fontSize, weight: .semibold)
    }

    static func noticeFont() -> NSFont {
        roundedFont(size: noticeFontSize, weight: .medium)
    }

    static func textAreaWidth(forCapsuleWidth width: CGFloat) -> CGFloat {
        max(fontSize, width - horizontalPadding - smallWaveSize - contentSpacing)
    }

    static func maxTextWidth() -> CGFloat {
        textAreaWidth(forCapsuleWidth: maxWidth)
    }

    static func layoutWords(
        _ words: [DisplayWord],
        maxTextWidth: CGFloat,
        font: NSFont,
        isRTL: Bool
    ) -> OverlayTextLayout {
        guard !words.isEmpty else { return OverlayTextLayout(placements: [], size: .zero) }
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let lineHeight = ceil(font.ascender - font.descender + font.leading)

        struct Measured {
            let word: DisplayWord
            let width: CGFloat
            let height: CGFloat
        }

        struct Row {
            var items: [Measured] = []
            var gaps: [CGFloat] = []
            var totalWidth: CGFloat = 0
            var height: CGFloat = 0
        }

        let measured: [Measured] = words.map { word in
            let size = (word.text as NSString).size(withAttributes: attributes)
            return Measured(
                word: word,
                width: max(1, ceil(size.width)),
                height: max(lineHeight, ceil(size.height))
            )
        }

        var rows: [Row] = []
        var current = Row()
        for item in measured {
            let gap: CGFloat = current.items.isEmpty ? 0 : (item.word.join ? 0 : wordSpacing)
            if !current.items.isEmpty && current.totalWidth + gap + item.width > maxTextWidth {
                rows.append(current)
                current = Row()
            }
            let placementGap: CGFloat = current.items.isEmpty ? 0 : (item.word.join ? 0 : wordSpacing)
            current.items.append(item)
            current.gaps.append(placementGap)
            current.totalWidth += placementGap + item.width
            current.height = max(current.height, item.height)
        }
        if !current.items.isEmpty {
            rows.append(current)
        }

        let contentWidth = rows.map { $0.totalWidth }.max() ?? 0
        let rowsHeight = rows.reduce(CGFloat(0)) { $0 + $1.height }
        let contentHeight = rowsHeight + rowSpacing * CGFloat(max(0, rows.count - 1))

        var placements: [OverlayWordPlacement] = []
        var y: CGFloat = 0
        for row in rows {
            if isRTL {
                var x = contentWidth
                for (item, gap) in zip(row.items, row.gaps) {
                    x -= gap
                    x -= item.width
                    placements.append(OverlayWordPlacement(
                        word: item.word,
                        frame: CGRect(x: x, y: y, width: item.width, height: row.height)
                    ))
                }
            } else {
                var x: CGFloat = 0
                for (item, gap) in zip(row.items, row.gaps) {
                    x += gap
                    placements.append(OverlayWordPlacement(
                        word: item.word,
                        frame: CGRect(x: x, y: y, width: item.width, height: row.height)
                    ))
                    x += item.width
                }
            }
            y += row.height + rowSpacing
        }
        return OverlayTextLayout(
            placements: placements,
            size: CGSize(width: contentWidth, height: contentHeight)
        )
    }

    static func capsuleSizeForWords(_ words: [DisplayWord], languageCode: String) -> (width: CGFloat, height: CGFloat) {
        guard !words.isEmpty else {
            return (baseHeight, baseHeight)
        }
        let font = liveFont(languageCode: languageCode)
        let text = OverlayTextLayoutEngine.joined(words)
        let layout = OverlayTextLayoutEngine.measure(
            text: text,
            font: font,
            isRTL: isRTL(languageCode: languageCode),
            maxWidth: maxTextWidth()
        )
        let textWidth = ceil(layout.width)
        let textHeight = ceil(layout.height)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let isSingleLine = textHeight <= lineHeight + 1
        let nonTextWidth = horizontalPadding + smallWaveSize + contentSpacing
        let width = max(baseHeight, min(maxWidth, textWidth + nonTextWidth))
        let height = isSingleLine
            ? baseHeight
            : max(baseHeight, min(maxHeight, textHeight + verticalPadding))
        return (width, height)
    }

    /// Keeps the newest words visible when a very long utterance reaches the
    /// maximum height instead of drawing text outside the capsule.
    static func fittingWords(_ words: [DisplayWord], languageCode: String) -> [DisplayWord] {
        guard !words.isEmpty else { return words }
        let font = liveFont(languageCode: languageCode)
        let rtl = isRTL(languageCode: languageCode)
        let limit = maxHeight - verticalPadding
        var start = 0
        while start < words.count - 1 {
            let candidate = Array(words[start...])
            let text = OverlayTextLayoutEngine.joined(candidate)
            let size = OverlayTextLayoutEngine.measure(
                text: text,
                font: font,
                isRTL: rtl,
                maxWidth: maxTextWidth()
            )
            if size.height <= limit { return candidate }
            start += 1
        }
        return Array(words.suffix(1))
    }

    static func capsuleSizeForNotice(_ notice: String) -> (width: CGFloat, height: CGFloat) {
        let font = noticeFont()
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let maxTextWidth = maxWidth - noticeHorizontalPadding
        let single = (notice as NSString).size(withAttributes: attributes).width
        if single <= maxTextWidth {
            return (max(baseHeight, ceil(single) + noticeHorizontalPadding), baseHeight)
        }
        let rect = (notice as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return (
            maxWidth,
            max(baseHeight, min(maxHeight, ceil(rect.height) + verticalPadding))
        )
    }

    static func noticeTextHeight(_ notice: String, width: CGFloat) -> CGFloat {
        let rect = (notice as NSString).boundingRect(
            with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: noticeFont()]
        )
        return max(1, ceil(rect.height))
    }
}
