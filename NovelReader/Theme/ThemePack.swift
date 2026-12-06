import CoreImage
import Foundation
import SwiftUI
import UIKit

// MARK: - Tolerant decoding helpers for untrusted theme manifests

/// `decodeIfPresent(Enum.self)` throws on an unknown rawValue. Reading a raw string first
/// keeps one third-party enum value from wiping every custom theme on disk.
private func decodeLenientEnum<K: CodingKey, E: RawRepresentable & Decodable>(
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
private func clampedThemeDouble<K: CodingKey>(
    _ c: KeyedDecodingContainer<K>,
    key: K,
    fallback: Double,
    min: Double = 0,
    max: Double = 100
) -> Double {
    guard let raw = try? c.decodeIfPresent(Double.self, forKey: key), raw.isFinite else { return fallback }
    return Swift.max(min, Swift.min(max, raw))
}

private func clampedThemePercentage<K: CodingKey>(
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

enum ShelfPlankStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case warmWood
    case darkWalnut
    case minimalLine
    case frostedGlass
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .warmWood: return "暖木书板"
        case .darkWalnut: return "深胡桃木"
        case .minimalLine: return "极简细线"
        case .frostedGlass: return "磨砂托板"
        case .none: return "宣纸留白"
        }
    }
}

enum DockChromeStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case frostedCapsule
    case solidPaper
    case compactIcons

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .frostedCapsule: return "磨砂胶囊"
        case .solidPaper: return "纸卡实色"
        case .compactIcons: return "极简纯图标"
        }
    }
}

enum ReaderBackdropArtwork: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case inkBamboo
    case mistyMountains
    case plumBlossom
    case nightStardust
    case classicDoubleFrame

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无内置底图"
        case .inkBamboo: return "淡墨竹影"
        case .mistyMountains: return "远山青黛"
        case .plumBlossom: return "梅枝宣纸"
        case .nightStardust: return "暗夜星尘"
        case .classicDoubleFrame: return "古籍页框"
        }
    }
}

enum CoverlessBookStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case clothHardcover
    case threadBound
    case modernMinimal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .clothHardcover: return "布面精装竖排"
        case .threadBound: return "线装古籍蓝皮"
        case .modernMinimal: return "极简现代横排"
        }
    }
}

enum AudiobookStageStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case ambientGlow
    case vinylStudio
    case paperDesk

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ambientGlow: return "书房柔光"
        case .vinylStudio: return "黑胶唱片"
        case .paperDesk: return "宣纸案头"
        }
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

    init(
        headerLeft: ReaderMarginSlot = .chapterTitle,
        headerCenter: ReaderMarginSlot = .none,
        headerRight: ReaderMarginSlot = .none,
        footerLeft: ReaderMarginSlot = .progressPercent,
        footerCenter: ReaderMarginSlot = .timeAndBattery,
        footerRight: ReaderMarginSlot = .pageNumber,
        fontSize: Double = 11.5,
        opacity: Double = 0.55,
        showHeaderDivider: Bool = false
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
    }

    static let `default` = ReaderHeaderFooterConfig()
}

/// Optional reader typography bundle stored inside a `ThemePack` so switching or sharing a theme
/// can also replicate font, size, spacing, margins, and indentation in one tap.
struct ThemeTypographyPreset: Codable, Hashable, Sendable {
    var fontFamily: ReaderFontFamily
    var fontSize: Double
    var lineSpacing: Double
    var paragraphSpacing: Double
    var horizontalMargin: Double
    var firstLineIndentEnabled: Bool

