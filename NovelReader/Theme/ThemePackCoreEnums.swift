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
    case glowCapsule
    case hidden

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hairline: return "发丝细线"
        case .chapterTicks: return "章节刻度"
        case .glowCapsule: return "柔光胶囊"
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

enum ReaderMarginLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case classicGrid
    case freeCanvas

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classicGrid: return "经典六宫格"
        case .freeCanvas: return "自由拖拽"
        }
    }
}

enum ReaderFreeWidgetCategory: String, CaseIterable, Identifiable, Sendable {
    case basic = "基础"
    case progress = "进度"
    case time = "时间"
    case battery = "电池"
    case duration = "阅读时长"
    case other = "其他"

    var id: String { rawValue }
}

enum ReaderFreeWidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    // 基础
    case bookTitle
    case chapterTitle
    case chapterTitleShort
    // 进度 (rawValues preserve v0.3.5 JSON compatibility)
    case chapterPageRatio = "pageNumber"
    case chapterPageText
    case totalProgress = "progressPercent"
    case progressBar
    case chapterCount
    case chapterCountShort
    // 时间
    case time
    case timeWithSeconds
    case currentDate
    case customDateFormat
    case weekday
    // 电池
    case batteryPercent
    case battery
    case batteryIconWithNumber
    case batteryBar
    case timeAndBattery
    // 阅读时长
    case readingDuration
    case remainingTime
    // 其他
    case customText

    var id: String { rawValue }

    /// Picker categories matching the 6-group catalog (excludes legacy composite `timeAndBattery` from cluttering the picker while keeping full rendering compatibility).
    static func pickerCases(in category: ReaderFreeWidgetCategory) -> [ReaderFreeWidgetKind] {
        switch category {
        case .basic:
            return [.bookTitle, .chapterTitle, .chapterTitleShort]
        case .progress:
            return [.chapterPageRatio, .chapterPageText, .totalProgress, .progressBar, .chapterCount, .chapterCountShort]
        case .time:
            return [.time, .timeWithSeconds, .currentDate, .customDateFormat, .weekday]
        case .battery:
            return [.batteryPercent, .battery, .batteryIconWithNumber, .batteryBar]
        case .duration:
            return [.readingDuration, .remainingTime]
        case .other:
            return [.customText]
        }
    }

    var category: ReaderFreeWidgetCategory {
        switch self {
        case .bookTitle, .chapterTitle, .chapterTitleShort:
            return .basic
        case .chapterPageRatio, .chapterPageText, .totalProgress, .progressBar, .chapterCount, .chapterCountShort:
            return .progress
        case .time, .timeWithSeconds, .currentDate, .customDateFormat, .weekday:
            return .time
        case .batteryPercent, .battery, .batteryIconWithNumber, .batteryBar, .timeAndBattery:
            return .battery
        case .readingDuration, .remainingTime:
            return .duration
        case .customText:
            return .other
        }
    }

    var displayName: String {
        switch self {
        case .bookTitle: return "书名"
        case .chapterTitle: return "章节名"
        case .chapterTitleShort: return "章节名(简短)"
        case .chapterPageRatio: return "本章进度"
        case .chapterPageText: return "本章进度(文字)"
        case .totalProgress: return "总进度"
        case .progressBar: return "进度条"
        case .chapterCount: return "章节数"
        case .chapterCountShort: return "章节(简短)"
        case .time: return "当前时间"
        case .timeWithSeconds: return "时间(含秒)"
        case .currentDate: return "当前日期"
        case .customDateFormat: return "自定义日期格式"
        case .weekday: return "星期"
        case .batteryPercent: return "电量"
        case .battery: return "电量图标"
        case .batteryIconWithNumber: return "电量图标(数字)"
        case .batteryBar: return "电量条"
        case .timeAndBattery: return "时间+电量"
        case .readingDuration: return "阅读时长"
        case .remainingTime: return "剩余时间"
        case .customText: return "自定义文本"
        }
    }

    var systemImage: String {
        switch self {
        case .bookTitle: return "book.closed"
        case .chapterTitle, .chapterTitleShort: return "text.alignleft"
        case .chapterPageRatio, .chapterPageText: return "doc.text"
        case .totalProgress: return "percent"
        case .progressBar: return "slider.horizontal.below.rectangle"
        case .chapterCount, .chapterCountShort: return "list.number"
        case .time, .timeWithSeconds: return "clock"
        case .currentDate, .customDateFormat, .weekday: return "calendar"
        case .batteryPercent, .battery, .batteryIconWithNumber: return "battery.75percent"
        case .batteryBar: return "batteryblock"
        case .timeAndBattery: return "clock.badge.checkmark"
        case .readingDuration, .remainingTime: return "hourglass"
        case .customText: return "character.textbox"
        }
    }

    var isBarKind: Bool {
        self == .progressBar || self == .batteryBar
    }

    var needsClockTicker: Bool {
        switch self {
        case .time, .timeWithSeconds, .currentDate, .customDateFormat, .weekday,
             .batteryPercent, .battery, .batteryIconWithNumber, .batteryBar, .timeAndBattery,
             .readingDuration:
            return true
        default:
            return false
        }
    }

    var needsSecondTicker: Bool {
        self == .timeWithSeconds
    }

    var marginSlot: ReaderMarginSlot? {
        switch self {
        case .bookTitle: return .bookTitle
        case .chapterTitle: return .chapterTitle
        case .totalProgress: return .progressPercent
        case .chapterPageRatio: return .pageNumber
        case .time: return .time
        case .battery: return .battery
        case .timeAndBattery: return .timeAndBattery
        default: return nil
        }
    }

    init?(slot: ReaderMarginSlot) {
        switch slot {
        case .none: return nil
        case .bookTitle: self = .bookTitle
        case .chapterTitle: self = .chapterTitle
        case .progressPercent: self = .totalProgress
        case .pageNumber: self = .chapterPageRatio
        case .time: self = .time
        case .battery: self = .battery
        case .timeAndBattery: self = .timeAndBattery
        }
    }
}

