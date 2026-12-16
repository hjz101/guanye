import SwiftUI
import UIKit

enum ThemeIconGroup: String, CaseIterable, Identifiable, Sendable {
    case tabBar = "底部导航栏"
    case bookshelf = "书架与发现"
    case readerHUD = "阅读器工具栏"
    case settings = "设置功能入口"

    var id: String { rawValue }
}

/// Complete registry of customizable interactive icon slots across the entire app.
enum ThemeIconSlot: String, CaseIterable, Identifiable, Codable, Sendable {
    // Tab Bar
    case tabBookshelf
    case tabDiscover
    case tabJournal
    case tabSettings
    case tabSearch

    // Bookshelf & Discover
    case bookshelfImport
    case bookshelfRadar
    case bookshelfStats
    case discoverFilter

    // Reader Top & Bottom HUD
    case readerBack
    case readerAutoPage
    case readerSearch
    case readerSourceSwitch
    case readerBookmark
    case readerTOC
    case readerComments
    case readerTTS
    case readerNight
    case readerTypography
    case readerAI
    case readerHighlight

    // Settings Rows (all Level-1 entries independently themeable)
    case settingsTheme
    case settingsSources
    case settingsAPI
    case settingsOPDS
    case settingsTypography
    case settingsEyeCare
    case settingsLaunchAnimation
    case settingsTTS
    case settingsAI
    case settingsNotes
    case settingsReplace
    case settingsHighlight
    case settingsWebDAV
    case settingsWiFi
    case settingsDownloads
    case settingsChapterCache
    case settingsStorage
    case settingsPrivacy
    case settingsLogs

    var id: String { rawValue }

    var group: ThemeIconGroup {
        switch self {
        case .tabBookshelf, .tabDiscover, .tabJournal, .tabSettings, .tabSearch:
            return .tabBar
        case .bookshelfImport, .bookshelfRadar, .bookshelfStats, .discoverFilter:
            return .bookshelf
        case .readerBack, .readerAutoPage, .readerSearch, .readerSourceSwitch, .readerBookmark,
             .readerTOC, .readerComments, .readerTTS, .readerNight, .readerTypography,
             .readerAI, .readerHighlight:
            return .readerHUD
        case .settingsTheme, .settingsSources, .settingsAPI, .settingsOPDS,
             .settingsTypography, .settingsEyeCare, .settingsLaunchAnimation, .settingsTTS, .settingsAI, .settingsNotes,
             .settingsReplace, .settingsHighlight, .settingsWebDAV, .settingsWiFi,
             .settingsDownloads, .settingsChapterCache, .settingsStorage, .settingsPrivacy, .settingsLogs:
            return .settings
        }
    }

    var displayName: String {
        switch self {
        case .tabBookshelf: return "书架"
        case .tabDiscover: return "发现"
        case .tabJournal: return "手账"
        case .tabSettings: return "设置"
        case .tabSearch: return "搜索"
        case .bookshelfImport: return "导入书籍"
        case .bookshelfRadar: return "追更雷达"
        case .bookshelfStats: return "阅读手账"
        case .discoverFilter: return "发现分类"
        case .readerBack: return "返回"
        case .readerAutoPage: return "自动翻页"
        case .readerSearch: return "书内搜索"
        case .readerSourceSwitch: return "切换书源"
        case .readerBookmark: return "书签"
        case .readerTOC: return "目录"
        case .readerComments: return "章评"
        case .readerTTS: return "听书"
        case .readerNight: return "日夜切换"
        case .readerTypography: return "排版设置"
        case .readerAI: return "AI 伴读"
        case .readerHighlight: return "正文高亮"
        case .settingsTheme: return "主题工坊"
        case .settingsSources: return "开源书源"
        case .settingsAPI: return "自有 API"
        case .settingsOPDS: return "私有书库 OPDS"
        case .settingsTypography: return "默认排版"
        case .settingsEyeCare: return "护眼模式"
        case .settingsLaunchAnimation: return "启动动画"
        case .settingsTTS: return "听书语音"
        case .settingsAI: return "AI 伴读"
        case .settingsNotes: return "摘录划线"
        case .settingsReplace: return "净化规则"
        case .settingsHighlight: return "高亮规则"
        case .settingsWebDAV: return "WebDAV 备份"
        case .settingsWiFi: return "Wi-Fi 传书"
        case .settingsDownloads: return "离线下载"
        case .settingsChapterCache: return "章节缓存"
        case .settingsStorage: return "缓存存储"
        case .settingsPrivacy: return "隐私锁"
        case .settingsLogs: return "诊断日志"
        }
    }

