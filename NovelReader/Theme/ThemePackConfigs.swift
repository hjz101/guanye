import Foundation
import SwiftUI

enum CommentBubbleStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case brackets
    case capsule
    case stamp
    case minimal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .brackets: return "古籍括弧"
        case .capsule: return "圆角胶囊"
        case .stamp: return "方形印章"
        case .minimal: return "极简角标"
        }
    }
}

enum GodCommentCardStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case accentBar
    case tintedCard
    case classicBox

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .accentBar: return "竖线引用"
        case .tintedCard: return "淡底卡片"
        case .classicBox: return "古籍批注框"
        }
    }
}

enum ChapterCommentBarStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case liquidGlass
    case frostedCard
    case paperCard
    case minimalBanner

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .liquidGlass: return "液态玻璃"
        case .frostedCard: return "磨砂卡片"
        case .paperCard: return "纸面卡片"
        case .minimalBanner: return "极简横条"
        }
    }
}

/// Customizable chapter-end "本章说" glass bar that previews top hot comments inline and expands on tap.
struct ChapterCommentBarThemeConfig: Codable, Hashable, Sendable {
    var isEnabled: Bool
    var style: ChapterCommentBarStyle
    var previewCount: Int
    var cornerRadius: Double
    var fillOpacity: Double
    var fillColorHex: String?
    var borderColorHex: String?
    var borderWidth: Double
    var accentColorHex: String?
    var textColorHex: String?
    var showAuthorAndLikes: Bool
    var headerTitle: String?
    var decorationSVG: String?
    var customCSS: String?

    init(
        isEnabled: Bool = true,
        style: ChapterCommentBarStyle = .liquidGlass,
        previewCount: Int = 3,
        cornerRadius: Double = 18,
        fillOpacity: Double = 0.62,
        fillColorHex: String? = nil,
        borderColorHex: String? = nil,
        borderWidth: Double = 0.8,
        accentColorHex: String? = nil,
        textColorHex: String? = nil,
        showAuthorAndLikes: Bool = true,
        headerTitle: String? = nil,
        decorationSVG: String? = nil,
        customCSS: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.style = style
        self.previewCount = min(max(previewCount, 0), 5)
        self.cornerRadius = min(max(cornerRadius, 6), 28)
        self.fillOpacity = min(max(fillOpacity, 0.08), 1.0)
        self.fillColorHex = fillColorHex
        self.borderColorHex = borderColorHex
        self.borderWidth = min(max(borderWidth, 0.0), 2.5)
        self.accentColorHex = accentColorHex
        self.textColorHex = textColorHex
        self.showAuthorAndLikes = showAuthorAndLikes
        self.headerTitle = headerTitle
        self.decorationSVG = decorationSVG
        self.customCSS = customCSS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        style = decodeLenientEnum(ChapterCommentBarStyle.self, c, key: .style, fallback: .liquidGlass)
        let rawCount = try c.decodeIfPresent(Int.self, forKey: .previewCount) ?? 3
        previewCount = min(max(rawCount, 0), 5)
        cornerRadius = clampedThemeDouble(c, key: .cornerRadius, fallback: 18, min: 6, max: 28)
        fillOpacity = clampedThemeDouble(c, key: .fillOpacity, fallback: 0.62, min: 0.08, max: 1.0)
        fillColorHex = try c.decodeIfPresent(String.self, forKey: .fillColorHex)
        borderColorHex = try c.decodeIfPresent(String.self, forKey: .borderColorHex)
        borderWidth = clampedThemeDouble(c, key: .borderWidth, fallback: 0.8, min: 0.0, max: 2.5)
        accentColorHex = try c.decodeIfPresent(String.self, forKey: .accentColorHex)
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        showAuthorAndLikes = try c.decodeIfPresent(Bool.self, forKey: .showAuthorAndLikes) ?? true
        if let rawTitle = try c.decodeIfPresent(String.self, forKey: .headerTitle) {
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            headerTitle = trimmed.isEmpty ? nil : String(trimmed.prefix(16))
        } else {
            headerTitle = nil
        }
        decorationSVG = try c.decodeIfPresent(String.self, forKey: .decorationSVG)
        customCSS = try c.decodeIfPresent(String.self, forKey: .customCSS)
    }

