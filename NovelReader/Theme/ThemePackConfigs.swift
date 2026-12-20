import Foundation
import SwiftUI
import UIKit

// MARK: - Tolerant decoding helpers for untrusted theme manifests

/// `decodeIfPresent(Enum.self)` throws on an unknown rawValue. Reading a raw string first
/// keeps one third-party enum value from wiping every custom theme on disk.
func decodeLenientEnum<K: CodingKey, E: RawRepresentable & Decodable>(
    _ type: E.Type,
    _ c: KeyedDecodingContainer<K>,
    key: K,
    fallback: E
) -> E where E.RawValue: Decodable {
    guard let _ = try? c.decodeIfPresent(E.RawValue.self, forKey: key) else { return fallback }
    return (try? c.decode(type, forKey: key)) ?? fallback
}

/// Theme JSON is user-editable and third-party packs are common. Clamp finite numbers to
/// sane bounds so malformed values cannot trap Swift integer conversions or CoreImage filters.
func clampedThemeDouble<K: CodingKey>(
    _ c: KeyedDecodingContainer<K>,
    key: K,
    fallback: Double,
    min: Double = 0,
    max: Double = 100
) -> Double {
    guard let raw = try? c.decodeIfPresent(Double.self, forKey: key), raw.isFinite else { return fallback }
    return Swift.max(min, Swift.min(max, raw))
}

func clampedThemePercentage<K: CodingKey>(
    _ c: KeyedDecodingContainer<K>,
    key: K,
    fallback: Double
) -> Double {
    guard let raw = try? c.decodeIfPresent(Double.self, forKey: key), raw.isFinite else { return fallback }
    return Swift.max(0, Swift.min(1, raw))
}

// MARK: - Appearance & Paper Texture Enums

enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "始终浅色"
        case .dark: return "始终深色"
        }
    }

    var shortName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ReaderPaperTexture: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case xuanPaper
    case kraft
    case parchment
    case gridJournal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无纹理"
        case .xuanPaper: return "宣纸纤维"
        case .kraft: return "牛皮纸"
        case .parchment: return "羊皮古卷"
        case .gridJournal: return "护眼方格"
        }
    }

    var deterministicSeed: UInt64 {
        switch self {
        case .none: return 1
        case .xuanPaper: return 0xA11CE501
        case .kraft: return 0xB00C2A47
        case .parchment: return 0xC4A917E3
        case .gridJournal: return 0xD77F0091
        }
    }
}

// MARK: - Sub-Configs

enum ChapterTitleAlignment: String, CaseIterable, Identifiable, Codable, Sendable {
    case left
    case center

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: return "左对齐"
        case .center: return "居中"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        self == .center ? .center : .left
    }
}

enum ChapterTitleDecoration: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case thinLine
    case doubleBookLine
    case cinnabarStamp
    case bannerTint
    case diamondOrnament

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无装饰"
        case .thinLine: return "极简细线"
        case .doubleBookLine: return "古籍双线"
        case .cinnabarStamp: return "朱砂印记"
        case .bannerTint: return "淡底色带"
        case .diamondOrnament: return "居中菱纹"
        }
    }
}

enum TTSHighlightStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case tintPill
    case underline
    case leftBar

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tintPill: return "柔光底块"
        case .underline: return "底部细线"
        case .leftBar: return "左侧墨条"
        }
    }
}

enum DialogueHighlightStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case textColor
    case liquidGlassBubbles
    case bookQuoteBar
    case highlighterBand
    case lightNovelBox
    case stageScript
    case magazineInterview
    case cinemaSubtitle
    case xuanPaperSeal
    case mangaWireframe
    case speakerColorRail

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .textColor: return "文字染色"
        case .liquidGlassBubbles: return "微信液态气泡"
        case .bookQuoteBar: return "书卷引文条"
        case .highlighterBand: return "手账荧光划亮"
        case .lightNovelBox: return "轻小说台词框"
        case .stageScript: return "舞台剧本式"
        case .magazineInterview: return "杂志访谈式"
        case .cinemaSubtitle: return "电影字幕风"
        case .xuanPaperSeal: return "宣纸朱印风"
        case .mangaWireframe: return "轻漫分镜框"
        case .speakerColorRail: return "极简色道轨"
        }
    }

    var subtitle: String {
        switch self {
        case .textColor: return "保留正文流 · 仅对话文字染色"
        case .liquidGlassBubbles: return "左右错落 · 液态玻璃聊天气泡"
        case .bookQuoteBar: return "左侧细竖线 · 暖纸淡底零出戏"
        case .highlighterBand: return "下半字荧光笔刷 · 原位零重排"
        case .lightNovelBox: return "通栏轻玻璃框 · 悬浮角色胶囊"
        case .stageScript: return "左栏角色名 · 「」台词缩进"
        case .magazineInterview: return "细描边轻错落 · 极简刊物留白"
        case .cinemaSubtitle: return "居中暖光晕 · 电影台词呼吸感"
        case .xuanPaperSeal: return "行首朱砂小圆印 · 古籍宣纸韵"
        case .mangaWireframe: return "细线漫框尖角 · 轻漫分镜节奏"
        case .speakerColorRail: return "页边角色色点轨 · 纯书版不移位"
        }
    }

    /// Whether this style promotes dialogue paragraphs into dedicated visual containers/blocks
    /// via `ReaderImmersiveBlockClassifier` (all styles except inline `.textColor` & `.highlighterBand`).
    var usesBlockContainer: Bool {
        switch self {
        case .textColor, .highlighterBand:
            return false
        default:
            return true
        }
    }

    /// Whether stripping outer quotation marks (`“”`) makes sense for this style.
    var supportsStripQuotes: Bool {
        switch self {
        case .liquidGlassBubbles, .lightNovelBox, .stageScript, .magazineInterview, .cinemaSubtitle, .mangaWireframe:
            return true
        case .textColor, .bookQuoteBar, .highlighterBand, .xuanPaperSeal, .speakerColorRail:
            return false
        }
    }
}

