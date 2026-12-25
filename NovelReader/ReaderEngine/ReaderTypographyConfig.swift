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
    let singleColumnWidthMode: ReaderSingleColumnWidthMode
    let bionicReadingEnabled: Bool
    let bionicStrength: Double
    let verticalWritingEnabled: Bool
    let panguSpacingEnabled: Bool
    let punctuationCompressionEnabled: Bool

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
        singleColumnWidthMode: ReaderSingleColumnWidthMode = .comfortable,
        bionicReadingEnabled: Bool = false,
        bionicStrength: Double = 0.45,
        verticalWritingEnabled: Bool = false,
        panguSpacingEnabled: Bool = true,
        punctuationCompressionEnabled: Bool = true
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
        self.singleColumnWidthMode = singleColumnWidthMode
        self.bionicReadingEnabled = bionicReadingEnabled
        self.bionicStrength = bionicStrength
        self.verticalWritingEnabled = verticalWritingEnabled
        self.panguSpacingEnabled = panguSpacingEnabled
        self.punctuationCompressionEnabled = punctuationCompressionEnabled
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