    init(
        fontFamily: ReaderFontFamily = .songti,
        fontSize: Double = 19,
        lineSpacing: Double = 10,
        paragraphSpacing: Double = 14,
        horizontalMargin: Double = 22,
        firstLineIndentEnabled: Bool = true
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
        self.horizontalMargin = horizontalMargin
        self.firstLineIndentEnabled = firstLineIndentEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontFamily = decodeLenientEnum(ReaderFontFamily.self, c, key: .fontFamily, fallback: .songti)
        fontSize = clampedThemeDouble(c, key: .fontSize, fallback: 19, min: 12, max: 40)
        lineSpacing = clampedThemeDouble(c, key: .lineSpacing, fallback: 10, max: 40)
        paragraphSpacing = clampedThemeDouble(c, key: .paragraphSpacing, fallback: 14, max: 60)
        horizontalMargin = clampedThemeDouble(c, key: .horizontalMargin, fallback: 22, max: 100)
        firstLineIndentEnabled = try c.decodeIfPresent(Bool.self, forKey: .firstLineIndentEnabled) ?? true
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

struct ChromeThemeConfig: Codable, Hashable, Sendable {
    var accentHex: String?
    var canvasTintHex: String?
    var darkAccentHex: String?
    var darkCanvasTintHex: String?
    var backgroundImageFilename: String?
    var backgroundBlur: Double
    var backgroundOverlayOpacity: Double
    var cardCornerRadius: Double
    var cardOpacity: Double
    var shelfPlankStyle: ShelfPlankStyle
    var dockStyle: DockChromeStyle
    var coverlessBookStyle: CoverlessBookStyle
    var audiobookStageStyle: AudiobookStageStyle

    init(
        accentHex: String? = nil,
        canvasTintHex: String? = nil,
        darkAccentHex: String? = nil,
        darkCanvasTintHex: String? = nil,
        backgroundImageFilename: String? = nil,
        backgroundBlur: Double = 0,
        backgroundOverlayOpacity: Double = 0.65,
        cardCornerRadius: Double = 18,
        cardOpacity: Double = 1.0,
        shelfPlankStyle: ShelfPlankStyle = .warmWood,
        dockStyle: DockChromeStyle = .frostedCapsule,
        coverlessBookStyle: CoverlessBookStyle = .clothHardcover,
        audiobookStageStyle: AudiobookStageStyle = .ambientGlow
    ) {
        self.accentHex = accentHex
        self.canvasTintHex = canvasTintHex
        self.darkAccentHex = darkAccentHex
        self.darkCanvasTintHex = darkCanvasTintHex
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundBlur = backgroundBlur
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.cardCornerRadius = cardCornerRadius
        self.cardOpacity = cardOpacity
        self.shelfPlankStyle = shelfPlankStyle
        self.dockStyle = dockStyle
        self.coverlessBookStyle = coverlessBookStyle
        self.audiobookStageStyle = audiobookStageStyle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
        canvasTintHex = try c.decodeIfPresent(String.self, forKey: .canvasTintHex)
        darkAccentHex = try c.decodeIfPresent(String.self, forKey: .darkAccentHex)
        darkCanvasTintHex = try c.decodeIfPresent(String.self, forKey: .darkCanvasTintHex)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        backgroundBlur = clampedThemeDouble(c, key: .backgroundBlur, fallback: 0, max: 100)
        backgroundOverlayOpacity = clampedThemePercentage(c, key: .backgroundOverlayOpacity, fallback: 0.65)
        cardCornerRadius = clampedThemeDouble(c, key: .cardCornerRadius, fallback: 18, max: 100)
        cardOpacity = clampedThemePercentage(c, key: .cardOpacity, fallback: 1.0)
        shelfPlankStyle = decodeLenientEnum(ShelfPlankStyle.self, c, key: .shelfPlankStyle, fallback: .warmWood)
        dockStyle = decodeLenientEnum(DockChromeStyle.self, c, key: .dockStyle, fallback: .frostedCapsule)
        coverlessBookStyle = decodeLenientEnum(CoverlessBookStyle.self, c, key: .coverlessBookStyle, fallback: .clothHardcover)
        audiobookStageStyle = decodeLenientEnum(AudiobookStageStyle.self, c, key: .audiobookStageStyle, fallback: .ambientGlow)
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
    var backdropArtwork: ReaderBackdropArtwork
    var linkPaperColors: Bool
    var lightBackgroundHex: String?
    var lightTextHex: String?
    var darkBackgroundHex: String?
    var darkTextHex: String?
    var dialogueColorHex: String?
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
        backdropArtwork: ReaderBackdropArtwork = .none,
        linkPaperColors: Bool = false,
        lightBackgroundHex: String? = nil,
        lightTextHex: String? = nil,
        darkBackgroundHex: String? = nil,
        darkTextHex: String? = nil,
        dialogueColorHex: String? = nil,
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
        self.backdropArtwork = backdropArtwork
        self.linkPaperColors = linkPaperColors
        self.lightBackgroundHex = lightBackgroundHex
        self.lightTextHex = lightTextHex
        self.darkBackgroundHex = darkBackgroundHex
        self.darkTextHex = darkTextHex
        self.dialogueColorHex = dialogueColorHex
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
        backdropArtwork = decodeLenientEnum(ReaderBackdropArtwork.self, c, key: .backdropArtwork, fallback: .none)
        linkPaperColors = try c.decodeIfPresent(Bool.self, forKey: .linkPaperColors) ?? false
        lightBackgroundHex = try c.decodeIfPresent(String.self, forKey: .lightBackgroundHex)
        lightTextHex = try c.decodeIfPresent(String.self, forKey: .lightTextHex)
        darkBackgroundHex = try c.decodeIfPresent(String.self, forKey: .darkBackgroundHex)
        darkTextHex = try c.decodeIfPresent(String.self, forKey: .darkTextHex)
        dialogueColorHex = try c.decodeIfPresent(String.self, forKey: .dialogueColorHex)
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
        topSpacing = clampedThemeDouble(c, key: .topSpacing, fallback: 4, max: 100)
        bottomSpacing = clampedThemeDouble(c, key: .bottomSpacing, fallback: 18, max: 100)
        splitChapterNumber = try c.decodeIfPresent(Bool.self, forKey: .splitChapterNumber) ?? false
        fontFamily = try? c.decodeIfPresent(ReaderFontFamily.self, forKey: .fontFamily)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? true
        dropCapEnabled = try c.decodeIfPresent(Bool.self, forKey: .dropCapEnabled) ?? false
    }

    /// Splits `"第十二章 灰雾之上"` / `"第12回：山雨欲来"` into `(kicker: "第十二章", mainTitle: "灰雾之上")`.
    static func splitHeading(_ rawTitle: String) -> (kicker: String?, mainTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, "") }
        let pattern = #"^(第\s*[0-9一二三四五六七八九十百千万零两〇]+\s*[章节回卷集部话篇]|Chapter\s*\d+|卷[0-9一二三四五六七八九十]+)\s*[:：\-—·\s]+\s*(.+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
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
        godCommentStyle: GodCommentCardStyle = .accentBar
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
    }