    var defaultSymbol: String {
        switch self {
        case .tabBookshelf: return "books.vertical.fill"
        case .tabDiscover: return "safari"
        case .tabJournal: return "chart.bar.xaxis"
        case .tabSettings: return "gearshape"
        case .tabSearch: return "magnifyingglass"
        case .bookshelfImport: return "plus"
        case .bookshelfRadar: return "dot.radiowaves.left.and.right"
        case .bookshelfStats: return "chart.bar.xaxis"
        case .discoverFilter: return "line.3.horizontal.decrease.circle"
        case .readerBack: return "chevron.left"
        case .readerAutoPage: return "play.circle"
        case .readerSearch: return "magnifyingglass"
        case .readerSourceSwitch: return "arrow.triangle.2.circlepath"
        case .readerBookmark: return "bookmark"
        case .readerTOC: return "list.bullet"
        case .readerComments: return "bubble.left.and.bubble.right"
        case .readerTTS: return "headphones"
        case .readerNight: return "moon.fill"
        case .readerTypography: return "textformat.size"
        case .readerAI: return "sparkles"
        case .readerHighlight: return "highlighter"
        case .settingsTheme: return "paintpalette"
        case .settingsSources: return "doc.text.magnifyingglass"
        case .settingsAPI: return "server.rack"
        case .settingsOPDS: return "books.vertical.circle"
        case .settingsTypography: return "textformat.size"
        case .settingsEyeCare: return "eye.circle"
        case .settingsLaunchAnimation: return "sparkles.tv"
        case .settingsTTS: return "headphones"
        case .settingsAI: return "sparkles"
        case .settingsNotes: return "quote.opening"
        case .settingsReplace: return "wand.and.stars"
        case .settingsHighlight: return "highlighter"
        case .settingsWebDAV: return "externaldrive.badge.icloud"
        case .settingsWiFi: return "wifi"
        case .settingsDownloads: return "arrow.down.circle"
        case .settingsChapterCache: return "square.stack.3d.down.right"
        case .settingsStorage: return "internaldrive"
        case .settingsPrivacy: return "faceid"
        case .settingsLogs: return "stethoscope"
        }
    }