    var resolvedHeaderTitle: String {
        let trimmed = headerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "本章说" : trimmed
    }

    static let `default` = ChapterCommentBarThemeConfig()
}


struct ReaderPaperThemeConfig: Codable, Hashable, Sendable {
    var backgroundImageFilename: String?
    var darkBackgroundImageFilename: String?
    var backgroundBlur: Double
    var backgroundTileMode: Bool
    var backgroundOverlayOpacity: Double
    var texture: ReaderPaperTexture
    var textureIntensity: Double
    var linkPaperColors: Bool
    var lightBackgroundHex: String?
    var lightTextHex: String?
    var darkBackgroundHex: String?
    var darkTextHex: String?
    var dialogueColorHex: String?
    var dialogueHighlightStyle: DialogueHighlightStyle
    var dialogueBubbleStripQuotes: Bool
    var immersiveEffects: ImmersiveReadingEffectsConfig
    var ttsHighlightStyle: TTSHighlightStyle
    var ttsHighlightHex: String?

    init(
        backgroundImageFilename: String? = nil,
        darkBackgroundImageFilename: String? = nil,
        backgroundBlur: Double = 0,
        backgroundTileMode: Bool = false,
        backgroundOverlayOpacity: Double = 0.65,
        texture: ReaderPaperTexture = .none,
        textureIntensity: Double = 0.45,
        linkPaperColors: Bool = false,
        lightBackgroundHex: String? = nil,
        lightTextHex: String? = nil,
        darkBackgroundHex: String? = nil,
        darkTextHex: String? = nil,
        dialogueColorHex: String? = nil,
        dialogueHighlightStyle: DialogueHighlightStyle = .textColor,
        dialogueBubbleStripQuotes: Bool = true,
        immersiveEffects: ImmersiveReadingEffectsConfig = .default,
        ttsHighlightStyle: TTSHighlightStyle = .tintPill,
        ttsHighlightHex: String? = nil
    ) {
        self.backgroundImageFilename = backgroundImageFilename
        self.darkBackgroundImageFilename = darkBackgroundImageFilename
        self.backgroundBlur = backgroundBlur
        self.backgroundTileMode = backgroundTileMode
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.texture = texture
        self.textureIntensity = textureIntensity
        self.linkPaperColors = linkPaperColors
        self.lightBackgroundHex = lightBackgroundHex
        self.lightTextHex = lightTextHex
        self.darkBackgroundHex = darkBackgroundHex
        self.darkTextHex = darkTextHex
        self.dialogueColorHex = dialogueColorHex
        self.dialogueHighlightStyle = dialogueHighlightStyle
        self.dialogueBubbleStripQuotes = dialogueBubbleStripQuotes
        self.immersiveEffects = immersiveEffects
        self.ttsHighlightStyle = ttsHighlightStyle
        self.ttsHighlightHex = ttsHighlightHex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        darkBackgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .darkBackgroundImageFilename)
        backgroundBlur = clampedThemeDouble(c, key: .backgroundBlur, fallback: 0, max: 100)
        backgroundTileMode = try c.decodeIfPresent(Bool.self, forKey: .backgroundTileMode) ?? false
        backgroundOverlayOpacity = clampedThemePercentage(c, key: .backgroundOverlayOpacity, fallback: 0.65)
        texture = decodeLenientEnum(ReaderPaperTexture.self, c, key: .texture, fallback: .none)
        textureIntensity = clampedThemePercentage(c, key: .textureIntensity, fallback: 0.45)
        linkPaperColors = try c.decodeIfPresent(Bool.self, forKey: .linkPaperColors) ?? false
        lightBackgroundHex = try c.decodeIfPresent(String.self, forKey: .lightBackgroundHex)
        lightTextHex = try c.decodeIfPresent(String.self, forKey: .lightTextHex)
        darkBackgroundHex = try c.decodeIfPresent(String.self, forKey: .darkBackgroundHex)
        darkTextHex = try c.decodeIfPresent(String.self, forKey: .darkTextHex)
        dialogueColorHex = try c.decodeIfPresent(String.self, forKey: .dialogueColorHex)
        dialogueHighlightStyle = decodeLenientEnum(DialogueHighlightStyle.self, c, key: .dialogueHighlightStyle, fallback: .textColor)
        dialogueBubbleStripQuotes = try c.decodeIfPresent(Bool.self, forKey: .dialogueBubbleStripQuotes) ?? true
        immersiveEffects = (try? c.decodeIfPresent(ImmersiveReadingEffectsConfig.self, forKey: .immersiveEffects)) ?? .default
        ttsHighlightStyle = decodeLenientEnum(TTSHighlightStyle.self, c, key: .ttsHighlightStyle, fallback: .tintPill)
        ttsHighlightHex = try c.decodeIfPresent(String.self, forKey: .ttsHighlightHex)
    }

    func resolvedBackgroundImageFilename(isDark: Bool) -> String? {
        if isDark, let darkImg = darkBackgroundImageFilename, !darkImg.isEmpty {
            return darkImg
        }
        if let lightImg = backgroundImageFilename, !lightImg.isEmpty {
            return lightImg
        }
        return nil
    }

    func resolvedPaperHexPair(isDark: Bool) -> (backgroundHex: String, textHex: String)? {
        guard linkPaperColors else { return nil }
        if isDark {
            guard let bg = darkBackgroundHex, !bg.isEmpty,
                  let txt = darkTextHex, !txt.isEmpty else { return nil }
            return (bg, txt)
        } else {
            guard let bg = lightBackgroundHex, !bg.isEmpty,
                  let txt = lightTextHex, !txt.isEmpty else { return nil }
            return (bg, txt)
        }
    }

    static let `default` = ReaderPaperThemeConfig()
}