enum ReaderMarginHorizontalAnchor: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading
    case center
    case trailing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .leading: return "左对齐"
        case .center: return "居中"
        case .trailing: return "右对齐"
        }
    }
}

/// A freely draggable header/footer widget positioned in normalized safe-area coordinates (0...1)
/// so layouts stay anchored across iPhone, iPad, portrait, landscape, and Split View.
struct ReaderFreeMarginWidget: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var kind: ReaderFreeWidgetKind
    /// 0.0 = left reading margin, 0.5 = center, 1.0 = right reading margin
    var xRatio: Double
    /// 0.0 = top header band, 0.5 = vertical middle, 1.0 = bottom footer band
    var yRatio: Double
    var anchor: ReaderMarginHorizontalAnchor
    /// Optional per-widget font size override (nil inherits `ReaderHeaderFooterConfig.fontSize`).
    var fontSize: Double?
    /// Optional per-widget opacity override (nil inherits `ReaderHeaderFooterConfig.opacity`).
    var opacity: Double?
    /// Rotation in degrees: 0 (horizontal), -90 (vertical facing right), 90 (vertical facing left).
    var rotationDegrees: Double
    /// Width ratio (0.15...1.0), primarily used for `.progressBar`/`.batteryBar` length or title max width.
    var widthRatio: Double?
    /// Custom literal text when `kind == .customText`.
    var customText: String?
    /// Custom DateFormatter pattern when `kind == .customDateFormat` (e.g. `"MM-dd HH:mm"`).
    var customDateFormat: String?

    init(
        id: UUID = UUID(),
        kind: ReaderFreeWidgetKind,
        xRatio: Double,
        yRatio: Double,
        anchor: ReaderMarginHorizontalAnchor = .leading,
        fontSize: Double? = nil,
        opacity: Double? = nil,
        rotationDegrees: Double = 0,
        widthRatio: Double? = nil,
        customText: String? = nil,
        customDateFormat: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.xRatio = min(max(xRatio, 0), 1)
        self.yRatio = min(max(yRatio, -0.25), 1.25)
        self.anchor = anchor
        self.fontSize = fontSize.map { min(max($0, 8), 22) }
        self.opacity = opacity.map { min(max($0, 0.15), 1.0) }
        self.rotationDegrees = rotationDegrees
        self.widthRatio = widthRatio.map { min(max($0, 0.15), 1.0) }
        self.customText = customText
        self.customDateFormat = customDateFormat
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = decodeLenientEnum(ReaderFreeWidgetKind.self, c, key: .kind, fallback: .chapterTitle)
        xRatio = clampedThemePercentage(c, key: .xRatio, fallback: 0.0)
        yRatio = clampedThemeDouble(c, key: .yRatio, fallback: 0.0, min: -0.25, max: 1.25)
        anchor = decodeLenientEnum(ReaderMarginHorizontalAnchor.self, c, key: .anchor, fallback: .leading)
        if let fs = try c.decodeIfPresent(Double.self, forKey: .fontSize), fs.isFinite {
            fontSize = min(max(fs, 8), 22)
        } else {
            fontSize = nil
        }
        if let op = try c.decodeIfPresent(Double.self, forKey: .opacity), op.isFinite {
            opacity = min(max(op, 0.15), 1.0)
        } else {
            opacity = nil
        }
        if let rot = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees), rot.isFinite {
            rotationDegrees = min(max(rot, -180), 180)
        } else {
            rotationDegrees = 0
        }
        if let wr = try c.decodeIfPresent(Double.self, forKey: .widthRatio), wr.isFinite {
            widthRatio = min(max(wr, 0.15), 1.0)
        } else {
            widthRatio = nil
        }
        customText = try c.decodeIfPresent(String.self, forKey: .customText)
        customDateFormat = try c.decodeIfPresent(String.self, forKey: .customDateFormat)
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
    var layoutMode: ReaderMarginLayoutMode
    var freeWidgets: [ReaderFreeMarginWidget]
    /// Separate widget set for chapter page 1 ("首页" tab in QiYue-style editor).
    var firstPageWidgets: [ReaderFreeMarginWidget]
    var useSeparateFirstPageLayout: Bool
    /// Adjustable header band height in points (14...72, default 28).
    var headerHeight: Double
    /// Adjustable footer band height in points (14...72, default 26).
    var footerHeight: Double
    /// Custom bottom reading progress bar thickness in points (1.0...8.0, default 2.0).
    var progressBarHeight: Double
    /// Custom bottom reading progress bar corner radius in points (0.0...4.0, default 1.0).
    var progressBarCornerRadius: Double
    /// Custom bottom reading progress bar width ratio relative to content width (0.2...1.0, default 1.0).
    var progressBarWidthRatio: Double
    /// Optional hex color override for progress bar active fill (e.g. `#B83D2B`).
    var progressBarFillColorHex: String?
    /// Optional hex color override for progress bar background track.
    var progressBarTrackColorHex: String?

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
        progressBarStyle: ReaderProgressBarStyle = .hairline,
        layoutMode: ReaderMarginLayoutMode = .classicGrid,
        freeWidgets: [ReaderFreeMarginWidget] = [],
        firstPageWidgets: [ReaderFreeMarginWidget] = [],
        useSeparateFirstPageLayout: Bool = false,
        headerHeight: Double = 28,
        footerHeight: Double = 26,
        progressBarHeight: Double = 2.0,
        progressBarCornerRadius: Double = 1.0,
        progressBarWidthRatio: Double = 1.0,
        progressBarFillColorHex: String? = nil,
        progressBarTrackColorHex: String? = nil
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
        self.layoutMode = layoutMode
        self.freeWidgets = freeWidgets
        self.firstPageWidgets = firstPageWidgets
        self.useSeparateFirstPageLayout = useSeparateFirstPageLayout
        self.headerHeight = min(max(headerHeight, 0), 72)
        self.footerHeight = min(max(footerHeight, 0), 72)
        self.progressBarHeight = min(max(progressBarHeight, 1.0), 8.0)
        self.progressBarCornerRadius = min(max(progressBarCornerRadius, 0.0), 4.0)
        self.progressBarWidthRatio = min(max(progressBarWidthRatio, 0.2), 1.0)
        self.progressBarFillColorHex = progressBarFillColorHex
        self.progressBarTrackColorHex = progressBarTrackColorHex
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
        layoutMode = decodeLenientEnum(ReaderMarginLayoutMode.self, c, key: .layoutMode, fallback: .classicGrid)
        freeWidgets = (try? c.decodeIfPresent([ReaderFreeMarginWidget].self, forKey: .freeWidgets)) ?? []
        firstPageWidgets = (try? c.decodeIfPresent([ReaderFreeMarginWidget].self, forKey: .firstPageWidgets)) ?? []
        useSeparateFirstPageLayout = try c.decodeIfPresent(Bool.self, forKey: .useSeparateFirstPageLayout) ?? false
        headerHeight = clampedThemeDouble(c, key: .headerHeight, fallback: 28, min: 0, max: 72)
        footerHeight = clampedThemeDouble(c, key: .footerHeight, fallback: 26, min: 0, max: 72)
        progressBarHeight = clampedThemeDouble(c, key: .progressBarHeight, fallback: 2.0, min: 1.0, max: 8.0)
        progressBarCornerRadius = clampedThemeDouble(c, key: .progressBarCornerRadius, fallback: 1.0, min: 0.0, max: 4.0)
        progressBarWidthRatio = clampedThemeDouble(c, key: .progressBarWidthRatio, fallback: 1.0, min: 0.2, max: 1.0)
        progressBarFillColorHex = try c.decodeIfPresent(String.self, forKey: .progressBarFillColorHex)
        progressBarTrackColorHex = try c.decodeIfPresent(String.self, forKey: .progressBarTrackColorHex)
        // Imported/AI themes often declare `layoutMode: "freeCanvas"` with only the 6 classic slots
        // (omitting or leaving `freeWidgets` empty). Hydrate immediately so header/footer render on import
        // without requiring a round-trip through the free-margin editor.
        if layoutMode == .freeCanvas && freeWidgets.isEmpty {
            freeWidgets = seededFreeWidgetsFromClassic()
        }
        if layoutMode == .freeCanvas && useSeparateFirstPageLayout && !c.contains(.firstPageWidgets) {
            firstPageWidgets = seededFirstPageWidgetsFromClassic()
        }
    }

    /// Resolved visual height for the reading progress bar (honors explicit height and style presets).
    var resolvedProgressBarHeight: CGFloat {
        let clamped = CGFloat(min(max(progressBarHeight, 1.0), 8.0))
        if abs(progressBarHeight - 2.0) > 0.05 {
            return clamped
        }
        switch progressBarStyle {
        case .hairline: return 2.0
        case .chapterTicks: return 3.0
        case .glowCapsule: return 4.0
        case .hidden: return 0
        }
    }

    var resolvedProgressBarCornerRadius: CGFloat {
        let h = resolvedProgressBarHeight
        if progressBarStyle == .glowCapsule {
            return h * 0.5
        }
        return min(CGFloat(min(max(progressBarCornerRadius, 0.0), 4.0)), h * 0.5)
    }

    /// Resolves the widget list to display on a given page index when in `.freeCanvas` mode.
    func activeFreeWidgets(isChapterFirstPage: Bool) -> [ReaderFreeMarginWidget] {
        if isChapterFirstPage && useSeparateFirstPageLayout {
            return firstPageWidgets
        }
        if freeWidgets.isEmpty {
            return seededFreeWidgetsFromClassic()
        }
        return freeWidgets
    }

    /// Converts the classic 6-slot configuration (plus progress bar) into normalized free-canvas widgets.
    func seededFreeWidgetsFromClassic() -> [ReaderFreeMarginWidget] {
        var result: [ReaderFreeMarginWidget] = []
        let mappings: [(ReaderMarginSlot, Double, Double, ReaderMarginHorizontalAnchor)] = [
            (headerLeft, 0.0, 0.0, .leading),
            (headerCenter, 0.5, 0.0, .center),
            (headerRight, 1.0, 0.0, .trailing),
            (footerLeft, 0.0, 0.985, .leading),
            (footerCenter, 0.5, 0.985, .center),
            (footerRight, 1.0, 0.985, .trailing)
        ]
        for (slot, x, y, anchor) in mappings {
            if let kind = ReaderFreeWidgetKind(slot: slot) {
                result.append(ReaderFreeMarginWidget(kind: kind, xRatio: x, yRatio: y, anchor: anchor))
            }
        }
        if progressBarStyle != .hidden {
            result.append(
                ReaderFreeMarginWidget(
                    kind: .progressBar,
                    xRatio: 0.5,
                    yRatio: 1.0,
                    anchor: .center,
                    widthRatio: 1.0
                )
            )
        }
        return result
    }

    /// Clean default for chapter page 1 (hides duplicate top chapter title while keeping footer & optional time).
    func seededFirstPageWidgetsFromClassic() -> [ReaderFreeMarginWidget] {
        seededFreeWidgetsFromClassic().filter { !($0.yRatio < 0.1 && ($0.kind == .chapterTitle || $0.kind == .chapterTitleShort)) }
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