    static let `default` = CommentStyleThemeConfig()
}

/// Forward-compatible icon slot override schema (activated in Phase 2 Icon Slot Engine).
struct ThemeIconOverride: Codable, Hashable, Sendable {
    var symbolName: String?
    var imageFilename: String?
    var useOriginalColors: Bool

    init(symbolName: String? = nil, imageFilename: String? = nil, useOriginalColors: Bool = false) {
        self.symbolName = symbolName
        self.imageFilename = imageFilename
        self.useOriginalColors = useOriginalColors
    }
}

// MARK: - Unified ThemePack Model

/// Unified theme package shared by built-in skins and user-created custom themes.
/// Supports JSON export/import and future `.qtheme` archive sharing.
struct ThemePack: Identifiable, Codable, Hashable, Sendable {
    static let schemaVersion = 2

    let id: String
    var version: Int
    var name: String
    var tagline: String
    var isBuiltIn: Bool
    var baseSkin: AppSkinKind
    var chrome: ChromeThemeConfig
    var readerPaper: ReaderPaperThemeConfig
    var chapterTitle: ChapterTitleThemeConfig
    var commentStyle: CommentStyleThemeConfig
    var headerFooter: ReaderHeaderFooterConfig
    var typographyPreset: ThemeTypographyPreset?
    var iconOverrides: [String: ThemeIconOverride]