/// Optional Liquid Glass contextual typesetting enhancements for immersive novel reading.
struct ImmersiveReadingEffectsConfig: Codable, Hashable, Sendable {
    var thoughtBubblesEnabled: Bool
    var systemAndLetterCardsEnabled: Bool
    var poetryCardsEnabled: Bool
    var sceneTransitionDividersEnabled: Bool
    var hotParagraphGlowBarEnabled: Bool
    var emotionVolumeEnabled: Bool

    init(
        thoughtBubblesEnabled: Bool = false,
        systemAndLetterCardsEnabled: Bool = false,
        poetryCardsEnabled: Bool = false,
        sceneTransitionDividersEnabled: Bool = false,
        hotParagraphGlowBarEnabled: Bool = false,
        emotionVolumeEnabled: Bool = false
    ) {
        self.thoughtBubblesEnabled = thoughtBubblesEnabled
        self.systemAndLetterCardsEnabled = systemAndLetterCardsEnabled
        self.poetryCardsEnabled = poetryCardsEnabled
        self.sceneTransitionDividersEnabled = sceneTransitionDividersEnabled
        self.hotParagraphGlowBarEnabled = hotParagraphGlowBarEnabled
        self.emotionVolumeEnabled = emotionVolumeEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thoughtBubblesEnabled = try c.decodeIfPresent(Bool.self, forKey: .thoughtBubblesEnabled) ?? false
        systemAndLetterCardsEnabled = try c.decodeIfPresent(Bool.self, forKey: .systemAndLetterCardsEnabled) ?? false
        poetryCardsEnabled = try c.decodeIfPresent(Bool.self, forKey: .poetryCardsEnabled) ?? false
        sceneTransitionDividersEnabled = try c.decodeIfPresent(Bool.self, forKey: .sceneTransitionDividersEnabled) ?? false
        hotParagraphGlowBarEnabled = try c.decodeIfPresent(Bool.self, forKey: .hotParagraphGlowBarEnabled) ?? false
        emotionVolumeEnabled = try c.decodeIfPresent(Bool.self, forKey: .emotionVolumeEnabled) ?? false
    }

    var anyEnabled: Bool {
        thoughtBubblesEnabled || systemAndLetterCardsEnabled || poetryCardsEnabled
            || sceneTransitionDividersEnabled || hotParagraphGlowBarEnabled || emotionVolumeEnabled
    }

    var allEnabled: Bool {
        thoughtBubblesEnabled && systemAndLetterCardsEnabled && poetryCardsEnabled
            && sceneTransitionDividersEnabled && hotParagraphGlowBarEnabled && emotionVolumeEnabled
    }

    static let `default` = ImmersiveReadingEffectsConfig()
    static let allOn = ImmersiveReadingEffectsConfig(
        thoughtBubblesEnabled: true,
        systemAndLetterCardsEnabled: true,
        poetryCardsEnabled: true,
        sceneTransitionDividersEnabled: true,
        hotParagraphGlowBarEnabled: true,
        emotionVolumeEnabled: true
    )
}

enum LiquidGlassMaterialStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case clear
    case regular
    case frosted
    case solid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .clear: return "清透无底玻璃"
        case .regular: return "标准液态玻璃"
        case .frosted: return "柔雾磨砂"
        case .solid: return "实体高对比"
        }
    }
}

enum ThemeTitleFontStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case systemModern
    case bookSerif
    case rounded

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .systemModern: return "现代无衬线"
        case .bookSerif: return "书房宋体"
        case .rounded: return "圆润柔和"
        }
    }
}

enum ThemeListDensity: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case standard
    case airy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .airy: return "舒展"
        }
    }

    var rowVerticalPadding: CGFloat {
        switch self {
        case .compact: return 9
        case .standard: return 13
        case .airy: return 16
        }
    }
}

enum ReaderHeaderFooterStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case minimal
    case glassCapsule

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .minimal: return "极简无框"
        case .glassCapsule: return "液态微胶囊"
        }
    }
}

enum ReaderProgressBarStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case hairline
    case chapterTicks
    case hidden

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hairline: return "发丝细线"
        case .chapterTicks: return "章节刻度"
        case .hidden: return "隐藏"
        }
    }
}

enum ReaderTextAlignmentMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case justified
    case leading

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .justified: return "两端对齐"
        case .leading: return "左对齐"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        self == .leading ? .left : .justified
    }
}

