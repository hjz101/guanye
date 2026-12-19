import CoreText
import Foundation
import UIKit

/// True classical Chinese vertical-writing (`CTFrameProgression.rightToLeft` + `kCTVerticalFormsAttributeName`)
/// paginator and punctuation normalizer for ancient-book / xuan-paper reading.
enum VerticalTextPaginator {
    /// Converts horizontal CJK punctuation into Unicode vertical presentation forms so glyphs
    /// align naturally in top-to-bottom, right-to-left columns.
    nonisolated static func normalizePunctuationForVertical(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var output = text
            .replacingOccurrences(of: "……", with: "︙")
            .replacingOccurrences(of: "——", with: "︱")
        let replacements: [(String, String)] = [
            ("《", "︽"), ("》", "︾"),
            ("〈", "︿"), ("〉", "﹀"),
            ("（", "︵"), ("）", "︶"),
            ("(", "︵"), (")", "︶"),
            ("「", "﹁"), ("」", "﹂"),
            ("『", "﹃"), ("』", "﹄"),
            ("“", "﹁"), ("”", "﹂"),
            ("【", "︻"), ("】", "︼"),
            ("〔", "︹"), ("〕", "︺"),
            ("…", "︙"), ("—", "︱")
        ]
        for (src, dst) in replacements {
            output = output.replacingOccurrences(of: src, with: dst)
        }
        return output
    }

    /// CoreText frame attributes enabling right-to-left vertical column progression.
    nonisolated static func frameAttributes() -> CFDictionary {
        [
            kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue
        ] as CFDictionary
    }

    /// Builds a vertical-writing `NSAttributedString` for a chapter.
    /// Per spec, inline paragraph comment bubbles are omitted in vertical mode (only the chapter-end
    /// comment bar is retained) to keep classical columns unobstructed.
    static func buildVerticalAttributedChapter(
        title: String,
        content: String,
        config: ReaderTypographyConfig,
        comments: ChapterCommentsBundle? = nil,
        showComments: Bool = true
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let verticalKey = NSAttributedString.Key(rawValue: kCTVerticalFormsAttributeName as String)
        let inkColor = config.resolvedTextUIColor
        let accentColor = config.resolvedAccentUIColor
        let baseBodyFont = config.resolvedUIFont(size: config.fontSize, weight: .regular)
        let titleFont = config.resolvedUIFont(
            size: config.fontSize + CGFloat(config.chapterTitleStyle.sizeDelta),
            weight: config.chapterTitleStyle.isBold ? .semibold : .regular
        )

        let cleanTitle = normalizePunctuationForVertical(title.trimmingCharacters(in: .whitespacesAndNewlines))
        if !cleanTitle.isEmpty {
            let titlePara = NSMutableParagraphStyle()
            titlePara.lineSpacing = max(6, config.lineSpacing + 4)
            titlePara.paragraphSpacing = max(16, config.paragraphSpacing + 6)
            titlePara.alignment = .left
            var titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: inkColor,
                .paragraphStyle: titlePara,
                .novelChapterTitleLine: true,
                verticalKey: true
            ]
            if abs(config.letterSpacing) > 0.01 {
                titleAttrs[.kern] = config.letterSpacing
            }
            result.append(NSAttributedString(string: cleanTitle + "\n", attributes: titleAttrs))
        }

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = max(6, config.lineSpacing + 2)
        bodyPara.paragraphSpacing = max(8, config.paragraphSpacing)
        bodyPara.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
        bodyPara.alignment = .left
        bodyPara.lineBreakMode = .byWordWrapping

        let paragraphs = ChapterBodyText.paragraphs(in: content).map(\.text)
        if paragraphs.isEmpty {
            let emptyAttrs: [NSAttributedString.Key: Any] = [
                .font: baseBodyFont,
                .foregroundColor: inkColor,
                .paragraphStyle: bodyPara,
                verticalKey: true
            ]
            result.append(NSAttributedString(string: normalizePunctuationForVertical("（本章暂无内容）"), attributes: emptyAttrs))
            return result
        }

        let chapterAnchor = showComments ? comments?.chapterAnchor : nil
        for (idx, rawPara) in paragraphs.enumerated() {
            let isLast = (idx == paragraphs.count - 1)
            let normalized = normalizePunctuationForVertical(rawPara)
            let line = (isLast && chapterAnchor == nil) ? normalized : (normalized + "\n")
            var attrs: [NSAttributedString.Key: Any] = [
                .font: baseBodyFont,
                .foregroundColor: inkColor,
                .paragraphStyle: bodyPara,
                .novelParagraphIndex: idx,
                verticalKey: true
            ]
            if abs(config.letterSpacing) > 0.01 {
                attrs[.kern] = config.letterSpacing
            }
            let attrPara = NSMutableAttributedString(string: line, attributes: attrs)
            if !config.highlightRules.isEmpty {
                TextPaginator.applyHighlightRules(config.highlightRules, to: attrPara, text: line)
            }
            result.append(attrPara)
        }

        if let chapterAnchor {
            let chapterPara = NSMutableParagraphStyle()
            chapterPara.paragraphSpacingBefore = 12
            chapterPara.alignment = .left
            let label = chapterAnchor.count > 0
                ? normalizePunctuationForVertical("〔本章热评 · \(chapterAnchor.count) 条〕")
                : normalizePunctuationForVertical("〔写下本章章评〕")
            let chapterAttrs: [NSAttributedString.Key: Any] = [
                .font: config.resolvedUIFont(size: max(12, config.fontSize * 0.8), weight: .medium),
                .foregroundColor: accentColor,
                .paragraphStyle: chapterPara,
                .novelCommentAnchorID: chapterAnchor.id,
                .novelCommentBubbleKind: "chapter",
                verticalKey: true
            ]
            result.append(NSAttributedString(string: label, attributes: chapterAttrs))
        }

        return result
    }

    /// Paginates a vertical-writing chapter using CoreText right-to-left vertical frames.
    static func paginate(
        attributedText: NSAttributedString,
        pageSize: CGSize,
        config: ReaderTypographyConfig
    ) -> [PageSlice] {
        let totalLength = attributedText.length
        guard totalLength > 0,
              pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width > 40, pageSize.height > 80 else {
            return []
        }
        let rect = TextPaginator.textRenderRect(in: pageSize, config: config)
        guard rect.width >= 40, rect.height >= 60 else { return [] }

        let path = CGPath(rect: CGRect(origin: .zero, size: rect.size), transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let attrs = frameAttributes()
        let nsString = attributedText.string as NSString

        var slices: [PageSlice] = []
        var currentOffset = 0
        while currentOffset < totalLength {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentOffset, length: 0),
                path,
                attrs
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.location == currentOffset, visible.length > 0 else {
                break
            }
            let nextOffset = min(totalLength, currentOffset + visible.length)
            let range = NSRange(location: currentOffset, length: nextOffset - currentOffset)
            let previewRange = nsString.rangeOfComposedCharacterSequences(
                for: NSRange(location: currentOffset, length: min(60, range.length))
            )
            let preview = nsString.substring(with: previewRange)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            slices.append(PageSlice(pageIndex: slices.count, range: range, plainTextPreview: preview))
            currentOffset = nextOffset
        }
        return slices
    }
}
