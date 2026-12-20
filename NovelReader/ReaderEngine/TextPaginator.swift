import CoreText
import Foundation
import UIKit

struct ReaderTypographyConfig: Equatable, Sendable {
    let fontFamily: ReaderFontFamily
    let customFontPostScriptName: String?
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let paragraphSpacing: CGFloat
    let horizontalMargin: CGFloat
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let verticalInsetTop: CGFloat
    let verticalInsetBottom: CGFloat
    let letterSpacing: CGFloat
    let firstLineIndentEnabled: Bool
    let textAlignment: ReaderTextAlignment
    let theme: ReaderTheme
    let customBackgroundHex: String?
    let customTextHex: String?
    let linkedBackgroundHex: String?
    let linkedTextHex: String?
    let chapterTitleStyle: ChapterTitleThemeConfig
    let commentStyle: CommentStyleThemeConfig
    let headerFooterStyle: ReaderHeaderFooterConfig
    let chapterTitleCSS: String?
    let commentBubbleCSS: String?
    let godCommentCSS: String?
    let themeAccentHex: String?
    let paperBackgroundImageFilename: String?
    let paperBackgroundBlur: Double
    let paperBackgroundTileMode: Bool
    let paperBackgroundOverlayOpacity: Double
    let paperTexture: ReaderPaperTexture
    let paperTextureIntensity: Double
    let dialogueColorHex: String?
    let dialogueHighlightStyle: DialogueHighlightStyle
    let dialogueBubbleStripQuotes: Bool
    let immersiveEffects: ImmersiveReadingEffectsConfig
    let ttsHighlightStyle: TTSHighlightStyle
    let ttsHighlightHex: String?
    let highlightRules: [HighlightRule]
    let showFooterTimeAndBattery: Bool
    let dualColumnInLandscape: Bool
    let bionicReadingEnabled: Bool
    let bionicStrength: Double
    let verticalWritingEnabled: Bool

    init(
        fontFamily: ReaderFontFamily,
        customFontPostScriptName: String? = nil,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        paragraphSpacing: CGFloat,
        horizontalMargin: CGFloat,
        leftMargin: CGFloat? = nil,
        rightMargin: CGFloat? = nil,
        verticalInsetTop: CGFloat,
        verticalInsetBottom: CGFloat,
        letterSpacing: CGFloat = 0,
        firstLineIndentEnabled: Bool = true,
        textAlignment: ReaderTextAlignment = .justified,
        theme: ReaderTheme,
        customBackgroundHex: String? = nil,
        customTextHex: String? = nil,
        linkedBackgroundHex: String? = nil,
        linkedTextHex: String? = nil,
        chapterTitleStyle: ChapterTitleThemeConfig = .default,
        commentStyle: CommentStyleThemeConfig = .default,
        headerFooterStyle: ReaderHeaderFooterConfig = .default,
        chapterTitleCSS: String? = nil,
        commentBubbleCSS: String? = nil,
        godCommentCSS: String? = nil,
        themeAccentHex: String? = nil,
        paperBackgroundImageFilename: String? = nil,
        paperBackgroundBlur: Double = 0,
        paperBackgroundTileMode: Bool = false,
        paperBackgroundOverlayOpacity: Double = 0.65,
        paperTexture: ReaderPaperTexture = .none,
        paperTextureIntensity: Double = 0.45,
        dialogueColorHex: String? = nil,
        dialogueHighlightStyle: DialogueHighlightStyle = .textColor,
        dialogueBubbleStripQuotes: Bool = true,
        immersiveEffects: ImmersiveReadingEffectsConfig = .default,
        ttsHighlightStyle: TTSHighlightStyle = .tintPill,
        ttsHighlightHex: String? = nil,
        highlightRules: [HighlightRule] = [],
        showFooterTimeAndBattery: Bool = true,
        dualColumnInLandscape: Bool = true,
        bionicReadingEnabled: Bool = false,
        bionicStrength: Double = 0.45,
        verticalWritingEnabled: Bool = false
    ) {
        self.fontFamily = fontFamily
        self.customFontPostScriptName = customFontPostScriptName
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
        let resolvedLeft = leftMargin ?? horizontalMargin
        let resolvedRight = rightMargin ?? horizontalMargin
        self.leftMargin = resolvedLeft
        self.rightMargin = resolvedRight
        self.horizontalMargin = (resolvedLeft + resolvedRight) * 0.5
        self.verticalInsetTop = verticalInsetTop
        self.verticalInsetBottom = verticalInsetBottom
        self.letterSpacing = letterSpacing
        self.firstLineIndentEnabled = firstLineIndentEnabled
        self.textAlignment = textAlignment
        self.theme = theme
        self.customBackgroundHex = customBackgroundHex
        self.customTextHex = customTextHex
        self.linkedBackgroundHex = linkedBackgroundHex
        self.linkedTextHex = linkedTextHex
        self.chapterTitleStyle = chapterTitleStyle
        self.commentStyle = commentStyle
        self.headerFooterStyle = headerFooterStyle
        self.chapterTitleCSS = chapterTitleCSS
        self.commentBubbleCSS = commentBubbleCSS
        self.godCommentCSS = godCommentCSS
        self.themeAccentHex = themeAccentHex
        self.paperBackgroundImageFilename = paperBackgroundImageFilename
        self.paperBackgroundBlur = paperBackgroundBlur
        self.paperBackgroundTileMode = paperBackgroundTileMode
        self.paperBackgroundOverlayOpacity = paperBackgroundOverlayOpacity
        self.paperTexture = paperTexture
        self.paperTextureIntensity = paperTextureIntensity
        self.dialogueColorHex = dialogueColorHex
        self.dialogueHighlightStyle = dialogueHighlightStyle
        self.dialogueBubbleStripQuotes = dialogueBubbleStripQuotes
        self.immersiveEffects = immersiveEffects
        self.ttsHighlightStyle = ttsHighlightStyle
        self.ttsHighlightHex = ttsHighlightHex
        self.highlightRules = highlightRules
        self.showFooterTimeAndBattery = showFooterTimeAndBattery
        self.dualColumnInLandscape = dualColumnInLandscape
        self.bionicReadingEnabled = bionicReadingEnabled
        self.bionicStrength = bionicStrength
        self.verticalWritingEnabled = verticalWritingEnabled
    }

    var resolvedBackgroundUIColor: UIColor {
        if let hex = linkedBackgroundHex, let col = UIColor(hexString: hex) {
            return col
        }
        if theme == .custom, let hex = customBackgroundHex, let col = UIColor(hexString: hex) {
            return col
        }
        return theme.backgroundUIColor
    }

    var resolvedTextUIColor: UIColor {
        if let hex = linkedTextHex, let col = UIColor(hexString: hex) {
            return col
        }
        if theme == .custom, let hex = customTextHex, let col = UIColor(hexString: hex) {
            return col
        }
        return theme.textUIColor
    }

    var resolvedSecondaryUIColor: UIColor {
        resolvedTextUIColor.withAlphaComponent(0.55)
    }

    var resolvedIsDark: Bool {
        resolvedBackgroundUIColor.isPerceivedDark
    }

    var resolvedAccentUIColor: UIColor {
        if let hex = themeAccentHex, let col = UIColor(hexString: hex) {
            return col
        }
        return resolvedIsDark
            ? UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1)
            : UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1)
    }

    var resolvedCSS: ResolvedReaderCSS {
        ReaderCSSStyleSheet.resolve(
            titleCSS: chapterTitleCSS,
            bubbleCSS: commentBubbleCSS,
            godCSS: godCommentCSS,
            legacyTitle: chapterTitleStyle,
            legacyComments: commentStyle,
            isDark: resolvedIsDark
        )
    }

    func resolvedUIFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        if let psName = customFontPostScriptName, !psName.isEmpty,
           let custom = UIFont(name: psName, size: size) {
            return custom
        }
        return fontFamily.uiFont(size: size, weight: weight)
    }
}