enum ReaderMarginSlot: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case bookTitle
    case chapterTitle
    case progressPercent
    case pageNumber
    case time
    case battery
    case timeAndBattery

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "留空"
        case .bookTitle: return "书名"
        case .chapterTitle: return "章节名"
        case .progressPercent: return "进度 %"
        case .pageNumber: return "页码"
        case .time: return "时间"
        case .battery: return "电量"
        case .timeAndBattery: return "时间+电量"
        }
    }
}

struct ReaderHeaderFooterConfig: Codable, Hashable, Sendable {
    var headerLeft: ReaderMarginSlot
    var headerCenter: ReaderMarginSlot
    var headerRight: ReaderMarginSlot
    var footerLeft: ReaderMarginSlot
    var footerCenter: ReaderMarginSlot
    var footerRight: ReaderMarginSlot
    var fontSize: Double
    var opacity: Double
    var showHeaderDivider: Bool
    var chromeStyle: ReaderHeaderFooterStyle
    var progressBarStyle: ReaderProgressBarStyle

    init(
        headerLeft: ReaderMarginSlot = .chapterTitle,
        headerCenter: ReaderMarginSlot = .none,
        headerRight: ReaderMarginSlot = .none,
        footerLeft: ReaderMarginSlot = .progressPercent,
        footerCenter: ReaderMarginSlot = .timeAndBattery,
        footerRight: ReaderMarginSlot = .pageNumber,
        fontSize: Double = 11.5,
        opacity: Double = 0.55,
        showHeaderDivider: Bool = false,
        chromeStyle: ReaderHeaderFooterStyle = .minimal,
        progressBarStyle: ReaderProgressBarStyle = .hairline
    ) {
        self.headerLeft = headerLeft
        self.headerCenter = headerCenter
        self.headerRight = headerRight
        self.footerLeft = footerLeft
        self.footerCenter = footerCenter
        self.footerRight = footerRight
        self.fontSize = fontSize
        self.opacity = opacity
        self.showHeaderDivider = showHeaderDivider
        self.chromeStyle = chromeStyle
        self.progressBarStyle = progressBarStyle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headerLeft = decodeLenientEnum(ReaderMarginSlot.self, c, key: .headerLeft, fallback: .chapterTitle)
        headerCenter = decodeLenientEnum(ReaderMarginSlot.self, c, key: .headerCenter, fallback: .none)
        headerRight = decodeLenientEnum(ReaderMarginSlot.self, c, key: .headerRight, fallback: .none)
        footerLeft = decodeLenientEnum(ReaderMarginSlot.self, c, key: .footerLeft, fallback: .progressPercent)
        footerCenter = decodeLenientEnum(ReaderMarginSlot.self, c, key: .footerCenter, fallback: .timeAndBattery)
        footerRight = decodeLenientEnum(ReaderMarginSlot.self, c, key: .footerRight, fallback: .pageNumber)
        fontSize = clampedThemeDouble(c, key: .fontSize, fallback: 11.5, min: 6, max: 24)
        opacity = clampedThemePercentage(c, key: .opacity, fallback: 0.55)
        showHeaderDivider = try c.decodeIfPresent(Bool.self, forKey: .showHeaderDivider) ?? false
        chromeStyle = decodeLenientEnum(ReaderHeaderFooterStyle.self, c, key: .chromeStyle, fallback: .minimal)
        progressBarStyle = decodeLenientEnum(ReaderProgressBarStyle.self, c, key: .progressBarStyle, fallback: .hairline)
    }

    static let `default` = ReaderHeaderFooterConfig()
}

/// Optional reader typography bundle stored inside a `ThemePack` so switching or sharing a theme
/// can also replicate font, size, spacing, margins, and indentation in one tap.
struct ThemeTypographyPreset: Codable, Hashable, Sendable {
    var fontFamily: ReaderFontFamily
    var customFontPostScriptName: String?
    var fontSize: Double
    var lineSpacing: Double
    var paragraphSpacing: Double
    var horizontalMargin: Double
    var leftMargin: Double?
    var rightMargin: Double?
    var firstLineIndentEnabled: Bool
    var letterSpacing: Double
    var verticalMarginTop: Double
    var verticalMarginBottom: Double
    var textAlignment: ReaderTextAlignmentMode

    var resolvedLeftMargin: Double { leftMargin ?? horizontalMargin }
    var resolvedRightMargin: Double { rightMargin ?? horizontalMargin }