    init(
        id: String = UUID().uuidString,
        version: Int = ThemePack.schemaVersion,
        name: String,
        tagline: String = "自定义书房主题",
        isBuiltIn: Bool = false,
        baseSkin: AppSkinKind = .tactileBookcraft,
        chrome: ChromeThemeConfig = .default,
        readerPaper: ReaderPaperThemeConfig = .default,
        chapterTitle: ChapterTitleThemeConfig = .default,
        commentStyle: CommentStyleThemeConfig = .default,
        headerFooter: ReaderHeaderFooterConfig = .default,
        typographyPreset: ThemeTypographyPreset? = nil,
        iconOverrides: [String: ThemeIconOverride] = [:]
    ) {
        self.id = id
        self.version = version
        self.name = name
        self.tagline = tagline
        self.isBuiltIn = isBuiltIn
        self.baseSkin = baseSkin
        self.chrome = chrome
        self.readerPaper = readerPaper
        self.chapterTitle = chapterTitle
        self.commentStyle = commentStyle
        self.headerFooter = headerFooter
        self.typographyPreset = typographyPreset
        self.iconOverrides = iconOverrides
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? ThemePack.schemaVersion
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义主题"
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? "自定义书房主题"
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        baseSkin = decodeLenientEnum(AppSkinKind.self, c, key: .baseSkin, fallback: .tactileBookcraft)
        chrome = try c.decodeIfPresent(ChromeThemeConfig.self, forKey: .chrome) ?? .default
        readerPaper = try c.decodeIfPresent(ReaderPaperThemeConfig.self, forKey: .readerPaper) ?? .default
        chapterTitle = try c.decodeIfPresent(ChapterTitleThemeConfig.self, forKey: .chapterTitle) ?? .default
        commentStyle = try c.decodeIfPresent(CommentStyleThemeConfig.self, forKey: .commentStyle) ?? .default
        headerFooter = try c.decodeIfPresent(ReaderHeaderFooterConfig.self, forKey: .headerFooter) ?? .default
        typographyPreset = try? c.decodeIfPresent(ThemeTypographyPreset.self, forKey: .typographyPreset)
        iconOverrides = try c.decodeIfPresent([String: ThemeIconOverride].self, forKey: .iconOverrides) ?? [:]
    }

    /// Returns all asset filenames referenced by this pack (wallpapers + custom icon PNGs).
    var referencedAssetFilenames: Set<String> {
        var names: Set<String> = []
        if let bg = chrome.backgroundImageFilename, !bg.isEmpty { names.insert(bg) }
        if let pbg = readerPaper.backgroundImageFilename, !pbg.isEmpty { names.insert(pbg) }
        if let dpbg = readerPaper.darkBackgroundImageFilename, !dpbg.isEmpty { names.insert(dpbg) }
        for ov in iconOverrides.values {
            if let img = ov.imageFilename, !img.isEmpty { names.insert(img) }
        }
        return names
    }

    static func builtInID(for skin: AppSkinKind) -> String {
        "builtin.\(skin.rawValue)"
    }