struct PageSlice: Equatable, Sendable {
    let pageIndex: Int
    /// UTF-16 range inside the chapter's rendered NSAttributedString.
    let range: NSRange
    let plainTextPreview: String
}

extension NSAttributedString.Key {
    /// Marks inline paragraph comment badges (`〔12〕`), god-comment lines, and chapter-comment links
    /// inside CoreText attributed text for direct tap hit-testing.
    static let novelCommentAnchorID = NSAttributedString.Key("novelCommentAnchorID")
    /// Marks visual decoration role (`"paragraph"`, `"god"`, `"chapter"`) for CoreText custom bubble rendering.
    static let novelCommentBubbleKind = NSAttributedString.Key("novelCommentBubbleKind")
    /// Marks the inline `"神评"` tag run inside a god-comment card so CoreText can draw `.god-comment-tag` pill boxes.
    static let novelGodCommentTag = NSAttributedString.Key("novelGodCommentTag")
    /// Carries exact precomputed geometry & styled badge line for atomic CTRunDelegate paragraph comment bubbles.
    static let novelCommentBubblePayload = NSAttributedString.Key("novelCommentBubblePayload")
    /// Marks sub-role (`"header"` / `"item"`) inside the chapter-end glass bar.
    static let novelChapterBarRole = NSAttributedString.Key("novelChapterBarRole")
    /// Marks chapter title lines so CoreText can draw CSS/SVG decorative title boxes & dividers.
    static let novelChapterTitleLine = NSAttributedString.Key("novelChapterTitleLine")
    /// Marks chapter kicker lines (`第十二章`) separately from the main title box.
    static let novelChapterKickerLine = NSAttributedString.Key("novelChapterKickerLine")
    /// Marks 0-based body paragraph index so CoreText long-press can highlight and act on exact paragraphs.
    static let novelParagraphIndex = NSAttributedString.Key("novelParagraphIndex")
    /// Marks custom HighlightRule background pill color (`UIColor`) for rounded CoreText rendering.
    static let novelRuleHighlightBackgroundColor = NSAttributedString.Key("novelRuleHighlightBackgroundColor")
    /// Marks WeChat-style Liquid Glass dialogue bubble alignment (`DialogueBubbleSide.rawValue`).
    static let novelDialogueBubbleSide = NSAttributedString.Key("novelDialogueBubbleSide")
    /// Distinguishes multiple dialogue bubbles emitted from a single mixed narration+dialogue paragraph.
    static let novelDialogueBubbleSegmentID = NSAttributedString.Key("novelDialogueBubbleSegmentID")
    /// Optional detected speaker name (`String`) for light-novel box pills & stage-script left labels.
    static let novelDialogueSpeakerName = NSAttributedString.Key("novelDialogueSpeakerName")
    /// Translucent lower-half highlighter brushstroke color (`UIColor`) for `.highlighterBand` style.
    static let novelDialogueHighlighterColor = NSAttributedString.Key("novelDialogueHighlighterColor")
    /// Marks Liquid Glass contextual block kind (`"thought"`, `"system"`, `"letter"`, `"poetry"`, `"transition"`).
    static let novelImmersiveBlockKind = NSAttributedString.Key("novelImmersiveBlockKind")
    /// Marks custom HighlightRule Liquid Glass capsule tint color (`UIColor`).
    static let novelRuleHighlightGlassPillColor = NSAttributedString.Key("novelRuleHighlightGlassPillColor")
    /// Marks custom HighlightRule lower-half translucent highlighter stroke color (`UIColor`).
    static let novelRuleHighlightStrokeColor = NSAttributedString.Key("novelRuleHighlightStrokeColor")
    /// Marks normalized hot-comment heat intensity (`CGFloat` in `0.25...1.0`) for leading glow bar.
    static let novelHotCommentIntensity = NSAttributedString.Key("novelHotCommentIntensity")
}

enum DialogueBubbleSide: Int, Equatable, Sendable {
    case left = 0
    case right = 1
}

final class ParagraphBubbleRunPayload: NSObject, @unchecked Sendable {
    let anchorID: String
    let badgeAttributedText: NSAttributedString
    let bubbleWidth: CGFloat
    let bubbleHeight: CGFloat
    /// Visual Y offset from the host line's baseline to the bottom edge of the bubble rect (CoreText Y-up).
    let bubbleBottomFromBaseline: CGFloat
    /// Horizontal offset of the label from bubble center (positive = right).
    let textShiftX: CGFloat
    /// Vertical offset of the label from bubble center (positive = down).
    let textShiftY: CGFloat
    let hasBoxDecoration: Bool