struct ChapterTitleThemeConfig: Codable, Hashable, Sendable {
    var alignment: ChapterTitleAlignment
    var sizeDelta: Double
    var colorHex: String?
    var decoration: ChapterTitleDecoration
    var topSpacing: Double
    var bottomSpacing: Double
    var splitChapterNumber: Bool
    var fontFamily: ReaderFontFamily?
    var isBold: Bool
    var dropCapEnabled: Bool

    init(
        alignment: ChapterTitleAlignment = .left,
        sizeDelta: Double = 4,
        colorHex: String? = nil,
        decoration: ChapterTitleDecoration = .none,
        topSpacing: Double = 4,
        bottomSpacing: Double = 18,
        splitChapterNumber: Bool = false,
        fontFamily: ReaderFontFamily? = nil,
        isBold: Bool = true,
        dropCapEnabled: Bool = false
    ) {
        self.alignment = alignment
        self.sizeDelta = sizeDelta
        self.colorHex = colorHex
        self.decoration = decoration
        self.topSpacing = topSpacing
        self.bottomSpacing = bottomSpacing
        self.splitChapterNumber = splitChapterNumber
        self.fontFamily = fontFamily
        self.isBold = isBold
        self.dropCapEnabled = dropCapEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alignment = decodeLenientEnum(ChapterTitleAlignment.self, c, key: .alignment, fallback: .left)
        sizeDelta = clampedThemeDouble(c, key: .sizeDelta, fallback: 4, min: -20, max: 40)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        decoration = decodeLenientEnum(ChapterTitleDecoration.self, c, key: .decoration, fallback: .none)
        topSpacing = clampedThemeDouble(c, key: .topSpacing, fallback: 4, max: 120)
        bottomSpacing = clampedThemeDouble(c, key: .bottomSpacing, fallback: 18, max: 100)
        splitChapterNumber = try c.decodeIfPresent(Bool.self, forKey: .splitChapterNumber) ?? false
        fontFamily = try? c.decodeIfPresent(ReaderFontFamily.self, forKey: .fontFamily)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? true
        dropCapEnabled = try c.decodeIfPresent(Bool.self, forKey: .dropCapEnabled) ?? false
    }

    private static let headingSplitRegex = try? NSRegularExpression(
        pattern: #"^(第\s*[0-9一二三四五六七八九十百千万零两〇]+\s*[章节回卷集部话篇]|Chapter\s*\d+|卷[0-9一二三四五六七八九十]+)\s*[:：\-—·\s]+\s*(.+)$"#,
        options: [.caseInsensitive]
    )

