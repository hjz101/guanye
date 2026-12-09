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

    // Settings Rows
    case settingsTheme
    case settingsSources
    case settingsAPI
    case settingsReplace
    case settingsWiFi
    case settingsWebDAV
    case settingsPrivacy
    case settingsLogs

    var id: String { rawValue }

    var group: ThemeIconGroup {
        switch self {
        case .tabBookshelf, .tabDiscover, .tabSettings, .tabSearch:
            return .tabBar
        case .bookshelfImport, .bookshelfRadar, .bookshelfStats, .discoverFilter:
            return .bookshelf
        case .readerBack, .readerAutoPage, .readerSearch, .readerSourceSwitch, .readerBookmark,
             .readerTOC, .readerComments, .readerTTS, .readerNight, .readerTypography,
             .readerAI, .readerHighlight:
            return .readerHUD
        case .settingsTheme, .settingsSources, .settingsAPI, .settingsReplace,
             .settingsWiFi, .settingsWebDAV, .settingsPrivacy, .settingsLogs:
            return .settings
        }
    }

    var displayName: String {
        switch self {
        case .tabBookshelf: return "书架"
        case .tabDiscover: return "发现"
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
        case .settingsReplace: return "净化规则"
        case .settingsWiFi: return "Wi-Fi 传书"
        case .settingsWebDAV: return "WebDAV 云备份"
        case .settingsPrivacy: return "隐私锁"
        case .settingsLogs: return "诊断日志"
        }
    }

    var defaultSymbol: String {
        switch self {
        case .tabBookshelf: return "books.vertical.fill"
        case .tabDiscover: return "safari"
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
        case .settingsReplace: return "wand.and.stars"
        case .settingsWiFi: return "wifi"
        case .settingsWebDAV: return "externaldrive.badge.icloud"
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
        case .settingsReplace:
            return ["wand.and.stars", "sparkles", "scissors", "line.3.horizontal.decrease.circle.fill", "eraser.fill"]
        case .settingsWiFi:
            return ["wifi", "wifi.circle.fill", "laptopcomputer.and.iphone", "arrow.up.arrow.down.circle.fill", "antenna.radiowaves.left.and.right"]
        case .settingsWebDAV:
            return ["externaldrive.badge.icloud", "icloud.fill", "arrow.triangle.2.circlepath.icloud.fill", "folder.fill", "archivebox.fill"]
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

/// Renders an icon for a given `ThemeIconSlot` respecting custom PNG/JPG images and SF Symbol overrides
/// from the active `ThemePack` (or an explicit preview `ThemePack`).
struct ThemeSlotIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let slot: ThemeIconSlot
    var size: CGFloat = 17
    var weight: Font.Weight = .medium
    /// Optional dynamic state symbol (e.g. `bookmark.fill` or `sun.max.fill`) used when the slot is NOT customized.
    var fallbackSymbol: String? = nil
    /// Optional explicit pack override (used inside ThemeEditor previews).
    var explicitPack: ThemePack? = nil

    private var activeOverride: ThemeIconOverride? {
        let pack = explicitPack ?? themeManager.effectivePack(for: colorScheme)
        return pack.iconOverrides[slot.rawValue]
    }

    var body: some View {
        if let ov = activeOverride,
           let img = ThemeAssetStore.shared.image(named: ov.imageFilename) {
            Image(uiImage: img)
                .renderingMode(ov.useOriginalColors ? .original : .template)
                .resizable()
                .scaledToFit()
                .frame(width: size + 2, height: size + 2)
        } else {
            let symbolName: String = {
                if let customSymbol = activeOverride?.symbolName, !customSymbol.isEmpty {
                    return customSymbol
                }
                return fallbackSymbol ?? slot.defaultSymbol
            }()
            Image(systemName: symbolName)
                .font(.system(size: size, weight: weight))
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
        let ov = themeManager.effectivePack(for: colorScheme).iconOverrides[slot.rawValue]
        if let ov, let scaled = ThemeAssetStore.shared.tabBarImage(named: ov.imageFilename, originalColors: ov.useOriginalColors) {
            Label {
                Text(title)
            } icon: {
                Image(uiImage: scaled)
            }
        } else {
            let symbol = (ov?.symbolName?.isEmpty == false) ? ov!.symbolName! : slot.defaultSymbol
            Label(title, systemImage: symbol)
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
        let ov = themeManager.effectivePack(for: colorScheme).iconOverrides[slot.rawValue]
        if let ov, let scaled = ThemeAssetStore.shared.tabBarImage(named: ov.imageFilename, originalColors: ov.useOriginalColors) {
            Label {
                Text(title)
            } icon: {
                Image(uiImage: scaled)
            }
        } else {
            let symbol = (ov?.symbolName?.isEmpty == false) ? ov!.symbolName! : (fallbackSymbol ?? slot.defaultSymbol)
            Label(title, systemImage: symbol)
        }
    }
}