    init(
        anchorID: String,
        badgeAttributedText: NSAttributedString,
        bubbleWidth: CGFloat,
        bubbleHeight: CGFloat,
        bubbleBottomFromBaseline: CGFloat,
        textShiftX: CGFloat,
        textShiftY: CGFloat,
        hasBoxDecoration: Bool
    ) {
        self.anchorID = anchorID
        self.badgeAttributedText = badgeAttributedText
        self.bubbleWidth = bubbleWidth
        self.bubbleHeight = bubbleHeight
        self.bubbleBottomFromBaseline = bubbleBottomFromBaseline
        self.textShiftX = textShiftX
        self.textShiftY = textShiftY
        self.hasBoxDecoration = hasBoxDecoration
    }
}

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
    nonisolated private static func makeBubbleRunDelegate(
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
    static func buildAttributedChapter(
        title: String,
        content: String,
        config: ReaderTypographyConfig,
        comments: ChapterCommentsBundle? = nil,
        showComments: Bool = true,
        bilingualMode: ChapterBilingualMode = .off,
        bilingualTranslations: [Int: String] = [:]
    ) -> NSAttributedString {
        guard hasValidTypography(config) else { return NSAttributedString() }
        if config.verticalWritingEnabled {
            return VerticalTextPaginator.buildVerticalAttributedChapter(
                title: title,
                content: content,
                config: config,
                comments: comments,
                showComments: showComments
            )
        }
        let result = NSMutableAttributedString()

        let defaultAccentColor = config.resolvedAccentUIColor
        let inkColor = config.resolvedTextUIColor
        let secondaryInk = config.resolvedSecondaryUIColor
        let paperColor = config.resolvedBackgroundUIColor
        let css = config.resolvedCSS

        // Chapter Title (driven by CSS + SVG stylesheet with automatic legacy fallback)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleStyle = config.chapterTitleStyle
        let titleCSS = css.chapterTitle
        let kickerCSS = css.chapterKicker
        let baseBodyFont = config.resolvedUIFont(size: config.fontSize, weight: .regular)
        let resolvedTitleColor: UIColor = (
            titleCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? titleStyle.colorHex.flatMap { UIColor(hexString: $0) }
            ?? inkColor
        ).withAlphaComponent(titleCSS.opacity ?? 1.0)
        let titleWeight: UIFont.Weight = titleCSS.fontWeight ?? (titleStyle.isBold ? .semibold : .regular)
        func resolveTitleFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
            if titleCSS.fontFamilyName != nil || titleCSS.fontSize != nil || titleCSS.fontSizeEm != nil || titleCSS.isItalic != nil {
                return titleCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: size, fallbackWeight: weight)
            }
            if let family = titleStyle.fontFamily {
                return family.uiFont(size: size, weight: weight)
            }
            return config.resolvedUIFont(size: size, weight: weight)
        }

        if !cleanTitle.isEmpty {
            let split = (titleStyle.splitChapterNumber || titleCSS.prefersSplitHeading)
                ? ChapterTitleThemeConfig.splitHeading(cleanTitle)
                : (kicker: nil as String?, mainTitle: cleanTitle)

            if let kicker = split.kicker {
                let kickerParagraph = NSMutableParagraphStyle()
                kickerParagraph.paragraphSpacingBefore = max(0, kickerCSS.margin.top)
                kickerParagraph.paragraphSpacing = max(2, kickerCSS.margin.bottom)
                kickerParagraph.alignment = kickerCSS.textAlignment ?? titleCSS.textAlignment ?? titleStyle.alignment.nsTextAlignment
                let kickerColor = (
                    kickerCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                    ?? resolvedTitleColor
                ).withAlphaComponent(kickerCSS.opacity ?? 0.66)
                let kickerSize = kickerCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(11, config.fontSize * 0.76))
                let kickerFont = kickerCSS.fontFamilyName != nil
                    ? kickerCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: kickerSize, fallbackWeight: kickerCSS.fontWeight ?? .medium)
                    : UIFont.monospacedDigitSystemFont(ofSize: kickerSize, weight: kickerCSS.fontWeight ?? .medium)
                var kickerAttrs: [NSAttributedString.Key: Any] = [
                    .font: kickerFont,
                    .foregroundColor: kickerColor,
                    .paragraphStyle: kickerParagraph,
                    .novelChapterKickerLine: true
                ]
                if let kern = kickerCSS.letterSpacing, abs(kern) > 0.01 { kickerAttrs[.kern] = kern }
                let kickerStr = (kickerCSS.before.text ?? "") + kicker + (kickerCSS.after.text ?? "")
                result.append(NSAttributedString(string: kickerStr + "\n", attributes: kickerAttrs))
            }

            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineSpacing = max(2, (titleCSS.lineHeight.map { max(2, $0 - (config.fontSize + CGFloat(titleStyle.sizeDelta))) }) ?? 6)
            titleParagraph.paragraphSpacingBefore = split.kicker == nil
                ? max(0, titleCSS.margin.top + titleCSS.padding.top)
                : max(0, titleCSS.padding.top)
            titleParagraph.paragraphSpacing = max(4, titleCSS.margin.bottom + titleCSS.padding.bottom)
            titleParagraph.alignment = titleCSS.textAlignment ?? titleStyle.alignment.nsTextAlignment
            if titleCSS.padding.left > 0 {
                titleParagraph.firstLineHeadIndent = titleCSS.padding.left
                titleParagraph.headIndent = titleCSS.padding.left
            }
            if titleCSS.padding.right > 0 {
                titleParagraph.tailIndent = -titleCSS.padding.right
            }

            let resolvedTitleFont = resolveTitleFont(size: config.fontSize + CGFloat(titleStyle.sizeDelta), weight: titleWeight)
            var titleAttrs: [NSAttributedString.Key: Any] = [
                .font: resolvedTitleFont,
                .foregroundColor: resolvedTitleColor,
                .paragraphStyle: titleParagraph,
                .novelChapterTitleLine: true
            ]
            if let kern = titleCSS.letterSpacing, abs(kern) > 0.01 { titleAttrs[.kern] = kern }

            if let beforeText = titleCSS.before.text, !beforeText.isEmpty {
                var bAttrs = titleAttrs
                if let bc = titleCSS.before.color {
                    bAttrs[.foregroundColor] = bc.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                }
                result.append(NSAttributedString(string: beforeText, attributes: bAttrs))
            }
            result.append(NSAttributedString(string: split.mainTitle, attributes: titleAttrs))
            if let afterText = titleCSS.after.text, !afterText.isEmpty {
                var aAttrs = titleAttrs
                if let ac = titleCSS.after.color {
                    aAttrs[.foregroundColor] = ac.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                }
                result.append(NSAttributedString(string: afterText, attributes: aAttrs))
            }
            result.append(NSAttributedString(string: "\n", attributes: titleAttrs))
        }

        // Body Paragraphs
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = config.lineSpacing
        bodyParagraph.paragraphSpacing = config.paragraphSpacing
        bodyParagraph.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
        bodyParagraph.alignment = config.textAlignment.nsTextAlignment
        bodyParagraph.lineBreakMode = .byWordWrapping

        let bodyInk = inkColor
        let thoughtFont = config.resolvedUIFont(size: max(13, config.fontSize * 0.95), weight: .regular)
        let thoughtInk = bodyInk.withAlphaComponent(0.84)
        let systemFont = UIFont.monospacedDigitSystemFont(ofSize: max(13, config.fontSize * 0.90), weight: .medium)
        let poetryFont = config.resolvedUIFont(size: max(13, config.fontSize * 0.96), weight: .medium)
        let poetryInk = bodyInk.withAlphaComponent(0.92)
        let transitionFont = UIFont.systemFont(ofSize: max(11.5, config.fontSize * 0.74), weight: .semibold)
        let transitionInk = bodyInk.withAlphaComponent(0.72)

        var bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: baseBodyFont,
            .foregroundColor: bodyInk,
            .paragraphStyle: bodyParagraph
        ]
        if abs(config.letterSpacing) > 0.01 {
            bodyAttrs[.kern] = config.letterSpacing
        }

        let dialogueColor = config.dialogueColorHex.flatMap { UIColor(hexString: $0) }
        let highlighterColor: UIColor = dialogueColor
            ?? (config.resolvedIsDark
                ? UIColor(red: 0.90, green: 0.68, blue: 0.30, alpha: 1)
                : UIColor(red: 0.96, green: 0.84, blue: 0.48, alpha: 1))
        let emotionEnabled = config.immersiveEffects.emotionVolumeEnabled
        let intenseDialogueFont = config.resolvedUIFont(size: config.fontSize, weight: .semibold)
        let whisperDialogueInk = bodyInk.withAlphaComponent(config.resolvedIsDark ? 0.64 : 0.62)
        let dropCapColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) } ?? defaultAccentColor
        let compiledHighlightRules = compileHighlightRules(config.highlightRules)

        func applyEmotionVolume(to attributed: NSMutableAttributedString, sliceText: String, range: NSRange) {
            guard emotionEnabled, range.length > 0 else { return }
            switch ReaderImmersiveBlockClassifier.detectEmotionVolume(in: sliceText) {
            case .intense:
                attributed.addAttribute(.font, value: intenseDialogueFont, range: range)
            case .whisper:
                attributed.addAttribute(.foregroundColor, value: whisperDialogueInk, range: range)
                attributed.addAttribute(.kern, value: config.letterSpacing + 0.85, range: range)
            case .normal:
                break
            }
        }

        func makeImmersiveBlockParagraphStyle(for block: ReaderImmersiveBlockKind, baseSpacing: CGFloat) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            switch block {
            case .dialogueBubble(let side, let speaker, let text):
                switch config.dialogueHighlightStyle {
                case .liquidGlassBubbles:
                    style.lineSpacing = max(2, config.lineSpacing * 0.85)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    let oppositeInset = max(56, min(92, config.fontSize * 3.3))
                    let innerPad: CGFloat = 14
                    if side == .right {
                        style.firstLineHeadIndent = oppositeInset
                        style.headIndent = oppositeInset
                        style.tailIndent = -innerPad
                        style.alignment = (text.count <= 13) ? .right : .left
                    } else {
                        style.firstLineHeadIndent = innerPad
                        style.headIndent = innerPad
                        style.tailIndent = -oppositeInset
                        style.alignment = .left
                    }
                case .bookQuoteBar:
                    style.lineSpacing = max(2, config.lineSpacing * 0.90)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.5)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = 14
                    style.headIndent = 14
                    style.tailIndent = -10
                    style.alignment = .left
                case .lightNovelBox:
                    let hasSpeaker = !(speaker ?? "").isEmpty
                    style.lineSpacing = max(2, config.lineSpacing * 0.86)
                    style.paragraphSpacingBefore = hasSpeaker ? max(18, config.paragraphSpacing + 8) : max(10, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    style.firstLineHeadIndent = 15
                    style.headIndent = 15
                    style.tailIndent = -15
                    style.alignment = .left
                case .stageScript:
                    let hasSpeaker = !(speaker ?? "").isEmpty
                    let leftCol: CGFloat = hasSpeaker ? 58 : 24
                    style.lineSpacing = max(2, config.lineSpacing * 0.88)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.45)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = leftCol
                    style.headIndent = leftCol
                    style.tailIndent = -6
                    style.alignment = .left
                case .magazineInterview:
                    style.lineSpacing = max(2, config.lineSpacing * 0.88)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.6)
                    style.paragraphSpacing = max(12, baseSpacing + 6)
                    if side == .right {
                        style.firstLineHeadIndent = 30
                        style.headIndent = 30
                        style.tailIndent = -12
                    } else {
                        style.firstLineHeadIndent = 18
                        style.headIndent = 18
                        style.tailIndent = -24
                    }
                    style.alignment = .left
                case .cinemaSubtitle:
                    style.lineSpacing = max(3, config.lineSpacing * 0.92)
                    style.paragraphSpacingBefore = max(14, config.paragraphSpacing * 0.9)
                    style.paragraphSpacing = max(16, baseSpacing + 10)
                    style.firstLineHeadIndent = 16
                    style.headIndent = 16
                    style.tailIndent = -16
                    style.alignment = .center
                case .xuanPaperSeal:
                    style.lineSpacing = max(2, config.lineSpacing * 0.92)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.5)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = 26
                    style.headIndent = 26
                    style.tailIndent = -10
                    style.alignment = .left
                case .mangaWireframe:
                    style.lineSpacing = max(2, config.lineSpacing * 0.85)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    let oppositeInset = max(44, min(78, config.fontSize * 2.8))
                    let innerPad: CGFloat = 18
                    if side == .right {
                        style.firstLineHeadIndent = oppositeInset
                        style.headIndent = oppositeInset
                        style.tailIndent = -innerPad
                        style.alignment = (text.count <= 13) ? .right : .left
                    } else {
                        style.firstLineHeadIndent = innerPad
                        style.headIndent = innerPad
                        style.tailIndent = -oppositeInset
                        style.alignment = .left
                    }
                case .speakerColorRail:
                    style.lineSpacing = config.lineSpacing
                    style.paragraphSpacingBefore = max(4, config.paragraphSpacing * 0.35)
                    style.paragraphSpacing = baseSpacing
                    style.firstLineHeadIndent = 16
                    style.headIndent = 16
                    style.tailIndent = 0
                    style.alignment = config.textAlignment.nsTextAlignment
                case .textColor, .highlighterBand:
                    style.lineSpacing = config.lineSpacing
                    style.paragraphSpacing = baseSpacing
                    style.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
                    style.alignment = config.textAlignment.nsTextAlignment
                }
            case .mixedDialogue:
                style.lineSpacing = config.lineSpacing
                style.paragraphSpacing = baseSpacing
                style.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
                style.alignment = config.textAlignment.nsTextAlignment
            case .thoughtBubble:
                style.lineSpacing = max(2, config.lineSpacing * 0.85)
                style.paragraphSpacingBefore = max(7, config.paragraphSpacing * 0.55)
                style.paragraphSpacing = max(10, baseSpacing + 6)
                style.firstLineHeadIndent = 20
                style.headIndent = 20
                style.tailIndent = -20
                style.alignment = .left
            case .systemHUDCard:
                style.lineSpacing = max(2, config.lineSpacing * 0.78)
                style.paragraphSpacingBefore = max(10, config.paragraphSpacing * 0.7)
                style.paragraphSpacing = max(12, baseSpacing + 8)
                style.firstLineHeadIndent = 16
                style.headIndent = 16
                style.tailIndent = -14
                style.alignment = .left
            case .letterCard:
                style.lineSpacing = max(3, config.lineSpacing * 0.9)
                style.paragraphSpacingBefore = max(10, config.paragraphSpacing * 0.7)
                style.paragraphSpacing = max(12, baseSpacing + 8)
                style.firstLineHeadIndent = 18
                style.headIndent = 18
                style.tailIndent = -14
                style.alignment = .left
            case .poetryCard:
                style.lineSpacing = max(4, config.lineSpacing * 0.95)
                style.paragraphSpacingBefore = max(12, config.paragraphSpacing * 0.85)
                style.paragraphSpacing = max(14, baseSpacing + 10)
                style.firstLineHeadIndent = 16
                style.headIndent = 16
                style.tailIndent = -16
                style.alignment = .center
            case .sceneTransition:
                style.lineSpacing = 2
                style.paragraphSpacingBefore = max(14, config.paragraphSpacing * 0.9)
                style.paragraphSpacing = max(14, baseSpacing + 8)
                style.alignment = .center
            }
            return style
        }

        func makeStyledBodyParagraph(
            _ text: String,
            index: Int,
            style: NSMutableParagraphStyle,
            immersiveBlock: ReaderImmersiveBlockKind? = nil,
            hotIntensity: CGFloat? = nil,
            bubbleSegmentID: Int? = nil,
            applyInlineDialogueColor: Bool = true
        ) -> NSAttributedString {
            let useDropCap = (index == 0 && titleStyle.dropCapEnabled && immersiveBlock == nil && !text.isEmpty)
            let effectiveStyle: NSMutableParagraphStyle
            if useDropCap {
                effectiveStyle = style.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                effectiveStyle.firstLineHeadIndent = 0
            } else {
                effectiveStyle = style
            }
            let blockFont: UIFont
            let blockInk: UIColor
            switch immersiveBlock {
            case .thoughtBubble:
                blockFont = thoughtFont
                blockInk = thoughtInk
            case .systemHUDCard:
                blockFont = systemFont
                blockInk = bodyInk
            case .poetryCard:
                blockFont = poetryFont
                blockInk = poetryInk
            case .sceneTransition:
                blockFont = transitionFont
                blockInk = transitionInk
            case .dialogueBubble:
                blockFont = baseBodyFont
                if let dialogueColor,
                   config.dialogueHighlightStyle == .bookQuoteBar || config.dialogueHighlightStyle == .xuanPaperSeal {
                    blockInk = dialogueColor
                } else {
                    blockInk = bodyInk
                }
            case .mixedDialogue, .letterCard, nil:
                blockFont = baseBodyFont
                blockInk = bodyInk
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: blockFont,
                .foregroundColor: blockInk,
                .paragraphStyle: effectiveStyle,
                .novelParagraphIndex: index
            ]
            if let immersiveBlock {
                if case .dialogueBubble(let side, let speaker, _) = immersiveBlock {
                    attrs[.novelDialogueBubbleSide] = side.rawValue
                    if let speaker, !speaker.isEmpty {
                        attrs[.novelDialogueSpeakerName] = speaker
                    }
                    if let bubbleSegmentID {
                        attrs[.novelDialogueBubbleSegmentID] = bubbleSegmentID
                    }
                } else {
                    attrs[.novelImmersiveBlockKind] = immersiveBlock.coreTextTag
                }
            }
            if let hotIntensity {
                attrs[.novelHotCommentIntensity] = hotIntensity
            }
            if abs(config.letterSpacing) > 0.01 {
                attrs[.kern] = config.letterSpacing
            }
            let attributed = NSMutableAttributedString(string: text, attributes: attrs)
            if case .dialogueBubble = immersiveBlock {
                applyEmotionVolume(to: attributed, sliceText: text, range: NSRange(location: 0, length: attributed.length))
            } else if applyInlineDialogueColor, immersiveBlock == nil {
                if config.dialogueHighlightStyle == .highlighterBand {
                    if let regex = dialogueRegex {
                        let fullRange = NSRange(location: 0, length: (text as NSString).length)
                        for match in regex.matches(in: text, options: [], range: fullRange) {
                            attributed.addAttribute(.novelDialogueHighlighterColor, value: highlighterColor, range: match.range)
                            if let swiftRange = Range(match.range, in: text) {
                                applyEmotionVolume(to: attributed, sliceText: String(text[swiftRange]), range: match.range)
                            }
                        }
                    }
                } else {
                    if let dialogueColor {
                        applyDialogueHighlight(to: attributed, text: text, color: dialogueColor)
                    }
                    if emotionEnabled, let regex = dialogueRegex {
                        let fullRange = NSRange(location: 0, length: (text as NSString).length)
                        for match in regex.matches(in: text, options: [], range: fullRange) {
                            if let swiftRange = Range(match.range, in: text) {
                                applyEmotionVolume(to: attributed, sliceText: String(text[swiftRange]), range: match.range)
                            }
                        }
                    }
                }
            }
            if config.bionicReadingEnabled {
                let bionicBoldFont = config.resolvedUIFont(size: config.fontSize, weight: .semibold)
                for range in BionicReadingEngine.boldUTF16Ranges(in: text, strength: config.bionicStrength) {
                    attributed.addAttribute(.font, value: bionicBoldFont, range: range)
                }
            }
            if !compiledHighlightRules.isEmpty {
                applyCompiledHighlightRules(compiledHighlightRules, to: attributed, text: text)
            }
            if useDropCap, let firstChar = text.first,
               !CharacterSet.punctuationCharacters.contains(firstChar.unicodeScalars.first!) {
                let firstLen = String(firstChar).utf16.count
                attributed.addAttributes([
                    .font: resolveTitleFont(size: config.fontSize * 1.52, weight: .bold),
                    .foregroundColor: dropCapColor
                ], range: NSRange(location: 0, length: firstLen))
            }
            return attributed
        }

        /// Appends a `.mixedDialogue` paragraph as sequential narration / styled dialogue segments,
        /// returning the paragraph style & trailing newline attributes of the final segment so
        /// comment badges attach cleanly to the end of the paragraph.
        func appendMixedDialogueSegments(
            side: DialogueBubbleSide,
            speaker: String?,
            segments: [DialogueParagraphSegment],
            index: Int,
            baseSpacing: CGFloat,
            hotIntensity: CGFloat?,
            appendTrailingNewline: Bool
        ) -> (lastStyle: NSMutableParagraphStyle, lastNewlineAttrs: [NSAttributedString.Key: Any]) {
            var lastStyle = bodyParagraph
            var lastAttrs: [NSAttributedString.Key: Any] = [
                .font: baseBodyFont,
                .foregroundColor: bodyInk,
                .paragraphStyle: bodyParagraph,
                .novelParagraphIndex: index
            ]

            for (segIdx, seg) in segments.enumerated() {
                let isLastSeg = (segIdx == segments.count - 1)
                let nextIsBubble = !isLastSeg && segments[segIdx + 1].isDialogueBubble
                let segText = (isLastSeg && !appendTrailingNewline) ? seg.text : (seg.text + "\n")

                if seg.isDialogueBubble {
                    let bubbleBlock = ReaderImmersiveBlockKind.dialogueBubble(side: side, speaker: speaker, displayText: seg.text)
                    let segSpacing = isLastSeg ? baseSpacing : max(4, config.paragraphSpacing * 0.45)
                    let bStyle = makeImmersiveBlockParagraphStyle(for: bubbleBlock, baseSpacing: segSpacing)
                    result.append(makeStyledBodyParagraph(
                        segText,
                        index: index,
                        style: bStyle,
                        immersiveBlock: bubbleBlock,
                        hotIntensity: hotIntensity,
                        bubbleSegmentID: segIdx,
                        applyInlineDialogueColor: false
                    ))
                    lastStyle = bStyle
                    var bAttrs: [NSAttributedString.Key: Any] = [
                        .font: baseBodyFont,
                        .foregroundColor: bodyInk,
                        .paragraphStyle: bStyle,
                        .novelParagraphIndex: index,
                        .novelDialogueBubbleSide: side.rawValue,
                        .novelDialogueBubbleSegmentID: segIdx
                    ]
                    if let speaker, !speaker.isEmpty {
                        bAttrs[.novelDialogueSpeakerName] = speaker
                    }
                    lastAttrs = bAttrs
                } else {
                    let nStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    nStyle.paragraphSpacing = isLastSeg
                        ? baseSpacing
                        : (nextIsBubble ? max(4, config.paragraphSpacing * 0.35) : max(6, config.paragraphSpacing * 0.55))
                    result.append(makeStyledBodyParagraph(
                        segText,
                        index: index,
                        style: nStyle,
                        immersiveBlock: nil,
                        hotIntensity: hotIntensity,
                        applyInlineDialogueColor: false
                    ))
                    lastStyle = nStyle
                    lastAttrs = [
                        .font: baseBodyFont,
                        .foregroundColor: bodyInk,
                        .paragraphStyle: nStyle,
                        .novelParagraphIndex: index
                    ]
                }
            }
            return (lastStyle, lastAttrs)
        }

        let paragraphs = ChapterBodyText.paragraphs(in: content).map(\.text)

        guard !paragraphs.isEmpty else {
            result.append(NSAttributedString(string: "（本章暂无内容）", attributes: bodyAttrs))
            return result
        }

        let activeComments = showComments ? comments : nil
        let paraAnchors = activeComments?.paragraphAnchorsByIndex ?? [:]
        let godAnchors = activeComments?.godCommentsByParagraphIndex ?? [:]
        let chapterAnchor = activeComments?.chapterAnchor
        let classifications = ReaderImmersiveBlockClassifier.classify(
            paragraphs: paragraphs,
            dialogueStyle: config.dialogueHighlightStyle,
            stripDialogueQuotes: config.dialogueBubbleStripQuotes,
            effects: config.immersiveEffects
        )

        let bilingualFont = config.resolvedUIFont(size: max(11, config.fontSize * 0.86), weight: .regular)
        let bilingualParagraphStyle = NSMutableParagraphStyle()
        bilingualParagraphStyle.lineSpacing = max(2, config.lineSpacing * 0.85)
        bilingualParagraphStyle.paragraphSpacingBefore = 4
        bilingualParagraphStyle.paragraphSpacing = config.paragraphSpacing
        bilingualParagraphStyle.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 1.72 : 0
        bilingualParagraphStyle.alignment = config.textAlignment.nsTextAlignment
        bilingualParagraphStyle.lineBreakMode = .byWordWrapping

        func makeBilingualTranslationLine(_ trans: String, index: Int, appendNewline: Bool) -> NSAttributedString {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: bilingualFont,
                .foregroundColor: secondaryInk,
                .paragraphStyle: bilingualParagraphStyle,
                .novelParagraphIndex: index
            ]
            if abs(config.letterSpacing) > 0.01 {
                attrs[.kern] = config.letterSpacing * 0.86
            }
            return NSAttributedString(string: appendNewline ? (trans + "\n") : trans, attributes: attrs)
        }

        if paraAnchors.isEmpty && godAnchors.isEmpty && chapterAnchor == nil {
            for (idx, para) in paragraphs.enumerated() {
                let isLast = (idx == paragraphs.count - 1)
                let translation = (bilingualMode != .off) ? bilingualTranslations[idx] : nil

                if bilingualMode == .translatedOnly, let translation, !translation.isEmpty {
                    let line = isLast ? translation : (translation + "\n")
                    result.append(makeStyledBodyParagraph(line, index: idx, style: bodyParagraph))
                    continue
                }

                let hasBilingualBelow = (bilingualMode == .bilingual && !(translation ?? "").isEmpty)
                let activeSpacing: CGFloat = hasBilingualBelow ? 4 : config.paragraphSpacing
                if case .mixedDialogue(let side, let speaker, let segments) = classifications[idx] {
                    _ = appendMixedDialogueSegments(
                        side: side,
                        speaker: speaker,
                        segments: segments,
                        index: idx,
                        baseSpacing: activeSpacing,
                        hotIntensity: nil,
                        appendTrailingNewline: !isLast || hasBilingualBelow
                    )
                } else if let block = classifications[idx] {
                    let line = (!isLast || hasBilingualBelow) ? (block.displayText + "\n") : block.displayText
                    let bStyle = makeImmersiveBlockParagraphStyle(for: block, baseSpacing: activeSpacing)
                    result.append(makeStyledBodyParagraph(line, index: idx, style: bStyle, immersiveBlock: block))
                } else {
                    let line = (!isLast || hasBilingualBelow) ? (para + "\n") : para
                    let pStyle: NSMutableParagraphStyle
                    if hasBilingualBelow {
                        pStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                        pStyle.paragraphSpacing = 4
                    } else {
                        pStyle = bodyParagraph
                    }
                    result.append(makeStyledBodyParagraph(line, index: idx, style: pStyle))
                }
                if hasBilingualBelow, let translation {
                    result.append(makeBilingualTranslationLine(translation, index: idx, appendNewline: !isLast))
                }
            }
            return result
        }

        let cStyle = config.commentStyle
        let bubbleCSS = css.commentBubble
        let godCSS = css.godComment
        let godTagCSS = css.godCommentTag
        let godTextCSS = css.godCommentText

        let bubbleAlpha = bubbleCSS.opacity ?? CGFloat(min(max(cStyle.bubbleOpacity, 0.35), 1.0))
        let bubbleTextColor = (
            bubbleCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? defaultAccentColor
        ).withAlphaComponent(bubbleAlpha)
        let badgeFontSize = bubbleCSS.resolvedFontSize(
            baseFontSize: config.fontSize,
            fallback: max(10, config.fontSize * CGFloat(min(max(cStyle.bubbleFontScale, 0.58), 0.92)))
        )
        let badgeFont = bubbleCSS.fontFamilyName != nil
            ? bubbleCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: badgeFontSize, fallbackWeight: bubbleCSS.fontWeight ?? .semibold)
            : UIFont.monospacedDigitSystemFont(ofSize: badgeFontSize, weight: bubbleCSS.fontWeight ?? .semibold)
        let minHot = max(1, cStyle.minHotCommentCount)
        let maxParaComments = paraAnchors.values.map(\.count).max() ?? 0

        let godTagHasBox = godTagCSS.hasBoxDecoration
        let godTagPadL: CGFloat = godTagHasBox ? max(4, godTagCSS.padding.left) : 0
        let godTagPadR: CGFloat = godTagHasBox ? max(4, godTagCSS.padding.right) : 0
        var resolvedGodTagColor = (
            godTagCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? defaultAccentColor
        ).withAlphaComponent(godTagCSS.opacity ?? 1.0)
        // Safety net: if a tag has no background box, prevent invisible light-on-light / dark-on-dark ink.
        if !godTagHasBox {
            let bgSample = godCSS.backgroundColor?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                ?? godCSS.backgroundGradient?.stops.first?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                ?? paperColor
            if abs(Self.relativeLuminance(of: resolvedGodTagColor) - Self.relativeLuminance(of: bgSample)) < 0.16 {
                resolvedGodTagColor = defaultAccentColor
            }
        }
        let godTagColor = resolvedGodTagColor
        let godTagSize = godTagCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(11, config.fontSize * 0.72))
        let godTagFont = godTagCSS.fontFamilyName != nil
            ? godTagCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: godTagSize, fallbackWeight: godTagCSS.fontWeight ?? .semibold)
            : UIFont.systemFont(ofSize: godTagSize, weight: godTagCSS.fontWeight ?? .semibold)

        let godBodyColor = (
            godTextCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? secondaryInk
        ).withAlphaComponent(godTextCSS.opacity ?? 1.0)
        let godBodySize = godTextCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(12, config.fontSize * 0.80))
        let godBodyFont = godTextCSS.fontFamilyName != nil || godTextCSS.fontWeight != nil || godTextCSS.isItalic != nil
            ? godTextCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: godBodySize, fallbackWeight: godTextCSS.fontWeight ?? .regular)
            : config.resolvedUIFont(size: godBodySize, weight: .regular)

        let godParagraphStyle = NSMutableParagraphStyle()
        godParagraphStyle.lineSpacing = godTextCSS.lineHeight.map { max(2, $0 - godBodySize) } ?? max(4, config.lineSpacing * 0.65)
        godParagraphStyle.paragraphSpacing = max(6, config.paragraphSpacing + godCSS.margin.bottom + godCSS.padding.bottom)
        godParagraphStyle.paragraphSpacingBefore = max(3, godCSS.margin.top + godCSS.padding.top)
        let godLeftInset = max(8, godCSS.padding.left)
        let godRightInset = max(6, godCSS.padding.right)
        godParagraphStyle.firstLineHeadIndent = godLeftInset + godTagPadL
        godParagraphStyle.headIndent = godLeftInset
        godParagraphStyle.tailIndent = -godRightInset
        godParagraphStyle.alignment = godCSS.textAlignment ?? .left
        godParagraphStyle.lineBreakMode = .byWordWrapping

        for (idx, para) in paragraphs.enumerated() {
            let hasGodBelow = !(godAnchors[idx]?.isEmpty ?? true)
            let isLast = (idx == paragraphs.count - 1)
            let block = classifications[idx]
            let displayPara = block?.displayText ?? para

            let hotIntensity: CGFloat? = {
                guard config.immersiveEffects.hotParagraphGlowBarEnabled,
                      let anchor = paraAnchors[idx],
                      anchor.count >= max(3, minHot) else { return nil }
                let denom = max(5, maxParaComments)
                return min(1.0, max(0.32, CGFloat(anchor.count) / CGFloat(denom)))
            }()

            let paraStyle: NSMutableParagraphStyle
            let paraAttrs: [NSAttributedString.Key: Any]
            if case .mixedDialogue(let side, let speaker, let segments) = block {
                let baseSpacing = hasGodBelow ? max(4, config.paragraphSpacing * 0.35) : config.paragraphSpacing
                let appended = appendMixedDialogueSegments(
                    side: side,
                    speaker: speaker,
                    segments: segments,
                    index: idx,
                    baseSpacing: baseSpacing,
                    hotIntensity: hotIntensity,
                    appendTrailingNewline: false
                )
                paraStyle = appended.lastStyle
                var attrs = appended.lastNewlineAttrs
                if let hotIntensity {
                    attrs[.novelHotCommentIntensity] = hotIntensity
                }
                if abs(config.letterSpacing) > 0.01 {
                    attrs[.kern] = config.letterSpacing
                }
                paraAttrs = attrs
            } else {
                if let block {
                    let baseSpacing = hasGodBelow ? max(4, config.paragraphSpacing * 0.35) : config.paragraphSpacing
                    paraStyle = makeImmersiveBlockParagraphStyle(for: block, baseSpacing: baseSpacing)
                } else if hasGodBelow {
                    paraStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    paraStyle.paragraphSpacing = max(4, config.paragraphSpacing * 0.35)
                } else {
                    paraStyle = bodyParagraph
                }

                var attrs: [NSAttributedString.Key: Any] = [
                    .font: baseBodyFont,
                    .foregroundColor: bodyInk,
                    .paragraphStyle: paraStyle,
                    .novelParagraphIndex: idx
                ]
                if let block {
                    if case .dialogueBubble(let side, let speaker, _) = block {
                        attrs[.novelDialogueBubbleSide] = side.rawValue
                        if let speaker, !speaker.isEmpty {
                            attrs[.novelDialogueSpeakerName] = speaker
                        }
                    } else {
                        attrs[.novelImmersiveBlockKind] = block.coreTextTag
                    }
                }
                if let hotIntensity {
                    attrs[.novelHotCommentIntensity] = hotIntensity
                }
                if abs(config.letterSpacing) > 0.01 {
                    attrs[.kern] = config.letterSpacing
                }
                paraAttrs = attrs
                result.append(makeStyledBodyParagraph(displayPara, index: idx, style: paraStyle, immersiveBlock: block, hotIntensity: hotIntensity))
            }

            if let anchor = paraAnchors[idx], anchor.count >= minHot {
                let rawInner = (bubbleCSS.before.text ?? "") + "\(anchor.count)" + (bubbleCSS.after.text ?? "")
                let unbreakableInner = rawInner.replacingOccurrences(of: " ", with: "\u{00A0}")

                var labelAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: bubbleTextColor
                ]
                if let kern = bubbleCSS.letterSpacing, abs(kern) > 0.01 { labelAttrs[.kern] = kern }
                let labelAttrString = NSAttributedString(string: unbreakableInner, attributes: labelAttrs)
                let measureLine = CTLineCreateWithAttributedString(labelAttrString)
                var textAscent: CGFloat = 0
                var textDescent: CGFloat = 0
                var textLeading: CGFloat = 0
                let textWidth = CGFloat(CTLineGetTypographicBounds(measureLine, &textAscent, &textDescent, &textLeading))

                let metrics = bubbleCSS.resolvedCommentBubbleMetrics(
                    textWidth: textWidth,
                    ascent: textAscent,
                    descent: textDescent
                )
                let bodyCenterY = (baseBodyFont.ascender + baseBodyFont.descender) * 0.5
                let baselineShift = bubbleCSS.baselineOffset ?? 0
                let bubbleBottomFromBaseline = bodyCenterY - metrics.height * 0.5 + baselineShift
                let bubbleTopFromBaseline = bubbleBottomFromBaseline + metrics.height

                let runAscent = max(baseBodyFont.ascender, max(0, bubbleTopFromBaseline))
                let runDescent = max(-baseBodyFont.descender, max(0, -bubbleBottomFromBaseline))

                // Breakable separator before the badge (no bubble decoration) so CoreText wraps the
                // entire atomic bubble cleanly onto the next line instead of splitting across lines.
                let sepAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .paragraphStyle: paraStyle,
                    .novelCommentAnchorID: anchor.id
                ]
                result.append(NSAttributedString(string: " ", attributes: sepAttrs))

                let payload = ParagraphBubbleRunPayload(
                    anchorID: anchor.id,
                    badgeAttributedText: labelAttrString,
                    bubbleWidth: metrics.width,
                    bubbleHeight: metrics.height,
                    bubbleBottomFromBaseline: bubbleBottomFromBaseline,
                    textShiftX: metrics.textShiftX,
                    textShiftY: metrics.textShiftY,
                    hasBoxDecoration: bubbleCSS.hasBoxDecoration
                )
                let visibleToken = unbreakableInner.isEmpty ? "\u{FFFC}" : unbreakableInner
                let firstCharEnd = visibleToken.index(after: visibleToken.startIndex)
                let headStr = String(visibleToken[..<firstCharEnd])
                let tailStr = String(visibleToken[firstCharEnd...])

                var headAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: UIColor.clear,
                    .paragraphStyle: paraStyle,
                    .novelCommentBubbleKind: "paragraph",
                    .novelCommentBubblePayload: payload
                ]
                if let delegate = makeBubbleRunDelegate(width: metrics.width, ascent: runAscent, descent: runDescent) {
                    headAttrs[NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String)] = delegate
                }
                result.append(NSAttributedString(string: headStr, attributes: headAttrs))

                if !tailStr.isEmpty {
                    // Zero-width trailing chars preserve exact plain-text token ("✦15", "42") for VoiceOver/tests
                    // without adding advance width or allowing a line wrap after the bubble head.
                    var tailAttrs: [NSAttributedString.Key: Any] = [
                        .font: badgeFont,
                        .foregroundColor: UIColor.clear,
                        .paragraphStyle: paraStyle,
                        .novelCommentBubbleKind: "paragraph",
                        .novelCommentBubblePayload: payload
                    ]
                    if let zeroDelegate = makeBubbleRunDelegate(width: 0, ascent: runAscent, descent: runDescent) {
                        tailAttrs[NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String)] = zeroDelegate
                    }
                    result.append(NSAttributedString(string: tailStr, attributes: tailAttrs))
                }
            }

            if !isLast || hasGodBelow || chapterAnchor != nil {
                result.append(NSAttributedString(string: "\n", attributes: paraAttrs))
            }

            if let gods = godAnchors[idx], !gods.isEmpty {
                let defaultAfter = godTagHasBox ? "" : "｜"
                let tagText = (godTagCSS.before.text ?? "") + (godTagCSS.contentOverride ?? "神评") + (godTagCSS.after.text ?? defaultAfter)
                for (gIdx, god) in gods.enumerated() {
                    let isLastGod = (gIdx == gods.count - 1)
                    var tagAttrs: [NSAttributedString.Key: Any] = [
                        .font: godTagFont,
                        .foregroundColor: godTagColor,
                        .paragraphStyle: godParagraphStyle,
                        .novelCommentAnchorID: god.id,
                        .novelCommentBubbleKind: "god"
                    ]
                    if godTagHasBox {
                        tagAttrs[.novelGodCommentTag] = true
                    }
                    var textAttrs: [NSAttributedString.Key: Any] = [
                        .font: godBodyFont,
                        .foregroundColor: godBodyColor,
                        .paragraphStyle: godParagraphStyle,
                        .novelCommentAnchorID: god.id,
                        .novelCommentBubbleKind: "god"
                    ]
                    if let kern = godTextCSS.letterSpacing, abs(kern) > 0.01 { textAttrs[.kern] = kern }
                    result.append(NSAttributedString(string: tagText, attributes: tagAttrs))
                    if godTagHasBox,
                       let spacerDelegate = makeBubbleRunDelegate(width: godTagPadR + 6, ascent: 0, descent: 0) {
                        let spacerAttrs: [NSAttributedString.Key: Any] = [
                            .font: godBodyFont,
                            .foregroundColor: UIColor.clear,
                            .paragraphStyle: godParagraphStyle,
                            .novelCommentAnchorID: god.id,
                            .novelCommentBubbleKind: "god",
                            NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String): spacerDelegate
                        ]
                        result.append(NSAttributedString(string: "\u{FFFC}", attributes: spacerAttrs))
                    }
                    result.append(NSAttributedString(string: god.previewText, attributes: textAttrs))
                    if !isLast || !isLastGod || chapterAnchor != nil {
                        result.append(NSAttributedString(string: "\n", attributes: textAttrs))
                    }
                }
            }
        }

        if let chapterAnchor {
            let bar = cStyle.chapterBar
            if bar.isEnabled {
                let barAccent = bar.accentColorHex.flatMap { UIColor(hexString: $0) } ?? defaultAccentColor
                let barInk = bar.textColorHex.flatMap { UIColor(hexString: $0) } ?? config.resolvedTextUIColor
                let barMuted = barInk.withAlphaComponent(0.62)
                let previews = comments?.hotCommentPreviews(limit: bar.previewCount) ?? []
                let cardInset: CGFloat = bar.style == .minimalBanner ? 10 : 14

                let headerStyle = NSMutableParagraphStyle()
                headerStyle.paragraphSpacingBefore = 24
                headerStyle.paragraphSpacing = previews.isEmpty ? 6 : 10
                headerStyle.firstLineHeadIndent = cardInset
                headerStyle.headIndent = cardInset
                headerStyle.tailIndent = -cardInset
                headerStyle.lineSpacing = 2

                let headerFontSize = max(12.5, min(16, config.fontSize * 0.78))
                let titleStr = bar.resolvedHeaderTitle
                let countBadge = chapterAnchor.count > 0 ? " · \(chapterAnchor.count) 条热评" : " · 读者讨论"
                let baseHeaderAttrs: [NSAttributedString.Key: Any] = [
                    .paragraphStyle: headerStyle,
                    .novelCommentAnchorID: chapterAnchor.id,
                    .novelCommentBubbleKind: "chapter",
                    .novelChapterBarRole: "header"
                ]

                var titleAttrs = baseHeaderAttrs
                titleAttrs[.font] = UIFont.systemFont(ofSize: headerFontSize, weight: .semibold)
                titleAttrs[.foregroundColor] = barInk
                result.append(NSAttributedString(string: titleStr, attributes: titleAttrs))

                var countAttrs = baseHeaderAttrs
                countAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: max(11.5, headerFontSize - 1), weight: .medium)
                countAttrs[.foregroundColor] = barAccent
                result.append(NSAttributedString(string: countBadge, attributes: countAttrs))

                var expandAttrs = baseHeaderAttrs
                expandAttrs[.font] = UIFont.systemFont(ofSize: max(11, headerFontSize - 1.5), weight: .medium)
                expandAttrs[.foregroundColor] = barMuted
                result.append(NSAttributedString(string: "   展开全部 ›\n", attributes: expandAttrs))

                let itemFontSize = max(12, min(15.5, config.fontSize * 0.74))
                if previews.isEmpty {
                    let emptyStyle = NSMutableParagraphStyle()
                    emptyStyle.firstLineHeadIndent = cardInset
                    emptyStyle.headIndent = cardInset
                    emptyStyle.tailIndent = -cardInset
                    emptyStyle.lineSpacing = 3
                    emptyStyle.paragraphSpacing = 4
                    let hint = chapterAnchor.count > 0
                        ? "点击展开查看本章 \(chapterAnchor.count) 条热评与书友讨论 ›"
                        : "这一章很安静，点击写下你的第一条本章说 ›"
                    let emptyAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: itemFontSize, weight: .regular),
                        .foregroundColor: barMuted,
                        .paragraphStyle: emptyStyle,
                        .novelCommentAnchorID: chapterAnchor.id,
                        .novelCommentBubbleKind: "chapter",
                        .novelChapterBarRole: "item"
                    ]
                    result.append(NSAttributedString(string: hint, attributes: emptyAttrs))
                } else {
                    for (pIdx, preview) in previews.enumerated() {
                        let isLastPreview = (pIdx == previews.count - 1)
                        let itemStyle = NSMutableParagraphStyle()
                        itemStyle.firstLineHeadIndent = cardInset
                        itemStyle.headIndent = cardInset
                        itemStyle.tailIndent = -cardInset
                        itemStyle.lineSpacing = 3.5
                        itemStyle.paragraphSpacing = isLastPreview ? 4 : 6

                        let baseItemAttrs: [NSAttributedString.Key: Any] = [
                            .paragraphStyle: itemStyle,
                            .novelCommentAnchorID: chapterAnchor.id,
                            .novelCommentBubbleKind: "chapter",
                            .novelChapterBarRole: "item"
                        ]

                        if bar.showAuthorAndLikes {
                            let prefix: String
                            let prefixColor: UIColor
                            if preview.isGodComment {
                                let label = preview.author.isEmpty ? "神评" : preview.author
                                prefix = "\(label) · "
                                prefixColor = barAccent
                            } else {
                                let author = preview.author.isEmpty ? "书友" : preview.author
                                prefix = "\(author)："
                                prefixColor = barMuted
                            }
                            var authorAttrs = baseItemAttrs
                            authorAttrs[.font] = UIFont.systemFont(ofSize: max(11.5, itemFontSize - 0.5), weight: .semibold)
                            authorAttrs[.foregroundColor] = prefixColor
                            result.append(NSAttributedString(string: prefix, attributes: authorAttrs))
                        }

                        let maxLen = 58
                        let snippet = preview.content.count > maxLen
                            ? String(preview.content.prefix(maxLen)) + "…"
                            : preview.content
                        var bodyAttrs = baseItemAttrs
                        bodyAttrs[.font] = UIFont.systemFont(ofSize: itemFontSize, weight: .regular)
                        bodyAttrs[.foregroundColor] = barInk.withAlphaComponent(0.90)
                        result.append(NSAttributedString(string: snippet, attributes: bodyAttrs))

                        if bar.showAuthorAndLikes && preview.likes > 0 {
                            var likeAttrs = baseItemAttrs
                            likeAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: max(10.5, itemFontSize - 1.5), weight: .medium)
                            likeAttrs[.foregroundColor] = barMuted
                            result.append(NSAttributedString(string: "  ♥ \(preview.likes)", attributes: likeAttrs))
                        }

                        if !isLastPreview {
                            result.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
                        }
                    }
                }
            } else {
                let chapterStyle = NSMutableParagraphStyle()
                chapterStyle.paragraphSpacingBefore = 12
                chapterStyle.paragraphSpacing = 8
                chapterStyle.alignment = .center

                let label = chapterAnchor.count > 0
                    ? "〔 \(bar.resolvedHeaderTitle) · \(chapterAnchor.count) 条热评 › 〕"
                    : "〔 \(bar.resolvedHeaderTitle) · 写下本章章评 › 〕"
                let chapterAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: max(12, config.fontSize * 0.78), weight: .medium),
                    .foregroundColor: defaultAccentColor,
                    .paragraphStyle: chapterStyle,
                    .novelCommentAnchorID: chapterAnchor.id,
                    .novelCommentBubbleKind: "chapter"
                ]
                result.append(NSAttributedString(string: label, attributes: chapterAttrs))
            }
        }

        return result
    }

    static func textRenderRect(in pageSize: CGSize, config: ReaderTypographyConfig) -> CGRect {
        let width = max(40, pageSize.width - config.leftMargin - config.rightMargin)
        let height = max(60, pageSize.height - config.verticalInsetTop - config.verticalInsetBottom)
        return CGRect(x: config.leftMargin, y: config.verticalInsetTop, width: width, height: height)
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
                let firstParaLen = firstBreak.location == NSNotFound ? sliceNS.length : firstBreak.location
                if firstParaLen > 0 {
                    let firstParaRange = NSRange(location: 0, length: firstParaLen)
                    slice.enumerateAttribute(.paragraphStyle, in: firstParaRange, options: []) { value, attrRange, _ in
                        guard let style = value as? NSParagraphStyle,
                              style.firstLineHeadIndent != 0 || style.paragraphSpacingBefore != 0,
                              let mutable = style.mutableCopy() as? NSMutableParagraphStyle else {
                            return
                        }
                        let isSpecialBlock = slice.attribute(.novelDialogueBubbleSide, at: attrRange.location, effectiveRange: nil) != nil
                            || slice.attribute(.novelImmersiveBlockKind, at: attrRange.location, effectiveRange: nil) != nil
                        mutable.firstLineHeadIndent = isSpecialBlock ? style.headIndent : 0
                        mutable.paragraphSpacingBefore = 0
                        slice.addAttribute(.paragraphStyle, value: mutable, range: attrRange)
                    }
                }
            }
        }
        return slice
    }

    private static func hasValidTypography(_ config: ReaderTypographyConfig) -> Bool {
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

    private static let dialogueRegex = try? NSRegularExpression(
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

    private static func compileHighlightRules(_ rules: [HighlightRule]) -> [(HighlightRule, UIColor, NSRegularExpression)] {
        rules.compactMap { rule in
            guard rule.isEnabled,
                  let color = UIColor(hexString: rule.colorHex),
                  let regex = rule.compiledExpression() else { return nil }
            return (rule, color, regex)
        }
    }

    private static func applyCompiledHighlightRules(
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

    private nonisolated static func relativeLuminance(of color: UIColor) -> CGFloat {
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