    init(
        fontFamily: ReaderFontFamily = .songti,
        customFontPostScriptName: String? = nil,
        fontSize: Double = 19,
        lineSpacing: Double = 10,
        paragraphSpacing: Double = 14,
        horizontalMargin: Double = 22,
        leftMargin: Double? = nil,
        rightMargin: Double? = nil,
        firstLineIndentEnabled: Bool = true,
        letterSpacing: Double = 0.4,
        verticalMarginTop: Double = 14,
        verticalMarginBottom: Double = 14,
        textAlignment: ReaderTextAlignmentMode = .justified
    ) {
        self.fontFamily = fontFamily
        self.customFontPostScriptName = customFontPostScriptName
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
        self.horizontalMargin = horizontalMargin
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
        self.firstLineIndentEnabled = firstLineIndentEnabled
        self.letterSpacing = letterSpacing
        self.verticalMarginTop = verticalMarginTop
        self.verticalMarginBottom = verticalMarginBottom
        self.textAlignment = textAlignment
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontFamily = decodeLenientEnum(ReaderFontFamily.self, c, key: .fontFamily, fallback: .songti)
        if let rawPS = try? c.decodeIfPresent(String.self, forKey: .customFontPostScriptName) {
            let trimmed = rawPS.trimmingCharacters(in: .whitespacesAndNewlines)
            customFontPostScriptName = trimmed.isEmpty ? nil : trimmed
        } else {
            customFontPostScriptName = nil
        }
        fontSize = clampedThemeDouble(c, key: .fontSize, fallback: 19, min: 12, max: 40)
        lineSpacing = clampedThemeDouble(c, key: .lineSpacing, fallback: 10, max: 40)
        paragraphSpacing = clampedThemeDouble(c, key: .paragraphSpacing, fallback: 14, max: 60)
        horizontalMargin = clampedThemeDouble(c, key: .horizontalMargin, fallback: 22, min: 8, max: 100)
        if let rawLeft = try? c.decodeIfPresent(Double.self, forKey: .leftMargin), rawLeft.isFinite {
            leftMargin = min(max(rawLeft, 8), 100)
        } else {
            leftMargin = nil
        }
        if let rawRight = try? c.decodeIfPresent(Double.self, forKey: .rightMargin), rawRight.isFinite {
            rightMargin = min(max(rawRight, 8), 100)
        } else {
            rightMargin = nil
        }
        firstLineIndentEnabled = try c.decodeIfPresent(Bool.self, forKey: .firstLineIndentEnabled) ?? true
        letterSpacing = clampedThemeDouble(c, key: .letterSpacing, fallback: 0.4, min: -1, max: 8)
        verticalMarginTop = clampedThemeDouble(c, key: .verticalMarginTop, fallback: 14, min: 0, max: 64)
        verticalMarginBottom = clampedThemeDouble(c, key: .verticalMarginBottom, fallback: 14, min: 0, max: 64)
        textAlignment = decodeLenientEnum(ReaderTextAlignmentMode.self, c, key: .textAlignment, fallback: .justified)
    }
}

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

enum SettingsIconBadgeStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case tintedRounded
    case glassCircle
    case outline
    case plain

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tintedRounded: return "浅色方框"
        case .glassCircle: return "液态圆球"
        case .outline: return "细线描边"
        case .plain: return "纯净无框"
        }
    }
}

enum SettingsCardDecorationPosition: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case topTrailing
    case bottomTrailing
    case topLeading
    case headerStrip

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topTrailing: return "右上角花"
        case .bottomTrailing: return "右下角花"
        case .topLeading: return "左上角花"
        case .headerStrip: return "顶边装饰"
        }
    }
}

/// Controls how card corner/header ornaments coexist with card text and trailing buttons.
enum SettingsCardOrnamentDisplayMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    /// Perches gently outside the card corner and stays strictly behind text & buttons.
    case cornerPerch
    /// Softly faded watermark clipped inside the card behind text & buttons.
    case subtleWatermark
    /// Shows perched ornament only on tall/hero cards (`>= 96pt`), keeping compact single-row cards spotless.
    case largeCardsOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cornerPerch: return "骑角不挡字"
        case .subtleWatermark: return "柔和底纹"
        case .largeCardsOnly: return "仅饰大卡"
        }
    }
}

/// Themeable card appearance applied across Settings Level-1 rows and secondary subpage cards:
/// supports custom icon frame style, title/subtitle colors, tint & opacity, border, optional
/// decorative background image, nine-slice resizable background, SVG corner/header ornament,
/// and lightweight CSS box overrides.
struct SettingsCardThemeConfig: Codable, Hashable, Sendable {
    var iconBadgeStyle: SettingsIconBadgeStyle
    var titleColorHex: String?
    var subtitleColorHex: String?
    var cardTintHex: String?
    var cardOpacity: Double
    var borderColorHex: String?
    var borderWidth: Double
    var backgroundImageFilename: String?
    var backgroundImageOpacity: Double
    var nineSlice: CardNineSliceConfig?
    var decorationSVG: String?
    var decorationPosition: SettingsCardDecorationPosition
    var ornamentDisplayMode: SettingsCardOrnamentDisplayMode
    var ornamentCSS: String?
    var iconBadgeCSS: String?
    var customCSS: String?