    /// Splits `"第十二章 灰雾之上"` / `"第12回：山雨欲来"` into `(kicker: "第十二章", mainTitle: "灰雾之上")`.
    static func splitHeading(_ rawTitle: String) -> (kicker: String?, mainTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, "") }
        if let regex = Self.headingSplitRegex,
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r1 = Range(match.range(at: 1), in: trimmed),
           let r2 = Range(match.range(at: 2), in: trimmed) {
            let kicker = String(trimmed[r1]).trimmingCharacters(in: .whitespaces)
            let main = String(trimmed[r2]).trimmingCharacters(in: .whitespaces)
            if !kicker.isEmpty && !main.isEmpty {
                return (kicker, main)
            }
        }
        return (nil, trimmed)
    }

    static let `default` = ChapterTitleThemeConfig()
}

struct CommentStyleThemeConfig: Codable, Hashable, Sendable {
    var bubbleStyle: CommentBubbleStyle
    var bubbleFillHex: String?
    var bubbleTextHex: String?
    var bubbleBorderHex: String?
    var bubbleCornerRadius: Double
    var bubbleFontScale: Double
    var bubbleOpacity: Double
    var bubbleShowIcon: Bool
    var minHotCommentCount: Int
    var godCommentStyle: GodCommentCardStyle
    /// Maximum display lines for inline god-comment cards (`0` = unlimited, `1...6` = clamped line count).
    var godCommentMaxLines: Int
    /// Maximum number of god-comment cards displayed per paragraph (`1...5`, default `1`).
    var godCommentMaxCount: Int
    var chapterBar: ChapterCommentBarThemeConfig
    /// Overall scale multiplier for the paragraph comment bubble (`0.5...2.5`, default `1.0`).
    var bubbleScale: Double
    /// Explicit bubble width in pt (`0` = auto fit text + padding, else `12...120`).
    var bubbleWidth: Double
    /// Explicit bubble height in pt (`0` = auto fit text + padding, else `12...96`).
    var bubbleHeight: Double
    /// Explicit text font size in pt inside the bubble (`0` = auto/CSS/fontScale, else `6...36`).
    var bubbleTextSize: Double
    /// Horizontal offset of the text inside the bubble in pt (`-36...36`, positive = right).
    var bubbleTextOffsetX: Double
    /// Vertical offset of the text inside the bubble in pt (`-36...36`, positive = down).
    var bubbleTextOffsetY: Double
    /// Vertical alignment offset of the entire bubble relative to the body line (`-16...16`, positive = up).
    var bubbleBaselineOffset: Double

