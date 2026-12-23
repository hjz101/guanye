import CoreText
import Foundation
import UIKit

private final class BubbleRunDelegateBox {
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init(width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        self.width = width
        self.ascent = ascent
        self.descent = descent
    }
}

/// CoreText-based paginator that slices a single chapter into exact page ranges
/// and supports character-offset anchoring across font/layout changes.
enum TextPaginator {
    nonisolated static func makeBubbleRunDelegate(
        width: CGFloat,
        ascent: CGFloat,
        descent: CGFloat
    ) -> CTRunDelegate? {
        let box = BubbleRunDelegateBox(width: width, ascent: ascent, descent: descent)
        let refCon = Unmanaged.passRetained(box).toOpaque()
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { ptr in
                Unmanaged<BubbleRunDelegateBox>.fromOpaque(ptr).release()
            },
            getAscent: { ptr in
                Unmanaged<BubbleRunDelegateBox>.fromOpaque(ptr).takeUnretainedValue().ascent
            },
            getDescent: { ptr in
                Unmanaged<BubbleRunDelegateBox>.fromOpaque(ptr).takeUnretainedValue().descent
            },
            getWidth: { ptr in
                Unmanaged<BubbleRunDelegateBox>.fromOpaque(ptr).takeUnretainedValue().width
            }
        )
        return CTRunDelegateCreate(&callbacks, refCon)
    }
    /// Legacy test hook retained only to verify that stored page caps no longer truncate text.
    static let paginationTestCountKey = "NovelReaderPaginationMaxPagesForTesting"

    /// Removes a duplicated leading chapter title line that many online book sources repeat at the top of prose.
    static func stripDuplicateLeadingTitle(chapterTitle: String, content: String) -> String {
        let normalizedTitle = normalizeHeadingForMatch(chapterTitle)
        guard normalizedTitle.count >= 2 else { return content }

        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let firstNonEmptyIdx = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return content
        }
        let firstLine = lines[firstNonEmptyIdx]
        let normalizedFirst = normalizeHeadingForMatch(firstLine)
        guard !normalizedFirst.isEmpty else { return content }

        if normalizedFirst == normalizedTitle {
            var remaining = lines
            remaining.remove(at: firstNonEmptyIdx)
            return remaining.joined(separator: "\n")
        }
        return content
    }

    /// Strips a duplicated leading title and remaps paragraph-based comment anchors to the
    /// resulting text so badges attach to the same visible paragraph.
    static func stripDuplicateLeadingTitle(
        chapterTitle: String,
        content: String,
        comments: ChapterCommentsBundle?
    ) -> (text: String, comments: ChapterCommentsBundle?) {
        let normalizedTitle = normalizeHeadingForMatch(chapterTitle)
        guard normalizedTitle.count >= 2 else { return (content, comments) }
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let firstNonEmptyIdx = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return (content, comments)
        }
        let firstLine = lines[firstNonEmptyIdx]
        let normalizedFirst = normalizeHeadingForMatch(firstLine)
        guard !normalizedFirst.isEmpty else { return (content, comments) }
        let isDuplicate = normalizedFirst == normalizedTitle
        guard isDuplicate else { return (content, comments) }

        var remaining = lines
        remaining.remove(at: firstNonEmptyIdx)
        let strippedText = remaining.joined(separator: "\n")
        guard let comments else { return (strippedText, nil) }
        let remapped: [CommentAnchor] = comments.anchors.compactMap { anchor in
            guard anchor.paragraphIndex > 0 else { return anchor }
            return CommentAnchor(
                id: anchor.id, paragraphIndex: anchor.paragraphIndex - 1, kind: anchor.kind,
                count: anchor.count, previewText: anchor.previewText, remoteURL: anchor.remoteURL,
                title: anchor.title, nativeComments: anchor.nativeComments
            )
        }
        return (strippedText, ChapterCommentsBundle(anchors: remapped))
    }

    private static func normalizeHeadingForMatch(_ raw: String) -> String {
        // Only chapter-number separators and whitespace are formatting differences.
        // Punctuation and symbols in the title itself can distinguish prose from a heading.
        let split = ChapterTitleThemeConfig.splitHeading(raw)
        let heading = (split.kicker ?? "") + split.mainTitle
        let scalars = heading.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars)).lowercased()
    }

    static func textRenderRect(in pageSize: CGSize, config: ReaderTypographyConfig) -> CGRect {
        let shouldConstrainSingleColumn = !config.verticalWritingEnabled && !isDualColumnActive(in: pageSize, config: config)
        let padding: (left: CGFloat, right: CGFloat) = shouldConstrainSingleColumn
            ? AdaptiveLayoutMetrics.singleColumnHorizontalPadding(
                containerWidth: pageSize.width,
                baseLeft: config.leftMargin,
                baseRight: config.rightMargin,
                mode: config.singleColumnWidthMode
            )
            : (config.leftMargin, config.rightMargin)
        let width = max(40, pageSize.width - padding.left - padding.right)
        let height = max(60, pageSize.height - config.verticalInsetTop - config.verticalInsetBottom)
        return CGRect(x: padding.left, y: config.verticalInsetTop, width: width, height: height)
    }

    /// Returns whether landscape dual-column spread typesetting should activate for this viewport.
    /// Portrait phones always stay single-column; landscape phones (e.g. 844×390) and iPads get two balanced columns.
    static func isDualColumnActive(in pageSize: CGSize, config: ReaderTypographyConfig) -> Bool {
        guard config.dualColumnInLandscape,
              pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width >= 600,
              pageSize.width > pageSize.height else {
            return false
        }
        let usableWidth = pageSize.width - config.leftMargin - config.rightMargin
        return usableWidth >= 440
    }

    /// Computes 1 column rect (portrait / narrow / disabled) or 2 balanced book-spread column rects with center gutter.
    static func columnRects(in pageSize: CGSize, config: ReaderTypographyConfig) -> [CGRect] {
        let single = textRenderRect(in: pageSize, config: config)
        guard !config.verticalWritingEnabled, isDualColumnActive(in: pageSize, config: config) else {
            return [single]
        }
        let gutter = max(36, min(56, floor(pageSize.width * 0.055)))
        let colWidth = floor((single.width - gutter) * 0.5)
        guard colWidth >= 180 else {
            return [single]
        }
        let leftRect = CGRect(x: single.minX, y: single.minY, width: colWidth, height: single.height)
        let rightRect = CGRect(x: single.minX + colWidth + gutter, y: single.minY, width: colWidth, height: single.height)
        return [leftRect, rightRect]
    }

    /// Extra vertical lead-in before a chapter title at the top of a column.
    /// CoreText ignores `paragraphSpacingBefore` on the first paragraph of a `CTFrame`,
    /// so both pagination and rendering inset the chapter-opening column rect by this offset.
    nonisolated static func chapterTitleTopOffset(
        for attributedText: NSAttributedString,
        at startOffset: Int,
        config: ReaderTypographyConfig,
        availableHeight: CGFloat
    ) -> CGFloat {
        guard startOffset >= 0, startOffset < attributedText.length else { return 0 }
        let isKicker = (attributedText.attribute(.novelChapterKickerLine, at: startOffset, effectiveRange: nil) as? Bool) == true
        let isTitle = (attributedText.attribute(.novelChapterTitleLine, at: startOffset, effectiveRange: nil) as? Bool) == true
        guard isKicker || isTitle else { return 0 }

        let css = config.resolvedCSS
        let cssTopMargin: CGFloat
        let cssTopPadding: CGFloat
        if isKicker {
            cssTopMargin = max(0, max(css.chapterKicker.margin.top, css.chapterTitle.margin.top))
            cssTopPadding = max(0, css.chapterKicker.padding.top)
        } else {
            cssTopMargin = max(0, css.chapterTitle.margin.top)
            cssTopPadding = max(0, css.chapterTitle.padding.top)
        }
        let rawOffset = 28 + cssTopMargin + cssTopPadding
        let maxAllowed = max(0, availableHeight * 0.35)
        return min(max(0, rawOffset), maxAllowed)
    }

    nonisolated static func adjustedColumnRect(
        _ rect: CGRect,
        for attributedText: NSAttributedString,
        at startOffset: Int,
        config: ReaderTypographyConfig
    ) -> CGRect {
        let topOffset = chapterTitleTopOffset(
            for: attributedText,
            at: startOffset,
            config: config,
            availableHeight: rect.height
        )
        guard topOffset > 0.5, rect.height - topOffset >= 60 else { return rect }
        return CGRect(
            x: rect.minX,
            y: rect.minY + topOffset,
            width: rect.width,
            height: rect.height - topOffset
        )
    }

    /// Resolves the exact UTF-16 end offset for a laid-out column while keeping the chapter-end glass bar atomic.
    static func resolvedColumnEndOffset(
        in attributedText: NSAttributedString,
        startOffset: Int,
        frame: CTFrame
    ) -> Int? {
        let totalLength = attributedText.length
        let visibleRange = CTFrameGetVisibleStringRange(frame)
        guard visibleRange.location == startOffset,
              visibleRange.length > 0,
              visibleRange.length <= totalLength - startOffset else {
            return nil
        }
        var nextOffset = startOffset + visibleRange.length
        guard nextOffset > startOffset else { return nil }
        if nextOffset < totalLength,
           (attributedText.attribute(.novelCommentBubbleKind, at: nextOffset, effectiveRange: nil) as? String) == "chapter",
           (attributedText.attribute(.novelCommentBubbleKind, at: nextOffset - 1, effectiveRange: nil) as? String) == "chapter" {
            var blockRange = NSRange(location: 0, length: 0)
            _ = attributedText.attribute(
                .novelCommentBubbleKind,
                at: nextOffset - 1,
                longestEffectiveRange: &blockRange,
                in: NSRange(location: startOffset, length: nextOffset - startOffset)
            )
            if blockRange.location > startOffset {
                nextOffset = blockRange.location
            }
        }
        // 防止场景分隔线（如「—— 三日后 ——」）孤悬在页底，将其顺移到下一页顶部引领新场景。
        if nextOffset < totalLength,
           nextOffset > startOffset,
           (attributedText.attribute(.novelImmersiveBlockKind, at: nextOffset - 1, effectiveRange: nil) as? String) == "transition" {
            var transRange = NSRange(location: 0, length: 0)
            _ = attributedText.attribute(
                .novelImmersiveBlockKind,
                at: nextOffset - 1,
                longestEffectiveRange: &transRange,
                in: NSRange(location: startOffset, length: nextOffset - startOffset)
            )
            if transRange.location > startOffset {
                nextOffset = transRange.location
            }
        }
        return nextOffset
    }

    static func paginate(
        attributedText: NSAttributedString,
        pageSize: CGSize,
        config: ReaderTypographyConfig
    ) -> [PageSlice] {
        if config.verticalWritingEnabled {
            return VerticalTextPaginator.paginate(attributedText: attributedText, pageSize: pageSize, config: config)
        }
        let totalLength = attributedText.length
        let layoutValues = [pageSize.width, pageSize.height, config.fontSize, config.lineSpacing,
                            config.paragraphSpacing, config.leftMargin, config.rightMargin,
                            config.verticalInsetTop, config.verticalInsetBottom]
        guard totalLength > 0, hasValidTypography(config), layoutValues.allSatisfy(\.isFinite),
              pageSize.width > 40, pageSize.height > 80, config.fontSize > 0,
              config.lineSpacing >= 0, config.paragraphSpacing >= 0, config.leftMargin >= 0,
              config.rightMargin >= 0, config.verticalInsetTop >= 0, config.verticalInsetBottom >= 0 else { return [] }
        let usableWidth = pageSize.width - config.leftMargin - config.rightMargin
        let usableHeight = pageSize.height - config.verticalInsetTop - config.verticalInsetBottom
        guard usableWidth.isFinite, usableHeight.isFinite, usableWidth >= 40, usableHeight >= 60 else { return [] }

        let columns = columnRects(in: pageSize, config: config)
        let columnPaths = columns.map { CGPath(rect: CGRect(origin: .zero, size: $0.size), transform: nil) }
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let nsString = attributedText.string as NSString
        var slices: [PageSlice] = []
        var currentOffset = 0

        while currentOffset < totalLength {
            let spreadStart = currentOffset
            var spreadEnd = spreadStart

            for (colIdx, baseRect) in columns.enumerated() {
                guard spreadEnd < totalLength else { break }
                let drawRect = adjustedColumnRect(baseRect, for: attributedText, at: spreadEnd, config: config)
                let path = drawRect.size == baseRect.size
                    ? columnPaths[colIdx]
                    : CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: spreadEnd, length: 0), path, nil)
                guard let colEnd = resolvedColumnEndOffset(in: attributedText, startOffset: spreadEnd, frame: frame) else {
                    if spreadEnd == spreadStart {
                        return []
                    }
                    break
                }
                spreadEnd = colEnd
            }

            guard spreadEnd > spreadStart else { return [] }
            spreadEnd = verifiedRenderedSpreadEnd(
                in: attributedText,
                spreadStart: spreadStart,
                proposedEnd: spreadEnd,
                columns: columns,
                columnPaths: columnPaths,
                config: config
            )
            guard spreadEnd > spreadStart else { return [] }
            let range = NSRange(location: spreadStart, length: spreadEnd - spreadStart)
            let previewRange = nsString.rangeOfComposedCharacterSequences(for: NSRange(location: spreadStart, length: min(60, range.length)))
            let preview = nsString.substring(with: previewRange)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            slices.append(PageSlice(pageIndex: slices.count, range: range, plainTextPreview: preview))
            currentOffset = spreadEnd
        }
        return slices
    }

    /// Verifies that `pageAttributedSubstring(from:range:)` fits 100% inside the exact standalone
    /// CoreText frames used by `ReaderPageRenderCache.renderOpaquePage`. If standalone line-breaking
    /// (custom font metrics, CJK kinsoku without lookahead, or mid-paragraph style normalization)
    /// fits fewer UTF-16 code units than the full-chapter `CTFramesetter`, clamps `proposedEnd` so
    /// trailing characters flow onto the next page instead of being silently clipped.
    private static func verifiedRenderedSpreadEnd(
        in attributedText: NSAttributedString,
        spreadStart: Int,
        proposedEnd: Int,
        columns: [CGRect],
        columnPaths: [CGPath],
        config: ReaderTypographyConfig
    ) -> Int {
        let sliceLength = proposedEnd - spreadStart
        guard sliceLength > 0 else { return proposedEnd }
        let pageAttr = pageAttributedSubstring(
            from: attributedText,
            range: NSRange(location: spreadStart, length: sliceLength)
        )
        let pageLen = pageAttr.length
        guard pageLen > 0 else { return proposedEnd }
        let pageFramesetter = CTFramesetterCreateWithAttributedString(pageAttr)
        var offset = 0
        for (colIdx, baseRect) in columns.enumerated() {
            if colIdx > 0 && offset >= pageLen { break }
            let drawRect = adjustedColumnRect(baseRect, for: pageAttr, at: offset, config: config)
            let path = drawRect.size == baseRect.size
                ? columnPaths[colIdx]
                : CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
            let frame = CTFramesetterCreateFrame(pageFramesetter, CFRange(location: offset, length: 0), path, nil)
            if let colEnd = resolvedColumnEndOffset(in: pageAttr, startOffset: offset, frame: frame) {
                offset = colEnd
            } else {
                offset = min(pageLen, offset + max(0, CTFrameGetVisibleStringRange(frame).length))
            }
        }
        guard offset > 0, offset < pageLen else { return proposedEnd }
        return spreadStart + offset
    }

    /// Extracts a single page's attributed text while keeping exact CoreText line-breaking semantics
    /// when a paragraph continues from the previous page (no spurious first-line indent or top spacing).
    static func pageAttributedSubstring(
        from attributedText: NSAttributedString,
        range: NSRange
    ) -> NSAttributedString {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= attributedText.length else {
            return NSAttributedString()
        }
        let slice = NSMutableAttributedString(attributedString: attributedText.attributedSubstring(from: range))
        if range.location > 0 {
            let fullNS = attributedText.string as NSString
            let prevChar = fullNS.character(at: range.location - 1)
            if prevChar != 0x0A && prevChar != 0x0D {
                let sliceNS = slice.string as NSString
                let firstBreak = sliceNS.rangeOfCharacter(from: .newlines)
                let firstParaLen = firstBreak.location == NSNotFound
                    ? sliceNS.length
                    : min(sliceNS.length, firstBreak.location + firstBreak.length)
                if firstParaLen > 0 {
                    let firstParaRange = NSRange(location: 0, length: firstParaLen)
                    slice.enumerateAttribute(.paragraphStyle, in: firstParaRange, options: []) { value, attrRange, _ in
                        guard let style = value as? NSParagraphStyle,
                              style.firstLineHeadIndent != style.headIndent || style.paragraphSpacingBefore != 0,
                              let mutable = style.mutableCopy() as? NSMutableParagraphStyle else {
                            return
                        }
                        mutable.firstLineHeadIndent = style.headIndent
                        mutable.paragraphSpacingBefore = 0
                        slice.addAttribute(.paragraphStyle, value: mutable, range: attrRange)
                    }
                }
            }
        }
        return slice
    }

    static func hasValidTypography(_ config: ReaderTypographyConfig) -> Bool {
        let title = config.chapterTitleStyle
        let values = [config.fontSize, config.lineSpacing, config.paragraphSpacing,
                      config.fontSize * 2, config.fontSize * 1.52,
                      config.fontSize + CGFloat(title.sizeDelta), CGFloat(title.topSpacing), CGFloat(title.bottomSpacing),
                      CGFloat(config.commentStyle.bubbleOpacity), CGFloat(config.commentStyle.bubbleFontScale)]
        return values.allSatisfy(\.isFinite) && config.fontSize > 0
            && config.fontSize + CGFloat(title.sizeDelta) > 0
            && config.lineSpacing >= 0 && config.paragraphSpacing >= 0
            && title.topSpacing >= 0 && title.bottomSpacing >= 0
    }

    /// Maps a saved character offset back to the page containing it after re-pagination (O(log N)).
    static func pageIndex(forCharOffset offset: Int, in slices: [PageSlice]) -> Int {
        guard !slices.isEmpty else { return 0 }
        let clampedOffset = max(0, offset)
        var low = 0
        var high = slices.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let slice = slices[mid]
            if clampedOffset < slice.range.location {
                high = mid - 1
            } else if clampedOffset >= NSMaxRange(slice.range) {
                low = mid + 1
            } else {
                return slice.pageIndex
            }
        }
        return clampedOffset < slices[0].range.location ? slices[0].pageIndex : slices[slices.count - 1].pageIndex
    }

    static let dialogueRegex = try? NSRegularExpression(
        pattern: #"[“「『][^”」』\n]+[”」』]"#,
        options: []
    )

    static func applyDialogueHighlight(to attributed: NSMutableAttributedString, text: String, color: UIColor) {
        guard let regex = dialogueRegex else { return }
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        for match in regex.matches(in: text, options: [], range: fullRange) {
            attributed.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }

    static func dialogueRanges(in text: String) -> [Range<String.Index>] {
        guard let regex = dialogueRegex else { return [] }
        let fullRange = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: fullRange).compactMap {
            Range($0.range, in: text)
        }
    }

    private static let dialogueTrimCharacterSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))

    /// Detects whether a paragraph is a standalone quoted dialogue turn (e.g. `“……”`, `「……」`, `『……』`).
    /// Rejects mixed narration+dialogue paragraphs like `“你好，”他说，“再见。”` so prose stays full-width.
    static func standaloneDialogueText(from paragraph: String, stripQuotes: Bool) -> String? {
        let trimmed = paragraph.trimmingCharacters(in: dialogueTrimCharacterSet)
        guard trimmed.count >= 3 else { return nil }
        let pairs: [(Character, Character)] = [("“", "”"), ("「", "」"), ("『", "』"), ("\"", "\"")]
        guard let first = trimmed.first, let last = trimmed.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) else {
            return nil
        }
        let innerStart = trimmed.index(after: trimmed.startIndex)
        let innerEnd = trimmed.index(before: trimmed.endIndex)
        guard innerStart < innerEnd else { return nil }
        let inner = String(trimmed[innerStart..<innerEnd])
        // Ensure no premature closing quote inside (which indicates narrative text between two quotes).
        if inner.contains(last) { return nil }
        let cleanedInner = inner.trimmingCharacters(in: dialogueTrimCharacterSet)
        guard !cleanedInner.isEmpty else { return nil }
        return stripQuotes ? cleanedInner : trimmed
    }

    static func compileHighlightRules(_ rules: [HighlightRule]) -> [(HighlightRule, UIColor, NSRegularExpression)] {
        rules.compactMap { rule in
            guard rule.isEnabled,
                  let color = UIColor(hexString: rule.colorHex),
                  let regex = rule.compiledExpression() else { return nil }
            return (rule, color, regex)
        }
    }

    static func applyCompiledHighlightRules(
        _ compiled: [(HighlightRule, UIColor, NSRegularExpression)],
        to attributed: NSMutableAttributedString,
        text: String
    ) {
        let fullRange = NSRange(location: 0, length: text.utf16.count)
        guard fullRange.length > 0 else { return }
        for (rule, color, regex) in compiled {
            for hit in regex.matches(in: text, options: [], range: fullRange) where hit.range.length > 0 {
                switch rule.style {
                case .textColor:
                    attributed.addAttribute(.foregroundColor, value: color, range: hit.range)
                case .backgroundTint:
                    attributed.addAttribute(.novelRuleHighlightBackgroundColor, value: color, range: hit.range)
                case .underline:
                    attributed.addAttributes([
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: color
                    ], range: hit.range)
                case .liquidGlassPill:
                    attributed.addAttribute(.novelRuleHighlightGlassPillColor, value: color, range: hit.range)
                case .highlighterStroke:
                    attributed.addAttribute(.novelRuleHighlightStrokeColor, value: color, range: hit.range)
                case .boldEmphasis:
                    attributed.addAttribute(.foregroundColor, value: color, range: hit.range)
                    if let currentFont = attributed.attribute(.font, at: hit.range.location, effectiveRange: nil) as? UIFont,
                       let boldDesc = currentFont.fontDescriptor.withSymbolicTraits(currentFont.fontDescriptor.symbolicTraits.union(.traitBold)) {
                        attributed.addAttribute(.font, value: UIFont(descriptor: boldDesc, size: currentFont.pointSize), range: hit.range)
                    } else if let currentFont = attributed.attribute(.font, at: hit.range.location, effectiveRange: nil) as? UIFont {
                        attributed.addAttribute(.font, value: UIFont.systemFont(ofSize: currentFont.pointSize, weight: .semibold), range: hit.range)
                    }
                }
            }
        }
    }

    static func applyHighlightRules(_ rules: [HighlightRule], to attributed: NSMutableAttributedString, text: String) {
        applyCompiledHighlightRules(compileHighlightRules(rules), to: attributed, text: text)
    }

    nonisolated static func relativeLuminance(of color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        var white: CGFloat = 0
        if color.getWhite(&white, alpha: &a) {
            return white
        }
        return 0.5
    }
}