    static let builtInPacks: [ThemePack] = [
        ThemePack(
            id: builtInID(for: .tactileBookcraft),
            name: AppSkinKind.tactileBookcraft.displayName,
            tagline: AppSkinKind.tactileBookcraft.tagline,
            isBuiltIn: true,
            baseSkin: .tactileBookcraft,
            chrome: .default,
            readerPaper: .default,
            chapterTitle: .default,
            commentStyle: .default
        ),
        ThemePack(
            id: builtInID(for: .songInk),
            name: AppSkinKind.songInk.displayName,
            tagline: AppSkinKind.songInk.tagline,
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .xuanPaper,
                textureIntensity: 0.40
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .center,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .doubleBookLine,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .stamp,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 4,
                godCommentStyle: .classicBox
            )
        ),
        ThemePack(
            id: builtInID(for: .eInkGeek),
            name: AppSkinKind.eInkGeek.displayName,
            tagline: AppSkinKind.eInkGeek.tagline,
            isBuiltIn: true,
            baseSkin: .eInkGeek,
            chrome: ChromeThemeConfig(
                cardCornerRadius: 12,
                cardOpacity: 1.0
            ),
            readerPaper: .default,
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 4,
                colorHex: nil,
                decoration: .thinLine,
                bottomSpacing: 16
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            )
        ),
        ThemePack(
            id: "builtin.celadonBamboo",
            name: "青瓷竹韵",
            tagline: "竹青护眼纸与宣纸纤维",
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                accentHex: "#2D6A56",
                canvasTintHex: "#EEF4F0",
                darkAccentHex: "#5AB090",
                darkCanvasTintHex: "#0E1614",
                cardCornerRadius: 18,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .xuanPaper,
                textureIntensity: 0.45,
                linkPaperColors: true,
                lightBackgroundHex: "#EBF2EC",
                lightTextHex: "#1F2D26",
                darkBackgroundHex: "#101815",
                darkTextHex: "#C0D0C7"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .center,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .doubleBookLine,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .capsule,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 8,
                godCommentStyle: .tintedCard
            )
        ),
        ThemePack(
            id: "builtin.parchmentScroll",
            name: "羊皮古卷",
            tagline: "古卷羊皮纸与朱砂批注",
            isBuiltIn: true,
            baseSkin: .tactileBookcraft,
            chrome: ChromeThemeConfig(
                accentHex: "#9E4F28",
                canvasTintHex: "#F4E9D8",
                darkAccentHex: "#DC8A58",
                darkCanvasTintHex: "#1B140F",
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .parchment,
                textureIntensity: 0.50,
                linkPaperColors: true,
                lightBackgroundHex: "#F2E5CE",
                lightTextHex: "#342416",
                darkBackgroundHex: "#1C1510",
                darkTextHex: "#D2C0AA"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 5,
                colorHex: nil,
                decoration: .cinnabarStamp,
                bottomSpacing: 20
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .stamp,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 4,
                godCommentStyle: .classicBox
            )
        ),
        ThemePack(
            id: "builtin.pineSmokeNight",
            name: "松烟夜读",
            tagline: "静谧松烟靛青与低眩光护眼",
            isBuiltIn: true,
            baseSkin: .songInk,
            chrome: ChromeThemeConfig(
                accentHex: "#35536B",
                canvasTintHex: "#EEF1F3",
                darkAccentHex: "#6FA3C7",
                darkCanvasTintHex: "#0D1116",
                cardCornerRadius: 16,
                cardOpacity: 1.0
            ),
            readerPaper: ReaderPaperThemeConfig(
                texture: .kraft,
                textureIntensity: 0.35,
                linkPaperColors: true,
                lightBackgroundHex: "#ECEFF2",
                lightTextHex: "#1E262E",
                darkBackgroundHex: "#0E1318",
                darkTextHex: "#C0CBD4"
            ),
            chapterTitle: ChapterTitleThemeConfig(
                alignment: .left,
                sizeDelta: 4,
                colorHex: nil,
                decoration: .thinLine,
                bottomSpacing: 18
            ),
            commentStyle: CommentStyleThemeConfig(
                bubbleStyle: .minimal,
                bubbleFillHex: nil,
                bubbleTextHex: nil,
                bubbleBorderHex: nil,
                bubbleCornerRadius: 6,
                godCommentStyle: .accentBar
            )
        )
    ]
}

// MARK: - Downsampled Image Asset Cache (120Hz Safe)

/// Manages downsampled theme background images & custom icons on disk with an in-memory NSCache
/// so CoreText `draw(_:)` and SwiftUI views never decode full-resolution photos during scrolling/curling.
final class ThemeAssetStore: @unchecked Sendable {
    static let shared = ThemeAssetStore()