    init(
        bubbleStyle: CommentBubbleStyle = .brackets,
        bubbleFillHex: String? = nil,
        bubbleTextHex: String? = nil,
        bubbleBorderHex: String? = nil,
        bubbleCornerRadius: Double = 7,
        bubbleFontScale: Double = 0.72,
        bubbleOpacity: Double = 1.0,
        bubbleShowIcon: Bool = false,
        minHotCommentCount: Int = 1,
        godCommentStyle: GodCommentCardStyle = .accentBar,
        godCommentMaxLines: Int = 0,
        godCommentMaxCount: Int = 1,
        chapterBar: ChapterCommentBarThemeConfig = .default,
        bubbleScale: Double = 1.0,
        bubbleWidth: Double = 0,
        bubbleHeight: Double = 0,
        bubbleTextSize: Double = 0,
        bubbleTextOffsetX: Double = 0,
        bubbleTextOffsetY: Double = 0,
        bubbleBaselineOffset: Double = 0
    ) {
        self.bubbleStyle = bubbleStyle
        self.bubbleFillHex = bubbleFillHex
        self.bubbleTextHex = bubbleTextHex
        self.bubbleBorderHex = bubbleBorderHex
        self.bubbleCornerRadius = bubbleCornerRadius
        self.bubbleFontScale = bubbleFontScale
        self.bubbleOpacity = bubbleOpacity
        self.bubbleShowIcon = bubbleShowIcon
        self.minHotCommentCount = minHotCommentCount
        self.godCommentStyle = godCommentStyle
        self.godCommentMaxLines = min(max(godCommentMaxLines, 0), 6)
        self.godCommentMaxCount = min(max(godCommentMaxCount, 1), 5)
        self.chapterBar = chapterBar
        self.bubbleScale = bubbleScale
        self.bubbleWidth = bubbleWidth
        self.bubbleHeight = bubbleHeight
        self.bubbleTextSize = bubbleTextSize
        self.bubbleTextOffsetX = bubbleTextOffsetX
        self.bubbleTextOffsetY = bubbleTextOffsetY
        self.bubbleBaselineOffset = bubbleBaselineOffset
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bubbleStyle = decodeLenientEnum(CommentBubbleStyle.self, c, key: .bubbleStyle, fallback: .brackets)
        bubbleFillHex = try c.decodeIfPresent(String.self, forKey: .bubbleFillHex)
        bubbleTextHex = try c.decodeIfPresent(String.self, forKey: .bubbleTextHex)
        bubbleBorderHex = try c.decodeIfPresent(String.self, forKey: .bubbleBorderHex)
        bubbleCornerRadius = clampedThemeDouble(c, key: .bubbleCornerRadius, fallback: 7, max: 100)
        bubbleFontScale = clampedThemeDouble(c, key: .bubbleFontScale, fallback: 0.72, min: 0.2, max: 3)
        bubbleOpacity = clampedThemePercentage(c, key: .bubbleOpacity, fallback: 1.0)
        bubbleShowIcon = try c.decodeIfPresent(Bool.self, forKey: .bubbleShowIcon) ?? false
        minHotCommentCount = try c.decodeIfPresent(Int.self, forKey: .minHotCommentCount) ?? 1
        godCommentStyle = decodeLenientEnum(GodCommentCardStyle.self, c, key: .godCommentStyle, fallback: .accentBar)
        if let rawMaxLines = try c.decodeIfPresent(Int.self, forKey: .godCommentMaxLines) {
            godCommentMaxLines = min(max(rawMaxLines, 0), 6)
        } else {
            godCommentMaxLines = 0
        }
        if let rawMaxCount = try c.decodeIfPresent(Int.self, forKey: .godCommentMaxCount) {
            godCommentMaxCount = min(max(rawMaxCount, 1), 5)
        } else {
            godCommentMaxCount = 1
        }
        chapterBar = (try? c.decodeIfPresent(ChapterCommentBarThemeConfig.self, forKey: .chapterBar)) ?? .default
        bubbleScale = clampedThemeDouble(c, key: .bubbleScale, fallback: 1.0, min: 0.5, max: 2.5)
        bubbleWidth = clampedThemeDouble(c, key: .bubbleWidth, fallback: 0, min: 0, max: 120)
        bubbleHeight = clampedThemeDouble(c, key: .bubbleHeight, fallback: 0, min: 0, max: 96)
        bubbleTextSize = clampedThemeDouble(c, key: .bubbleTextSize, fallback: 0, min: 0, max: 36)
        bubbleTextOffsetX = clampedThemeDouble(c, key: .bubbleTextOffsetX, fallback: 0, min: -36, max: 36)
        bubbleTextOffsetY = clampedThemeDouble(c, key: .bubbleTextOffsetY, fallback: 0, min: -36, max: 36)
        bubbleBaselineOffset = clampedThemeDouble(c, key: .bubbleBaselineOffset, fallback: 0, min: -16, max: 16)
    }

    var hasCustomBubbleGeometry: Bool {
        abs(bubbleScale - 1.0) > 0.005 ||
        bubbleWidth > 0.5 ||
        bubbleHeight > 0.5 ||
        bubbleTextSize > 0.5 ||
        abs(bubbleTextOffsetX) > 0.05 ||
        abs(bubbleTextOffsetY) > 0.05 ||
        abs(bubbleBaselineOffset) > 0.05
    }

    static let `default` = CommentStyleThemeConfig()
}

/// Forward-compatible icon slot override schema supporting 4-state bottom-tab icons
/// (`default`, `selected`, `dark`, `darkSelected`) with automatic graceful fallback.