    init(
        iconBadgeStyle: SettingsIconBadgeStyle = .tintedRounded,
        titleColorHex: String? = nil,
        subtitleColorHex: String? = nil,
        cardTintHex: String? = nil,
        cardOpacity: Double = 1.0,
        borderColorHex: String? = nil,
        borderWidth: Double = 0.8,
        backgroundImageFilename: String? = nil,
        backgroundImageOpacity: Double = 0.24,
        nineSlice: CardNineSliceConfig? = nil,
        decorationSVG: String? = nil,
        decorationPosition: SettingsCardDecorationPosition = .topTrailing,
        ornamentDisplayMode: SettingsCardOrnamentDisplayMode = .cornerPerch,
        ornamentCSS: String? = nil,
        iconBadgeCSS: String? = nil,
        customCSS: String? = nil
    ) {
        self.iconBadgeStyle = iconBadgeStyle
        self.titleColorHex = titleColorHex
        self.subtitleColorHex = subtitleColorHex
        self.cardTintHex = cardTintHex
        self.cardOpacity = cardOpacity
        self.borderColorHex = borderColorHex
        self.borderWidth = borderWidth
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundImageOpacity = backgroundImageOpacity
        self.nineSlice = nineSlice
        self.decorationSVG = decorationSVG
        self.decorationPosition = decorationPosition
        self.ornamentDisplayMode = ornamentDisplayMode
        self.ornamentCSS = ornamentCSS
        self.iconBadgeCSS = iconBadgeCSS
        self.customCSS = customCSS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        iconBadgeStyle = decodeLenientEnum(SettingsIconBadgeStyle.self, c, key: .iconBadgeStyle, fallback: .tintedRounded)
        titleColorHex = try c.decodeIfPresent(String.self, forKey: .titleColorHex)
        subtitleColorHex = try c.decodeIfPresent(String.self, forKey: .subtitleColorHex)
        cardTintHex = try c.decodeIfPresent(String.self, forKey: .cardTintHex)
        cardOpacity = clampedThemeDouble(c, key: .cardOpacity, fallback: 1.0, min: 0.15, max: 1.0)
        borderColorHex = try c.decodeIfPresent(String.self, forKey: .borderColorHex)
        borderWidth = clampedThemeDouble(c, key: .borderWidth, fallback: 0.8, min: 0.0, max: 3.0)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        backgroundImageOpacity = clampedThemeDouble(c, key: .backgroundImageOpacity, fallback: 0.24, min: 0.05, max: 0.75)
        nineSlice = try? c.decodeIfPresent(CardNineSliceConfig.self, forKey: .nineSlice)
        decorationSVG = try c.decodeIfPresent(String.self, forKey: .decorationSVG)
        decorationPosition = decodeLenientEnum(SettingsCardDecorationPosition.self, c, key: .decorationPosition, fallback: .topTrailing)
        ornamentDisplayMode = decodeLenientEnum(SettingsCardOrnamentDisplayMode.self, c, key: .ornamentDisplayMode, fallback: .cornerPerch)
        ornamentCSS = try c.decodeIfPresent(String.self, forKey: .ornamentCSS)
        iconBadgeCSS = try c.decodeIfPresent(String.self, forKey: .iconBadgeCSS)
        customCSS = try c.decodeIfPresent(String.self, forKey: .customCSS)
    }