    private let cache = NSCache<NSString, UIImage>()
    private let tabBarCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let directoryURL: URL

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = appSupport.appendingPathComponent("ThemeAssets", isDirectory: true)
        }
        cache.countLimit = 24
        tabBarCache.countLimit = 32
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
    }

    /// Downsamples raw image data to at most `maxDimension` px on the longest side and saves as JPEG.
    func saveImage(from rawData: Data, maxDimension: CGFloat = 1600) throws -> String {
        guard let original = UIImage(data: rawData) else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图片"])
        }
        let resized = downsample(original, maxDimension: maxDimension)
        guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图片压缩失败"])
        }
        let filename = "bg_\(UUID().uuidString).jpg"
        let dest = directoryURL.appendingPathComponent(filename)
        try jpegData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString)
        return filename
    }

    /// Downsamples a custom icon image to at most `maxDimension` px and saves as PNG to preserve alpha transparency.
    func saveIconImage(from rawData: Data, maxDimension: CGFloat = 192) throws -> String {
        guard let original = UIImage(data: rawData) else {
            throw NSError(domain: "ThemeAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析所选图标图片"])
        }
        let resized = downsample(original, maxDimension: maxDimension, opaque: false)
        guard let pngData = resized.pngData() else {
            throw NSError(domain: "ThemeAssetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "图标编码失败"])
        }
        let filename = "icon_\(UUID().uuidString).png"
        let dest = directoryURL.appendingPathComponent(filename)
        try pngData.write(to: dest, options: .atomic)
        cache.setObject(resized, forKey: filename as NSString)
        return filename
    }

    /// Saves raw already-encoded asset bytes (used when extracting bundled images from a `.qtheme` ZIP archive).
    func saveRawAssetData(_ data: Data, preferredExtension: String) throws -> String {
        let ext = preferredExtension.isEmpty ? "png" : preferredExtension.lowercased()
        let prefix = ext == "png" ? "icon_" : "bg_"
        let filename = "\(prefix)\(UUID().uuidString).\(ext)"
        let dest = directoryURL.appendingPathComponent(filename)
        try data.write(to: dest, options: .atomic)
        if let img = UIImage(data: data) {
            cache.setObject(img, forKey: filename as NSString)
        }
        return filename
    }

    func fileURL(for filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func image(named filename: String?) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let cached = cache.object(forKey: filename as NSString) {
            return cached
        }
        let fileURL = directoryURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: fileURL),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: filename as NSString)
        return img
    }

    /// Returns a cached Gaussian-blurred wallpaper for 120Hz CoreText & SwiftUI rendering without per-frame filter cost.
    func blurredImage(named filename: String?, radius: Double) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        guard radius.isFinite, radius >= 0.5 else { return image(named: filename) }
        let rounded = Int(min(radius, 100).rounded())
        let cacheKey = "\(filename)_blur_\(rounded)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        guard let raw = image(named: filename), let ciInput = CIImage(image: raw) else {
            return image(named: filename)
        }
        let clamped = ciInput.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return raw }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(Double(rounded), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: ciInput.extent),
              let cg = Self.ciContext.createCGImage(output, from: ciInput.extent) else {
            return raw
        }
        let blurred = UIImage(cgImage: cg, scale: raw.scale, orientation: raw.imageOrientation)
        cache.setObject(blurred, forKey: cacheKey)
        return blurred
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func deleteImage(named filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        cache.removeObject(forKey: filename as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_orig" as NSString)
        tabBarCache.removeObject(forKey: "\(filename)_tmpl" as NSString)
        let fileURL = directoryURL.appendingPathComponent(filename)
        try? fileManager.removeItem(at: fileURL)
    }

    /// Creates an independent on-disk copy of an asset file so duplicated themes never share mutable files.
    func duplicateImage(named filename: String?) -> String? {
        guard let filename, !filename.isEmpty,
              let sourceURL = fileURL(for: filename),
              let data = try? Data(contentsOf: sourceURL) else {
            return nil
        }
        let ext = sourceURL.pathExtension
        return try? saveRawAssetData(data, preferredExtension: ext)
    }

    /// Removes all asset files in storage that are NOT present in `referencedFilenames`.
    @discardableResult
    func pruneUnreferencedAssets(keeping referencedFilenames: Set<String>) -> Int {
        guard let contents = try? fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in contents {
            let name = url.lastPathComponent
            if !referencedFilenames.contains(name) {
                deleteImage(named: name)
                removed += 1
            }
        }
        return removed
    }

    /// Computes total disk bytes occupied by stored theme assets.
    func totalStorageBytes() -> Int64 {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        return contents.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(size)
        }
    }

    /// Cached 24×24pt UIKit tab bar icon renderer so SwiftUI body updates never re-draw every frame.
    func tabBarImage(named filename: String?, originalColors: Bool) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        let key = "\(filename)_\(originalColors ? "orig" : "tmpl")" as NSString
        if let cached = tabBarCache.object(forKey: key) {
            return cached
        }
        guard let rawImage = image(named: filename) else { return nil }
        let target = CGSize(width: 24, height: 24)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let drawn = renderer.image { _ in
            let scale = min(target.width / max(1, rawImage.size.width), target.height / max(1, rawImage.size.height))
            let w = rawImage.size.width * scale
            let h = rawImage.size.height * scale
            rawImage.draw(in: CGRect(x: (target.width - w) * 0.5, y: (target.height - h) * 0.5, width: w, height: h))
        }
        let result = drawn.withRenderingMode(originalColors ? .alwaysOriginal : .alwaysTemplate)
        tabBarCache.setObject(result, forKey: key)
        return result
    }

    private func downsample(_ image: UIImage, maxDimension: CGFloat, opaque: Bool = true) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = opaque
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