    var suggestedSymbols: [String] {
        switch self {
        case .tabBookshelf:
            return ["books.vertical.fill", "books.vertical", "book.closed.fill", "book.pages", "text.book.closed.fill", "bookmark.square.fill"]
        case .tabDiscover:
            return ["safari", "safari.fill", "flame", "flame.fill", "sparkles", "globe.asia.australia.fill"]
        case .tabJournal:
            return ["chart.bar.xaxis", "book.pages.fill", "calendar", "flame.fill", "note.text", "clock.fill"]
        case .tabSettings:
            return ["gearshape", "gearshape.fill", "slider.horizontal.3", "paintpalette.fill", "wrench.and.screwdriver.fill", "switch.2"]
        case .tabSearch:
            return ["magnifyingglass", "magnifyingglass.circle.fill", "text.magnifyingglass", "doc.text.magnifyingglass", "sparkle.magnifyingglass"]
        case .bookshelfImport:
            return ["plus", "plus.circle.fill", "square.and.arrow.down", "tray.and.arrow.down.fill", "doc.badge.plus"]
        case .bookshelfRadar:
            return ["dot.radiowaves.left.and.right", "antenna.radiowaves.left.and.right", "arrow.clockwise.circle", "bell.badge"]
        case .bookshelfStats:
            return ["chart.bar.xaxis", "calendar", "book.pages", "flame.fill", "clock"]
        case .discoverFilter:
            return ["line.3.horizontal.decrease.circle", "slider.horizontal.3", "square.grid.2x2", "tag"]
        case .readerBack:
            return ["chevron.left", "chevron.left.circle.fill", "arrow.left", "arrow.backward.circle", "xmark"]
        case .readerAutoPage:
            return ["play.circle", "play.circle.fill", "play.fill", "forward.circle", "timer"]
        case .readerSearch:
            return ["magnifyingglass", "magnifyingglass.circle.fill", "doc.text.magnifyingglass", "text.magnifyingglass"]
        case .readerSourceSwitch:
            return ["arrow.triangle.2.circlepath", "arrow.2.squarepath", "arrow.left.arrow.right", "globe", "network"]
        case .readerBookmark:
            return ["bookmark", "bookmark.fill", "bookmark.circle.fill", "star", "tag.fill"]
        case .readerTOC:
            return ["list.bullet", "list.bullet.indent", "text.alignleft", "book.pages", "sidebar.left"]
        case .readerComments:
            return ["bubble.left.and.bubble.right", "bubble.left.and.bubble.right.fill", "text.bubble", "text.bubble.fill", "quote.bubble.fill"]
        case .readerTTS:
            return ["headphones", "headphones.circle.fill", "waveform", "speaker.wave.2.fill", "earbuds"]
        case .readerNight:
            return ["moon.fill", "moon.stars.fill", "moon.circle.fill", "sun.max.fill", "circle.lefthalf.filled"]
        case .readerTypography:
            return ["textformat.size", "textformat", "a.circle.fill", "character.book.closed.fill", "slider.horizontal.3"]
        case .readerAI:
            return ["sparkles", "wand.and.stars", "brain.head.profile", "bubble.left.and.exclamationmark.bubble.right"]
        case .readerHighlight:
            return ["highlighter", "pencil.tip", "paintbrush", "text.badge.star"]
        case .settingsTheme:
            return ["paintpalette", "paintpalette.fill", "swatchpalette", "drop.fill", "sparkles"]
        case .settingsSources:
            return ["doc.text.magnifyingglass", "books.vertical", "tray.full.fill", "shippingbox.fill", "globe"]
        case .settingsAPI:
            return ["server.rack", "cloud.fill", "network", "bolt.horizontal.fill", "cpu"]
        case .settingsOPDS:
            return ["books.vertical.circle", "books.vertical.fill", "building.columns.fill", "globe", "folder.badge.person.crop"]
        case .settingsTypography:
            return ["textformat.size", "textformat", "character.book.closed.fill", "a.circle.fill", "slider.horizontal.3"]
        case .settingsEyeCare:
            return ["eye.circle", "eye.fill", "sun.haze.fill", "book.pages.fill", "sparkles.rectangle.stack"]
        case .settingsLaunchAnimation:
            return ["sparkles.tv", "play.rectangle.fill", "film.fill", "wand.and.stars", "sparkles"]
        case .settingsTTS:
            return ["headphones", "headphones.circle.fill", "waveform", "speaker.wave.2.fill", "mic.fill"]
        case .settingsAI:
            return ["sparkles", "wand.and.stars", "brain.head.profile", "bubble.left.and.text.bubble.right.fill", "cpu"]
        case .settingsNotes:
            return ["quote.opening", "quote.bubble.fill", "bookmark.fill", "note.text", "pencil.and.outline"]
        case .settingsReplace:
            return ["wand.and.stars", "sparkles", "scissors", "line.3.horizontal.decrease.circle.fill", "eraser.fill"]
        case .settingsHighlight:
            return ["highlighter", "pencil.tip", "paintbrush.fill", "text.badge.star", "sparkle"]
        case .settingsWebDAV:
            return ["externaldrive.badge.icloud", "icloud.fill", "arrow.triangle.2.circlepath.icloud.fill", "folder.fill", "archivebox.fill"]
        case .settingsWiFi:
            return ["wifi", "wifi.circle.fill", "laptopcomputer.and.iphone", "arrow.up.arrow.down.circle.fill", "antenna.radiowaves.left.and.right"]
        case .settingsDownloads:
            return ["arrow.down.circle", "arrow.down.circle.fill", "icloud.and.arrow.down.fill", "tray.and.arrow.down.fill", "square.and.arrow.down"]
        case .settingsChapterCache:
            return ["square.stack.3d.down.right", "square.stack.3d.down.right.fill", "arrow.down.doc", "tray.and.arrow.down", "bolt.horizontal.circle"]
        case .settingsStorage:
            return ["internaldrive", "externaldrive.fill", "cylinder.split.1x2.fill", "chart.pie.fill", "trash.circle"]
        case .settingsPrivacy:
            return ["faceid", "lock.shield.fill", "lock.fill", "key.fill", "eye.slash.fill"]
        case .settingsLogs:
            return ["stethoscope", "doc.text.magnifyingglass", "terminal", "waveform.path.ecg"]
        }
    }