    var hasVisualCustomization: Bool {
        cardTintHex != nil
            || cardOpacity < 0.99
            || borderColorHex != nil
            || abs(borderWidth - 0.8) > 0.05
            || (backgroundImageFilename?.isEmpty == false)
            || (nineSlice?.isEnabled == true && nineSlice?.hasAnyImage == true)
            || (decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (ornamentCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (iconBadgeCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (customCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }

    /// Mutually-exclusive high-level background mode so glass, tiled texture, and nine-slice never fight.
    enum VisualBackgroundMode: String, CaseIterable, Identifiable, Sendable {
        case glass
        case texture
        case nineSlice

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .glass: return "纯色玻璃"
            case .texture: return "底纹图片"
            case .nineSlice: return "九宫格 .9"
            }
        }
    }

    var visualBackgroundMode: VisualBackgroundMode {
        if nineSlice?.isEnabled == true {
            return .nineSlice
        }
        if let bg = backgroundImageFilename, !bg.isEmpty {
            return .texture
        }
        return .glass
    }

    mutating func setVisualBackgroundMode(_ mode: VisualBackgroundMode) {
        switch mode {
        case .glass:
            backgroundImageFilename = nil
            if var ns = nineSlice {
                ns.isEnabled = false
                nineSlice = ns
            }
        case .texture:
            if var ns = nineSlice {
                ns.isEnabled = false
                nineSlice = ns
            }
        case .nineSlice:
            backgroundImageFilename = nil
            var ns = nineSlice ?? CardNineSliceConfig(isEnabled: true)
            ns.isEnabled = true
            nineSlice = ns
        }
    }

    static let starterCornerSVGs: [(name: String, xml: String)] = [
        (
            "星芒角花",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><path d=\"M44 10 L47 21 L58 24 L47 27 L44 38 L41 27 L30 24 L41 21 Z\" fill=\"{{accent}}\" opacity=\"0.38\"/><circle cx=\"22\" cy=\"18\" r=\"3.5\" fill=\"{{accent}}\" opacity=\"0.28\"/><circle cx=\"50\" cy=\"46\" r=\"2.5\" fill=\"{{accent}}\" opacity=\"0.24\"/></svg>"
        ),
        (
            "花瓣云纹",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 80 48\"><path d=\"M12 34 C24 14, 48 14, 68 30\" fill=\"none\" stroke=\"{{accent}}\" stroke-width=\"2.2\" stroke-linecap=\"round\" opacity=\"0.42\"/><circle cx=\"58\" cy=\"16\" r=\"6\" fill=\"{{accent}}\" opacity=\"0.20\"/><circle cx=\"46\" cy=\"14\" r=\"3.5\" fill=\"{{accent}}\" opacity=\"0.32\"/></svg>"
        ),
        (
            "书签丝带",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 48 64\"><path d=\"M12 0 H36 V54 L24 44 L12 54 Z\" fill=\"{{accent}}\" opacity=\"0.26\"/></svg>"
        )
    ]

    static let starterOrnamentCSS: [(name: String, css: String)] = [
        (
            "折角边框",
            """
            .card-ornament {
              width: 18px;
              height: 18px;
              border-top: 2px solid var(--accent);
              border-right: 2px solid var(--accent);
              opacity: 0.65;
            }
            """
        ),
        (
            "流光角标",
            """
            .card-ornament {
              width: 44px;
              height: 44px;
              background: linear-gradient(135deg, var(--accent), transparent);
              border-radius: 999px;
              opacity: 0.28;
            }
            """
        ),
        (
            "双线角章",
            """
            .card-ornament {
              width: 22px;
              height: 22px;
              border: 1.5px double var(--accent);
              border-radius: 6px;
              opacity: 0.58;
            }
            """
        )
    ]

    static let starterIconBadgeCSS: [(name: String, css: String)] = [
        (
            "流光渐变",
            """
            .icon-badge {
              background: linear-gradient(135deg, var(--accent), rgba(140, 140, 160, 0.22));
              border-radius: 10px;
              color: #FFFFFF;
            }
            """
        ),
        (
            "双线印章",
            """
            .icon-badge {
              background: rgba(180, 60, 40, 0.10);
              border: 1.5px double var(--accent);
              border-radius: 8px;
              color: var(--accent);
            }
            """
        ),
        (
            "虚线圆徽",
            """
            .icon-badge {
              background: transparent;
              border: 1.2px dashed var(--accent);
              border-radius: 999px;
              color: var(--accent);
            }
            """
        )
    ]
}

/// Per-tab wallpaper override (falls back to global `ChromeThemeConfig` wallpaper when unset).
struct TabWallpaperOverride: Codable, Hashable, Sendable {
    var lightImageFilename: String?
    var darkImageFilename: String?
    var blur: Double?
    var overlayOpacity: Double?

    init(
        lightImageFilename: String? = nil,
        darkImageFilename: String? = nil,
        blur: Double? = nil,
        overlayOpacity: Double? = nil
    ) {
        self.lightImageFilename = lightImageFilename
        self.darkImageFilename = darkImageFilename
        self.blur = blur
        self.overlayOpacity = overlayOpacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lightImageFilename = try c.decodeIfPresent(String.self, forKey: .lightImageFilename)
        darkImageFilename = try c.decodeIfPresent(String.self, forKey: .darkImageFilename)
        if let rawBlur = try? c.decodeIfPresent(Double.self, forKey: .blur), rawBlur.isFinite {
            blur = min(max(rawBlur, 0), 100)
        } else {
            blur = nil
        }
        if let rawOpacity = try? c.decodeIfPresent(Double.self, forKey: .overlayOpacity), rawOpacity.isFinite {
            overlayOpacity = min(max(rawOpacity, 0), 1)
        } else {
            overlayOpacity = nil
        }
    }

    func resolvedImageFilename(isDark: Bool) -> String? {
        if isDark, let dark = darkImageFilename, !dark.isEmpty { return dark }
        if let light = lightImageFilename, !light.isEmpty { return light }
        return nil
    }

    var hasAnyImage: Bool {
        (lightImageFilename?.isEmpty == false) || (darkImageFilename?.isEmpty == false)
    }
}

struct ChromeThemeConfig: Codable, Hashable, Sendable {
    var accentHex: String?
    var canvasTintHex: String?
    var darkAccentHex: String?
    var darkCanvasTintHex: String?
    var cardSurfaceHex: String?
    var darkCardSurfaceHex: String?
    var inkPrimaryHex: String?
    var darkInkPrimaryHex: String?
    var cardBorderHex: String?
    var darkCardBorderHex: String?
    var backgroundImageFilename: String?
    var darkBackgroundImageFilename: String?
    /// Optional 1:1 square artwork displayed in Settings -> "外观与主题" hero tile (falls back to `.settingsTheme` icon + top-cropped wallpaper).
    var themeBadgeImageFilename: String?
    var backgroundBlur: Double
    var backgroundOverlayOpacity: Double
    var cardCornerRadius: Double
    var cardOpacity: Double
    var glassStyle: LiquidGlassMaterialStyle
    var glassTintHex: String?
    var darkGlassTintHex: String?
    var glassTintOpacity: Double
    var titleFontStyle: ThemeTitleFontStyle
    var listDensity: ThemeListDensity
    var settingsCard: SettingsCardThemeConfig
    var defaultCoverLightFilenames: [String]
    var defaultCoverDarkFilenames: [String]
    var forceDefaultCover: Bool
    var tabWallpaperOverrides: [String: TabWallpaperOverride]
    /// Optional ambient top-edge radial accent glow (`0.0...1.0`, default `0.0`) for wallpaper-free color mixing.
    var canvasGlowIntensity: Double

    init(
        accentHex: String? = nil,
        canvasTintHex: String? = nil,
        darkAccentHex: String? = nil,
        darkCanvasTintHex: String? = nil,
        cardSurfaceHex: String? = nil,
        darkCardSurfaceHex: String? = nil,
        inkPrimaryHex: String? = nil,
        darkInkPrimaryHex: String? = nil,
        cardBorderHex: String? = nil,
        darkCardBorderHex: String? = nil,
        backgroundImageFilename: String? = nil,
        darkBackgroundImageFilename: String? = nil,
        themeBadgeImageFilename: String? = nil,
        backgroundBlur: Double = 0,
        backgroundOverlayOpacity: Double = 0.65,
        cardCornerRadius: Double = 20,
        cardOpacity: Double = 1.0,
        glassStyle: LiquidGlassMaterialStyle = .clear,
        glassTintHex: String? = nil,
        darkGlassTintHex: String? = nil,
        glassTintOpacity: Double = 0.0,
        titleFontStyle: ThemeTitleFontStyle = .systemModern,
        listDensity: ThemeListDensity = .standard,
        settingsCard: SettingsCardThemeConfig = SettingsCardThemeConfig(),
        defaultCoverLightFilenames: [String] = [],
        defaultCoverDarkFilenames: [String] = [],
        forceDefaultCover: Bool = false,
        tabWallpaperOverrides: [String: TabWallpaperOverride] = [:],
        canvasGlowIntensity: Double = 0.0
    ) {
        self.accentHex = accentHex
        self.canvasTintHex = canvasTintHex
        self.darkAccentHex = darkAccentHex
        self.darkCanvasTintHex = darkCanvasTintHex
        self.cardSurfaceHex = cardSurfaceHex
        self.darkCardSurfaceHex = darkCardSurfaceHex
        self.inkPrimaryHex = inkPrimaryHex
        self.darkInkPrimaryHex = darkInkPrimaryHex
        self.cardBorderHex = cardBorderHex
        self.darkCardBorderHex = darkCardBorderHex
        self.backgroundImageFilename = backgroundImageFilename
        self.darkBackgroundImageFilename = darkBackgroundImageFilename
        self.themeBadgeImageFilename = themeBadgeImageFilename
        self.backgroundBlur = backgroundBlur
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.cardCornerRadius = cardCornerRadius
        self.cardOpacity = cardOpacity
        self.glassStyle = glassStyle
        self.glassTintHex = glassTintHex
        self.darkGlassTintHex = darkGlassTintHex
        self.glassTintOpacity = glassTintOpacity
        self.titleFontStyle = titleFontStyle
        self.listDensity = listDensity
        self.settingsCard = settingsCard
        self.defaultCoverLightFilenames = defaultCoverLightFilenames
        self.defaultCoverDarkFilenames = defaultCoverDarkFilenames
        self.forceDefaultCover = forceDefaultCover
        self.tabWallpaperOverrides = tabWallpaperOverrides
        self.canvasGlowIntensity = min(max(canvasGlowIntensity, 0.0), 1.0)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
        canvasTintHex = try c.decodeIfPresent(String.self, forKey: .canvasTintHex)
        darkAccentHex = try c.decodeIfPresent(String.self, forKey: .darkAccentHex)
        darkCanvasTintHex = try c.decodeIfPresent(String.self, forKey: .darkCanvasTintHex)
        cardSurfaceHex = try c.decodeIfPresent(String.self, forKey: .cardSurfaceHex)
        darkCardSurfaceHex = try c.decodeIfPresent(String.self, forKey: .darkCardSurfaceHex)
        inkPrimaryHex = try c.decodeIfPresent(String.self, forKey: .inkPrimaryHex)
        darkInkPrimaryHex = try c.decodeIfPresent(String.self, forKey: .darkInkPrimaryHex)
        cardBorderHex = try c.decodeIfPresent(String.self, forKey: .cardBorderHex)
        darkCardBorderHex = try c.decodeIfPresent(String.self, forKey: .darkCardBorderHex)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        darkBackgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .darkBackgroundImageFilename)
        themeBadgeImageFilename = try c.decodeIfPresent(String.self, forKey: .themeBadgeImageFilename)
        backgroundBlur = clampedThemeDouble(c, key: .backgroundBlur, fallback: 0, max: 100)
        backgroundOverlayOpacity = clampedThemePercentage(c, key: .backgroundOverlayOpacity, fallback: 0.65)
        cardCornerRadius = clampedThemeDouble(c, key: .cardCornerRadius, fallback: 20, max: 100)
        cardOpacity = clampedThemePercentage(c, key: .cardOpacity, fallback: 1.0)
        glassStyle = decodeLenientEnum(LiquidGlassMaterialStyle.self, c, key: .glassStyle, fallback: .clear)
        glassTintHex = try c.decodeIfPresent(String.self, forKey: .glassTintHex)
        darkGlassTintHex = try c.decodeIfPresent(String.self, forKey: .darkGlassTintHex)
        glassTintOpacity = clampedThemePercentage(c, key: .glassTintOpacity, fallback: 0.0)
        titleFontStyle = decodeLenientEnum(ThemeTitleFontStyle.self, c, key: .titleFontStyle, fallback: .systemModern)
        listDensity = decodeLenientEnum(ThemeListDensity.self, c, key: .listDensity, fallback: .standard)
        settingsCard = try c.decodeIfPresent(SettingsCardThemeConfig.self, forKey: .settingsCard) ?? SettingsCardThemeConfig()
        defaultCoverLightFilenames = (try? c.decodeIfPresent([String].self, forKey: .defaultCoverLightFilenames)) ?? []
        defaultCoverDarkFilenames = (try? c.decodeIfPresent([String].self, forKey: .defaultCoverDarkFilenames)) ?? []
        forceDefaultCover = (try? c.decodeIfPresent(Bool.self, forKey: .forceDefaultCover)) ?? false
        tabWallpaperOverrides = (try? c.decodeIfPresent([String: TabWallpaperOverride].self, forKey: .tabWallpaperOverrides)) ?? [:]
        canvasGlowIntensity = clampedThemePercentage(c, key: .canvasGlowIntensity, fallback: 0.0)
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

    /// Resolves the effective wallpaper (filename, blur, overlayOpacity) for a specific tab,
    /// falling back to the global `ChromeThemeConfig` wallpaper when no override is defined.
    func resolvedBackgroundImage(
        forTabKey tabKey: String?,
        isDark: Bool
    ) -> (filename: String?, blur: Double, overlayOpacity: Double) {
        if let tabKey, let override = tabWallpaperOverrides[tabKey] {
            let resolvedFile = override.resolvedImageFilename(isDark: isDark)
                ?? resolvedBackgroundImageFilename(isDark: isDark)
            if override.resolvedImageFilename(isDark: isDark) != nil
                || override.blur != nil
                || override.overlayOpacity != nil {
                return (
                    filename: resolvedFile,
                    blur: override.blur ?? backgroundBlur,
                    overlayOpacity: override.overlayOpacity ?? backgroundOverlayOpacity
                )
            }
        }
        return (
            filename: resolvedBackgroundImageFilename(isDark: isDark),
            blur: backgroundBlur,
            overlayOpacity: backgroundOverlayOpacity
        )
    }

    /// Deterministically picks a default cover image from the theme's light/dark cover pool
    /// using FNV-1a 64-bit hashing on `bookKey` so each book keeps a stable cover across launches.
    func resolvedDefaultCoverFilename(forBookKey bookKey: String, isDark: Bool) -> String? {
        let darkPool = defaultCoverDarkFilenames.filter { !$0.isEmpty }
        let lightPool = defaultCoverLightFilenames.filter { !$0.isEmpty }
        let pool: [String]
        if isDark && !darkPool.isEmpty {
            pool = darkPool
        } else if !lightPool.isEmpty {
            pool = lightPool
        } else if !darkPool.isEmpty {
            pool = darkPool
        } else {
            return nil
        }
        guard !pool.isEmpty else { return nil }
        if pool.count == 1 { return pool[0] }
        var hash: UInt64 = 14695981039346656037
        for byte in bookKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let index = Int(hash % UInt64(pool.count))
        return pool[index]
    }

    static let `default` = ChromeThemeConfig()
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
struct ThemeIconOverride: Codable, Hashable, Sendable {
    var symbolName: String?
    var imageFilename: String?
    var selectedImageFilename: String?
    var darkImageFilename: String?
    var darkSelectedImageFilename: String?
    var useOriginalColors: Bool

    init(
        symbolName: String? = nil,
        imageFilename: String? = nil,
        selectedImageFilename: String? = nil,
        darkImageFilename: String? = nil,
        darkSelectedImageFilename: String? = nil,
        useOriginalColors: Bool = false
    ) {
        self.symbolName = symbolName
        self.imageFilename = imageFilename
        self.selectedImageFilename = selectedImageFilename
        self.darkImageFilename = darkImageFilename
        self.darkSelectedImageFilename = darkSelectedImageFilename
        self.useOriginalColors = useOriginalColors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)
        imageFilename = try c.decodeIfPresent(String.self, forKey: .imageFilename)
        selectedImageFilename = try c.decodeIfPresent(String.self, forKey: .selectedImageFilename)
        darkImageFilename = try c.decodeIfPresent(String.self, forKey: .darkImageFilename)
        darkSelectedImageFilename = try c.decodeIfPresent(String.self, forKey: .darkSelectedImageFilename)
        useOriginalColors = try c.decodeIfPresent(Bool.self, forKey: .useOriginalColors) ?? false
    }

    /// 4-state icon fallback:
    /// - dark + selected: `darkSelected -> dark -> selected -> default`
    /// - dark + normal:   `dark -> default`
    /// - light + selected: `selected -> default`
    /// - light + normal:  `default`
    func resolvedImageFilename(isDark: Bool, isSelected: Bool) -> String? {
        func nonEmpty(_ s: String?) -> String? {
            guard let s, !s.isEmpty else { return nil }
            return s
        }
        if isDark && isSelected {
            return nonEmpty(darkSelectedImageFilename)
                ?? nonEmpty(darkImageFilename)
                ?? nonEmpty(selectedImageFilename)
                ?? nonEmpty(imageFilename)
        } else if isDark {
            return nonEmpty(darkImageFilename) ?? nonEmpty(imageFilename)
        } else if isSelected {
            return nonEmpty(selectedImageFilename) ?? nonEmpty(imageFilename)
        } else {
            return nonEmpty(imageFilename)
        }
    }

    var allImageFilenames: [String] {
        [imageFilename, selectedImageFilename, darkImageFilename, darkSelectedImageFilename]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
    }

    var hasAnyImage: Bool {
        !allImageFilenames.isEmpty
    }
}