    static func slots(in group: ThemeIconGroup) -> [ThemeIconSlot] {
        allCases.filter { $0.group == group }
    }
}

/// One-tap icon style presets so users can restyle all 20 interactive icons instantly.
enum ThemeIconPackPreset: String, CaseIterable, Identifiable, Sendable {
    case defaultOutline = "书房默认"
    case solidClassic = "典雅实心"
    case roundedBadge = "圆框徽章"

    var id: String { rawValue }

    func overrides() -> [String: ThemeIconOverride] {
        switch self {
        case .defaultOutline:
            return [:]
        case .solidClassic:
            return [
                ThemeIconSlot.tabBookshelf.rawValue: ThemeIconOverride(symbolName: "book.closed.fill"),
                ThemeIconSlot.tabDiscover.rawValue: ThemeIconOverride(symbolName: "safari.fill"),
                ThemeIconSlot.tabJournal.rawValue: ThemeIconOverride(symbolName: "chart.bar.xaxis"),
                ThemeIconSlot.tabSettings.rawValue: ThemeIconOverride(symbolName: "gearshape.fill"),
                ThemeIconSlot.tabSearch.rawValue: ThemeIconOverride(symbolName: "text.magnifyingglass"),
                ThemeIconSlot.readerAutoPage.rawValue: ThemeIconOverride(symbolName: "play.circle.fill"),
                ThemeIconSlot.readerBookmark.rawValue: ThemeIconOverride(symbolName: "bookmark.fill"),
                ThemeIconSlot.readerComments.rawValue: ThemeIconOverride(symbolName: "bubble.left.and.bubble.right.fill"),
                ThemeIconSlot.readerTTS.rawValue: ThemeIconOverride(symbolName: "speaker.wave.2.fill"),
                ThemeIconSlot.readerNight.rawValue: ThemeIconOverride(symbolName: "moon.stars.fill"),
                ThemeIconSlot.readerTypography.rawValue: ThemeIconOverride(symbolName: "character.book.closed.fill"),
                ThemeIconSlot.settingsPrivacy.rawValue: ThemeIconOverride(symbolName: "lock.shield.fill")
            ]
        case .roundedBadge:
            return [
                ThemeIconSlot.tabBookshelf.rawValue: ThemeIconOverride(symbolName: "bookmark.square.fill"),
                ThemeIconSlot.tabDiscover.rawValue: ThemeIconOverride(symbolName: "sparkles"),
                ThemeIconSlot.tabJournal.rawValue: ThemeIconOverride(symbolName: "book.pages.fill"),
                ThemeIconSlot.tabSettings.rawValue: ThemeIconOverride(symbolName: "slider.horizontal.3"),
                ThemeIconSlot.tabSearch.rawValue: ThemeIconOverride(symbolName: "magnifyingglass.circle.fill"),
                ThemeIconSlot.readerBack.rawValue: ThemeIconOverride(symbolName: "chevron.left.circle.fill"),
                ThemeIconSlot.readerAutoPage.rawValue: ThemeIconOverride(symbolName: "forward.circle"),
                ThemeIconSlot.readerSearch.rawValue: ThemeIconOverride(symbolName: "magnifyingglass.circle.fill"),
                ThemeIconSlot.readerBookmark.rawValue: ThemeIconOverride(symbolName: "bookmark.circle.fill"),
                ThemeIconSlot.readerComments.rawValue: ThemeIconOverride(symbolName: "quote.bubble.fill"),
                ThemeIconSlot.readerTTS.rawValue: ThemeIconOverride(symbolName: "headphones.circle.fill"),
                ThemeIconSlot.readerNight.rawValue: ThemeIconOverride(symbolName: "moon.circle.fill"),
                ThemeIconSlot.readerTypography.rawValue: ThemeIconOverride(symbolName: "a.circle.fill"),
                ThemeIconSlot.settingsWiFi.rawValue: ThemeIconOverride(symbolName: "wifi.circle.fill")
            ]
        }
    }
}

extension ThemeIconSlot {
    private static let symbolValidityLock = NSLock()
    nonisolated(unsafe) private static var symbolValidityCache: [String: Bool] = [:]

    /// Validates that an SF Symbol actually exists on this iOS runtime so AI-generated
    /// or typo'd symbol names never render blank icons.
    static func isValidSystemSymbol(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        symbolValidityLock.lock()
        if let cached = symbolValidityCache[trimmed] {
            symbolValidityLock.unlock()
            return cached
        }
        symbolValidityLock.unlock()

        let valid = UIImage(systemName: trimmed) != nil
        symbolValidityLock.lock()
        symbolValidityCache[trimmed] = valid
        symbolValidityLock.unlock()
        return valid
    }

    /// Resolves the active `ThemeIconOverride` for this slot, allowing `tabJournal` to
    /// fall back seamlessly to legacy `bookshelfStats` overrides on older theme packs.
    func resolvedOverride(in pack: ThemePack) -> ThemeIconOverride? {
        if let direct = pack.iconOverrides[rawValue] {
            return direct
        }
        if self == .tabJournal {
            return pack.iconOverrides[ThemeIconSlot.bookshelfStats.rawValue]
        }
        return nil
    }

    /// Resolves a guaranteed-valid SF Symbol name for this slot (falling back to `fallback`
    /// or `defaultSymbol` if a theme override specifies an unrecognized SF Symbol name).
    func resolvedSymbolName(in pack: ThemePack, fallback: String? = nil) -> String {
        if let customSymbol = resolvedOverride(in: pack)?.symbolName,
           Self.isValidSystemSymbol(customSymbol) {
            return customSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let fallback, Self.isValidSystemSymbol(fallback) {
            return fallback
        }
        return defaultSymbol
    }
}

/// Renders an icon for a given `ThemeIconSlot` respecting custom PNG/JPG images and SF Symbol overrides
/// from the active `ThemePack` (or an explicit preview `ThemePack`).
struct ThemeSlotIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let slot: ThemeIconSlot
    var size: CGFloat = 17
    var weight: Font.Weight = .medium
    /// Optional explicit point size for custom PNG/JPG sticker icons (which often carry transparent margins).
    var customImageSize: CGFloat? = nil
    /// Optional dynamic state symbol (e.g. `bookmark.fill` or `sun.max.fill`) used when the slot is NOT customized.
    var fallbackSymbol: String? = nil
    /// Whether the icon is currently in a selected state (used for 4-state bottom tab icons).
    var isSelected: Bool = false
    /// Optional explicit pack override (used inside ThemeEditor previews).
    var explicitPack: ThemePack? = nil

    private var activePack: ThemePack {
        explicitPack ?? themeManager.effectivePack(for: colorScheme)
    }

    private var activeOverride: ThemeIconOverride? {
        slot.resolvedOverride(in: activePack)
    }

    var body: some View {
        if let ov = activeOverride,
           let resolvedName = ov.resolvedImageFilename(isDark: colorScheme == .dark, isSelected: isSelected),
           let img = ThemeAssetStore.shared.image(named: resolvedName) {
            let imgSide = customImageSize ?? (size + 4)
            Image(uiImage: img)
                .renderingMode(ov.useOriginalColors ? .original : .template)
                .resizable()
                .scaledToFit()
                .frame(width: imgSide, height: imgSide)
        } else {
            let symbolName = slot.resolvedSymbolName(in: activePack, fallback: fallbackSymbol)
            Image(systemName: symbolName)
                .font(.system(size: size, weight: weight))
        }
    }
}

/// Settings-row themed icon renderer: custom PNG/JPG stickers fill crisp 28×28 bounds without
/// a cramped background square, while SF Symbols follow `palette.settingsCard.iconBadgeStyle`.
struct SettingsThemedIconBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let slot: ThemeIconSlot
    let palette: AppSkinPalette
    var explicitPack: ThemePack? = nil
    /// Inside SwiftUI `Menu` labels on iOS 26+, native `.glassEffect` gets lifted to the full Menu bounds
    /// and floats as an empty centered circle. Use a local frosted circle in that context.
    var insideMenu: Bool = false

    private var activePack: ThemePack {
        explicitPack ?? themeManager.effectivePack(for: colorScheme)
    }

    private var activeOverride: ThemeIconOverride? {
        slot.resolvedOverride(in: activePack)
    }

    var body: some View {
        if let ov = activeOverride,
           let img = ThemeAssetStore.shared.image(named: ov.imageFilename) {
            Image(uiImage: img)
                .renderingMode(ov.useOriginalColors ? .original : .template)
                .resizable()
                .scaledToFill()
                .foregroundStyle(palette.accent)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(width: 30, height: 30)
        } else {
            let symbolName = slot.resolvedSymbolName(in: activePack)
            ThemedSymbolIconBadge(
                systemImage: symbolName,
                palette: palette,
                insideMenu: insideMenu
            )
        }
    }
}

/// Renders an SF Symbol inside the active theme's icon badge (CSS override first, else preset style).
struct ThemedSymbolIconBadge: View {
    let systemImage: String
    let palette: AppSkinPalette
    var insideMenu: Bool = false

    var body: some View {
        let compiled = palette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: palette)
        if let badgeBlock = compiled.iconBadgeCSSBlock {
            let fgColor: Color = {
                if let token = badgeBlock.color {
                    let ui = token.resolveUIColor(
                        accent: compiled.resolvedAccentUIColor,
                        ink: compiled.resolvedInkUIColor,
                        secondaryInk: compiled.resolvedSecondaryInkUIColor,
                        paper: compiled.resolvedPaperUIColor
                    )
                    return Color(uiColor: ui)
                }
                return palette.accent
            }()
            let symbolSize = min(max(badgeBlock.fontSize?.resolve(relativeTo: 14) ?? 14, 10), 20)
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(fgColor)
                .frame(width: 30, height: 30)
                .readerCSSBox(
                    badgeBlock,
                    accent: compiled.resolvedAccentUIColor,
                    ink: compiled.resolvedInkUIColor,
                    secondaryInk: compiled.resolvedSecondaryInkUIColor,
                    paper: compiled.resolvedPaperUIColor
                )
        } else {
            switch palette.settingsCard.iconBadgeStyle {
            case .tintedRounded:
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 30, height: 30)
                    .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            case .glassCircle:
                let icon = Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 30, height: 30)
                if insideMenu {
                    icon
                        .background {
                            Circle()
                                .fill(.ultraThinMaterial)
                                .overlay {
                                    Circle().fill(palette.cardSurface.opacity(0.32))
                                }
                        }
                        .overlay(
                            Circle().strokeBorder(
                                palette.isDarkAppearance ? Color.white.opacity(0.18) : Color.white.opacity(0.75),
                                lineWidth: 0.75
                            )
                        )
                } else {
                    icon.liquidGlassSurface(palette, in: Circle())
                }
            case .outline:
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 30, height: 30)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.1)
                    )
            case .plain:
                Image(systemName: systemImage)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 30, height: 30)
            }
        }
    }
}

/// TabView-friendly label supporting custom PNG/JPG tab icons scaled to standard 24×24pt UIKit tab-bar bounds.
struct ThemeTabLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let title: String
    let slot: ThemeIconSlot

    var body: some View {
        let pack = themeManager.effectivePack(for: colorScheme)
        let ov = slot.resolvedOverride(in: pack)
        if let ov, let scaled = ThemeAssetStore.shared.tabBarImage(named: ov.imageFilename, originalColors: ov.useOriginalColors) {
            Label {
                Text(title)
            } icon: {
                Image(uiImage: scaled)
            }
        } else {
            Label(title, systemImage: slot.resolvedSymbolName(in: pack))
        }
    }
}

/// Menu-friendly label supporting both custom SF Symbol and custom PNG/JPG overrides inside SwiftUI `Menu`.
struct ThemeMenuLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let title: String
    let slot: ThemeIconSlot
    var fallbackSymbol: String? = nil

    var body: some View {
        let pack = themeManager.effectivePack(for: colorScheme)
        let ov = slot.resolvedOverride(in: pack)
        if let ov, let scaled = ThemeAssetStore.shared.tabBarImage(named: ov.imageFilename, originalColors: ov.useOriginalColors) {
            Label {
                Text(title)
            } icon: {
                Image(uiImage: scaled)
            }
        } else {
            Label(title, systemImage: slot.resolvedSymbolName(in: pack, fallback: fallbackSymbol))
        }
    }
}
