import SwiftUI
import UIKit

enum ThemeIconGroup: String, CaseIterable, Identifiable, Sendable {
    case tabBar = "底部导航栏"
    case bookshelf = "书架·发现·手帐"
    case readerHUD = "阅读与听书"
    case settings = "设置入口"
    case themeStudio = "外观目录"

    var id: String { rawValue }
}

/// Complete registry of customizable interactive icon slots across the entire app.
enum ThemeIconSlot: String, CaseIterable, Identifiable, Codable, Sendable {
    // Tab Bar (6)
    case tabBookshelf
    case tabDiscover
    case tabAICompanion
    case tabJournal
    case tabSettings
    case tabSearch

    // Bookshelf, Discover & Journal Top Bars & Menus (27)
    case bookshelfImport
    case bookshelfImportFile
    case bookshelfWebArticle
    case bookshelfRadar
    case bookshelfDailyDigest
    case bookshelfStats
    case bookshelfMore
    case bookshelfSearch
    case bookshelfFullTextSearch
    case bookshelfLayoutMode
    case bookshelfProgressStyle
    case bookshelfSortOrder
    case bookshelfCollections
    case bookshelfBlindBox
    case bookshelfHealthCheck
    case bookshelfBatchCover
    case bookshelfFattenGoal
    case bookshelfBatchManage
    case bookshelfPrivateVault
    case discoverFilter
    case discoverTasteFilter
    case discoverSort
    case discoverManage
    case discoverBooklistPlaza
    case companionKnowledgeBrain
    case companionAddBook
    case journalAddWidget
    case journalEditLayout
    case journalTools
    case journalCalendar

    // Reader Top/Bottom HUD & Audiobook Console (20)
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
    case aiMascotAvatar
    case readerHighlight
    case readerMore
    case readerSplitCompanion
    case readerRefresh
    case audioVoiceEngine
    case audioEnhance
    case audioAmbient
    case audioSleepTimer
    case audioTOC
    case audioPodcast
    case audioSubtitles

    // Settings Rows (all Level-1 & Level-2 entries independently themeable, 27)
    case settingsTheme
    case settingsSources
    case settingsAPI
    case settingsOPDS
    case settingsTypography
    case settingsEyeCare
    case settingsIPadLayout
    case settingsSceneAutomation
    case settingsLaunchAnimation
    case settingsTTS
    case settingsAI
    case settingsReadingStats
    case settingsNotes
    case settingsReplace
    case settingsHighlight
    case settingsContextualTypesetting
    case settingsSmartFormat
    case settingsCloudSpace
    case settingsICloud
    case settingsWebDAV
    case settingsTimeMachine
    case settingsWiFi
    case settingsDownloads
    case settingsChapterCache
    case settingsStorage
    case settingsPrivacy
    case settingsLogs

    // Theme Studio Directory Rows (14)
    case themeSwitcher
    case themeOnlineStore
    case themeReaderStyle
    case themeTabIcons
    case themeVibeBundle
    case themeBookshelfCover
    case themePageWallpaper
    case themeCardAppearance
    case themeGlobalFont
    case themeAssetLibrary
    case themePhotoWizard
    case themeImportPack
    case themeLiveBridge
    case themeAIGuide

    var id: String { rawValue }

    var group: ThemeIconGroup {
        switch self {
        case .tabBookshelf, .tabDiscover, .tabAICompanion, .tabJournal, .tabSettings, .tabSearch:
            return .tabBar
        case .bookshelfImport, .bookshelfImportFile, .bookshelfWebArticle,
             .bookshelfRadar, .bookshelfDailyDigest, .bookshelfStats, .bookshelfMore,
             .bookshelfSearch, .bookshelfFullTextSearch, .bookshelfLayoutMode,
             .bookshelfProgressStyle, .bookshelfSortOrder, .bookshelfCollections,
             .bookshelfBlindBox, .bookshelfHealthCheck, .bookshelfBatchCover,
             .bookshelfFattenGoal, .bookshelfBatchManage, .bookshelfPrivateVault,
             .discoverFilter, .discoverTasteFilter, .discoverSort, .discoverManage,
             .discoverBooklistPlaza, .companionKnowledgeBrain, .companionAddBook,
             .journalAddWidget, .journalEditLayout, .journalTools, .journalCalendar:
            return .bookshelf
        case .readerBack, .readerAutoPage, .readerSearch, .readerSourceSwitch, .readerBookmark,
             .readerTOC, .readerComments, .readerTTS, .readerNight, .readerTypography,
             .readerAI, .aiMascotAvatar, .readerHighlight, .readerMore, .readerSplitCompanion, .readerRefresh,
             .audioVoiceEngine, .audioEnhance, .audioAmbient, .audioSleepTimer, .audioTOC,
             .audioPodcast, .audioSubtitles:
            return .readerHUD
        case .settingsTheme, .settingsSources, .settingsAPI, .settingsOPDS,
             .settingsTypography, .settingsEyeCare, .settingsIPadLayout, .settingsSceneAutomation, .settingsLaunchAnimation,
             .settingsTTS, .settingsAI, .settingsReadingStats, .settingsNotes,
             .settingsReplace, .settingsHighlight, .settingsContextualTypesetting, .settingsSmartFormat,
             .settingsCloudSpace, .settingsICloud, .settingsWebDAV, .settingsTimeMachine, .settingsWiFi,
             .settingsDownloads, .settingsChapterCache, .settingsStorage, .settingsPrivacy, .settingsLogs:
            return .settings
        case .themeSwitcher, .themeOnlineStore, .themeReaderStyle, .themeTabIcons, .themeVibeBundle, .themeBookshelfCover,
             .themePageWallpaper, .themeCardAppearance, .themeGlobalFont, .themeAssetLibrary,
             .themePhotoWizard, .themeImportPack, .themeLiveBridge, .themeAIGuide:
            return .themeStudio
        }
    }

    var displayName: String {
        switch self {
        case .tabBookshelf: return "书架"
        case .tabDiscover: return "发现"
        case .tabAICompanion: return "伴读"
        case .tabJournal: return "手账"
        case .tabSettings: return "设置"
        case .tabSearch: return "搜索"
        case .bookshelfImport: return "导入书籍"
        case .bookshelfImportFile: return "从文件导入"
        case .bookshelfWebArticle: return "收录网页长文"
        case .bookshelfRadar: return "追更雷达"
        case .bookshelfDailyDigest: return "今日合刊"
        case .bookshelfStats: return "阅读手账"
        case .bookshelfMore: return "书架更多"
        case .bookshelfSearch: return "搜索书架"
        case .bookshelfFullTextSearch: return "全书库全文检索"
        case .bookshelfLayoutMode: return "书架视图"
        case .bookshelfProgressStyle: return "进度图案"
        case .bookshelfSortOrder: return "排序方式"
        case .bookshelfCollections: return "作品合集"
        case .bookshelfBlindBox: return "书荒盲盒"
        case .bookshelfHealthCheck: return "书架一键体检"
        case .bookshelfBatchCover: return "批量补齐封面"
        case .bookshelfFattenGoal: return "养肥开宰提醒"
        case .bookshelfBatchManage: return "批量整理书籍"
        case .bookshelfPrivateVault: return "藏书暗格"
        case .discoverFilter: return "发现分类"
        case .discoverTasteFilter: return "口味防雷"
        case .discoverSort: return "书源排序"
        case .discoverManage: return "发现管理"
        case .discoverBooklistPlaza: return "书荒广场"
        case .companionKnowledgeBrain: return "AI 知识大脑"
        case .companionAddBook: return "新建 AI 档案"
        case .journalAddWidget: return "添加组件"
        case .journalEditLayout: return "编辑手账"
        case .journalTools: return "手账工具箱"
        case .journalCalendar: return "阅读日历"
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
        case .aiMascotAvatar: return "伴读悬浮形象"
        case .readerHighlight: return "正文高亮"
        case .readerMore: return "阅读更多"
        case .readerSplitCompanion: return "分屏伴读"
        case .readerRefresh: return "刷新章节"
        case .audioVoiceEngine: return "听书音色"
        case .audioEnhance: return "听书增强"
        case .audioAmbient: return "伴读白噪音"
        case .audioSleepTimer: return "睡眠定时"
        case .audioTOC: return "听书目录"
        case .audioPodcast: return "双人 AI 播客"
        case .audioSubtitles: return "实时语音字幕"
        case .settingsTheme: return "主题工坊"
        case .settingsSources: return "开源书源"
        case .settingsAPI: return "自有 API"
        case .settingsOPDS: return "私有书库 OPDS"
        case .settingsTypography: return "默认排版"
        case .settingsEyeCare: return "护眼模式"
        case .settingsIPadLayout: return "iPad 大屏布局"
        case .settingsSceneAutomation: return "昼夜自动换肤"
        case .settingsLaunchAnimation: return "启动动画"
        case .settingsTTS: return "听书语音"
        case .settingsAI: return "AI 伴读"
        case .settingsReadingStats: return "阅读手账统计"
        case .settingsNotes: return "摘录划线"
        case .settingsReplace: return "净化规则"
        case .settingsHighlight: return "高亮规则"
        case .settingsContextualTypesetting: return "语境排版"
        case .settingsSmartFormat: return "网文智能排版"
        case .settingsCloudSpace: return "观页云空间"
        case .settingsICloud: return "iCloud 同步"
        case .settingsWebDAV: return "WebDAV 备份"
        case .settingsTimeMachine: return "本地备份与时光机"
        case .settingsWiFi: return "Wi-Fi 传书"
        case .settingsDownloads: return "离线下载"
        case .settingsChapterCache: return "章节缓存"
        case .settingsStorage: return "缓存存储"
        case .settingsPrivacy: return "隐私锁"
        case .settingsLogs: return "诊断日志"
        case .themeSwitcher: return "主题切换"
        case .themeOnlineStore: return "在线主题广场"
        case .themeReaderStyle: return "阅读界面"
        case .themeTabIcons: return "底栏与图标"
        case .themeVibeBundle: return "启动加载与白噪音"
        case .themeBookshelfCover: return "书架与封面"
        case .themePageWallpaper: return "页面壁纸"
        case .themeCardAppearance: return "卡片九宫格"
        case .themeGlobalFont: return "全局字体"
        case .themeAssetLibrary: return "主题素材库"
        case .themePhotoWizard: return "照片生成主题"
        case .themeImportPack: return "导入主题包"
        case .themeLiveBridge: return "AI 实时主题联调"
        case .themeAIGuide: return "AI 主题创作指南"
        }
    }

    var defaultSymbol: String {
        switch self {
        case .tabBookshelf: return "books.vertical.fill"
        case .tabDiscover: return "safari"
        case .tabAICompanion: return "sparkles.rectangle.stack"
        case .tabJournal: return "chart.bar.xaxis"
        case .tabSettings: return "gearshape"
        case .tabSearch: return "magnifyingglass"
        case .bookshelfImport: return "plus"
        case .bookshelfImportFile: return "folder.badge.plus"
        case .bookshelfWebArticle: return "globe.badge.chevron.backward"
        case .bookshelfRadar: return "dot.radiowaves.left.and.right"
        case .bookshelfDailyDigest: return "newspaper.fill"
        case .bookshelfStats: return "chart.bar.xaxis"
        case .bookshelfMore: return "ellipsis"
        case .bookshelfSearch: return "magnifyingglass"
        case .bookshelfFullTextSearch: return "text.magnifyingglass"
        case .bookshelfLayoutMode: return "books.vertical"
        case .bookshelfProgressStyle: return "moonphase.waxing.crescent"
        case .bookshelfSortOrder: return "arrow.up.arrow.down"
        case .bookshelfCollections: return "books.vertical"
        case .bookshelfBlindBox: return "sparkles"
        case .bookshelfHealthCheck: return "wand.and.stars"
        case .bookshelfBatchCover: return "photo.badge.plus"
        case .bookshelfFattenGoal: return "hourglass.badge.plus"
        case .bookshelfBatchManage: return "checklist"
        case .bookshelfPrivateVault: return "lock.shield"
        case .discoverFilter: return "line.3.horizontal.decrease.circle"
        case .discoverTasteFilter: return "slider.horizontal.3"
        case .discoverSort: return "arrow.up.arrow.down"
        case .discoverManage: return "slider.horizontal.3"
        case .discoverBooklistPlaza: return "text.book.closed"
        case .companionKnowledgeBrain: return "brain.head.profile"
        case .companionAddBook: return "plus"
        case .journalAddWidget: return "plus"
        case .journalEditLayout: return "square.grid.2x2"
        case .journalTools: return "sparkles.rectangle.stack"
        case .journalCalendar: return "calendar"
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
        case .aiMascotAvatar: return "sparkles"
        case .readerHighlight: return "highlighter"
        case .readerMore: return "ellipsis"
        case .readerSplitCompanion: return "rectangle.split.2x1"
        case .readerRefresh: return "arrow.clockwise"
        case .audioVoiceEngine: return "person.wave.2"
        case .audioEnhance: return "slider.horizontal.3"
        case .audioAmbient: return "waveform"
        case .audioSleepTimer: return "moon.zzz"
        case .audioTOC: return "list.bullet"
        case .audioPodcast: return "mic.and.signal.meter.fill"
        case .audioSubtitles: return "captions.bubble"
        case .settingsTheme: return "paintpalette"
        case .settingsSources: return "doc.text.magnifyingglass"
        case .settingsAPI: return "server.rack"
        case .settingsOPDS: return "books.vertical.circle"
        case .settingsTypography: return "textformat.size"
        case .settingsEyeCare: return "eye.circle"
        case .settingsIPadLayout: return "ipad.landscape"
        case .settingsSceneAutomation: return "sun.and.horizon.fill"
        case .settingsLaunchAnimation: return "sparkles.tv"
        case .settingsTTS: return "headphones"
        case .settingsAI: return "sparkles"
        case .settingsReadingStats: return "chart.bar.xaxis"
        case .settingsNotes: return "quote.opening"
        case .settingsReplace: return "wand.and.stars"
        case .settingsHighlight: return "highlighter"
        case .settingsContextualTypesetting: return "sparkles.rectangle.stack"
        case .settingsSmartFormat: return "text.alignleft"
        case .settingsCloudSpace: return "icloud.and.arrow.up"
        case .settingsICloud: return "icloud.fill"
        case .settingsWebDAV: return "externaldrive.badge.icloud"
        case .settingsTimeMachine: return "clock.arrow.circlepath"
        case .settingsWiFi: return "wifi"
        case .settingsDownloads: return "arrow.down.circle"
        case .settingsChapterCache: return "square.stack.3d.down.right"
        case .settingsStorage: return "internaldrive"
        case .settingsPrivacy: return "faceid"
        case .settingsLogs: return "stethoscope"
        case .themeSwitcher: return "square.grid.2x2.fill"
        case .themeOnlineStore: return "sparkles.rectangle.stack"
        case .themeReaderStyle: return "book.pages"
        case .themeTabIcons: return "app.badge.checkmark"
        case .themeVibeBundle: return "waveform.and.mic"
        case .themeBookshelfCover: return "books.vertical"
        case .themePageWallpaper: return "photo.on.rectangle.angled"
        case .themeCardAppearance: return "rectangle.3.group"
        case .themeGlobalFont: return "textformat"
        case .themeAssetLibrary: return "photo.stack"
        case .themePhotoWizard: return "wand.and.stars"
        case .themeImportPack: return "square.and.arrow.down"
        case .themeLiveBridge: return "antenna.radiowaves.left.and.right"
        case .themeAIGuide: return "doc.richtext"
        }
    }

    var suggestedSymbols: [String] {
        switch self {
        case .tabBookshelf:
            return ["books.vertical.fill", "books.vertical", "book.closed.fill", "book.pages", "text.book.closed.fill", "bookmark.square.fill"]
        case .tabDiscover:
            return ["safari", "safari.fill", "flame", "flame.fill", "sparkles", "globe.asia.australia.fill"]
        case .tabAICompanion:
            return ["sparkles.rectangle.stack", "sparkles.rectangle.stack.fill", "sparkles", "brain.head.profile", "bubble.left.and.text.bubble.right.fill", "wand.and.stars"]
        case .tabJournal:
            return ["chart.bar.xaxis", "book.pages.fill", "calendar", "flame.fill", "note.text", "clock.fill"]
        case .tabSettings:
            return ["gearshape", "gearshape.fill", "slider.horizontal.3", "paintpalette.fill", "wrench.and.screwdriver.fill", "switch.2"]
        case .tabSearch:
            return ["magnifyingglass", "magnifyingglass.circle.fill", "text.magnifyingglass", "doc.text.magnifyingglass", "sparkle.magnifyingglass"]
        case .bookshelfImport:
            return ["plus", "plus.circle.fill", "square.and.arrow.down", "tray.and.arrow.down.fill", "doc.badge.plus"]
        case .bookshelfImportFile:
            return ["folder.badge.plus", "doc.badge.plus", "tray.and.arrow.down", "square.and.arrow.down"]
        case .bookshelfWebArticle:
            return ["globe.badge.chevron.backward", "globe", "safari", "link.badge.plus"]
        case .bookshelfRadar:
            return ["dot.radiowaves.left.and.right", "antenna.radiowaves.left.and.right", "arrow.clockwise.circle", "bell.badge"]
        case .bookshelfDailyDigest:
            return ["newspaper.fill", "newspaper", "book.pages.fill", "text.book.closed.fill", "sparkles.rectangle.stack"]
        case .bookshelfStats:
            return ["chart.bar.xaxis", "calendar", "book.pages", "flame.fill", "clock"]
        case .bookshelfMore:
            return ["ellipsis", "ellipsis.circle", "line.3.horizontal", "square.grid.2x2"]
        case .bookshelfSearch:
            return ["magnifyingglass", "magnifyingglass.circle", "sparkle.magnifyingglass"]
        case .bookshelfFullTextSearch:
            return ["text.magnifyingglass", "doc.text.magnifyingglass", "magnifyingglass.circle.fill"]
        case .bookshelfLayoutMode:
            return ["books.vertical", "square.grid.2x2", "rectangle.stack", "list.bullet"]
        case .bookshelfProgressStyle:
            return ["moonphase.waxing.crescent", "circle.lefthalf.filled", "gauge.with.dots.needle.33percent", "percent"]
        case .bookshelfSortOrder:
            return ["arrow.up.arrow.down", "arrow.up.arrow.down.circle", "line.3.horizontal.decrease"]
        case .bookshelfCollections:
            return ["books.vertical", "books.vertical.fill", "tray.full", "folder"]
        case .bookshelfBlindBox:
            return ["sparkles", "gift", "dice", "wand.and.stars"]
        case .bookshelfHealthCheck:
            return ["wand.and.stars", "stethoscope", "checkmark.shield", "sparkles"]
        case .bookshelfBatchCover:
            return ["photo.badge.plus", "photo.stack", "photo.artframe", "sparkles.rectangle.stack"]
        case .bookshelfFattenGoal:
            return ["hourglass.badge.plus", "hourglass", "bell.badge", "flame"]
        case .bookshelfBatchManage:
            return ["checklist", "checkmark.circle", "square.and.pencil", "slider.horizontal.3"]
        case .bookshelfPrivateVault:
            return ["lock.shield", "lock.fill", "key.fill", "eye.slash"]
        case .discoverFilter:
            return ["line.3.horizontal.decrease.circle", "slider.horizontal.3", "square.grid.2x2", "tag"]
        case .discoverTasteFilter:
            return ["slider.horizontal.3", "line.3.horizontal.decrease.circle.fill", "sparkles", "shield.lefthalf.filled", "tag.slash"]
        case .discoverSort:
            return ["arrow.up.arrow.down", "arrow.up.arrow.down.circle", "list.number", "line.3.horizontal.decrease"]
        case .discoverManage:
            return ["slider.horizontal.3", "switch.2", "gearshape", "ellipsis.circle"]
        case .discoverBooklistPlaza:
            return ["text.book.closed", "text.book.closed.fill", "books.vertical.fill", "star.bubble.fill", "sparkles"]
        case .companionKnowledgeBrain:
            return ["brain.head.profile", "sparkles.rectangle.stack", "magnifyingglass.circle.fill", "cpu"]
        case .companionAddBook:
            return ["plus", "plus.circle.fill", "book.badge.plus", "sparkles"]
        case .journalAddWidget:
            return ["plus", "plus.circle.fill", "plus.square.on.square", "rectangle.badge.plus"]
        case .journalEditLayout:
            return ["square.grid.2x2", "square.grid.2x2.fill", "slider.horizontal.3", "pencil.circle"]
        case .journalTools:
            return ["sparkles.rectangle.stack", "tray.full", "book.pages", "wand.and.stars"]
        case .journalCalendar:
            return ["calendar", "calendar.badge.checkmark", "calendar.circle", "clock"]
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
        case .aiMascotAvatar:
            return ["sparkles", "wand.and.stars", "hare.fill", "bird.fill", "leaf.fill", "moon.stars.fill"]
        case .readerHighlight:
            return ["highlighter", "pencil.tip", "paintbrush", "text.badge.star"]
        case .readerMore:
            return ["ellipsis", "ellipsis.circle", "line.3.horizontal", "slider.horizontal.3"]
        case .readerSplitCompanion:
            return ["rectangle.split.2x1", "sidebar.right", "rectangle.lefthalf.filled", "book.pages"]
        case .readerRefresh:
            return ["arrow.clockwise", "arrow.clockwise.circle", "arrow.triangle.2.circlepath"]
        case .audioVoiceEngine:
            return ["person.wave.2", "waveform.badge.mic", "mic.fill", "speaker.wave.2.fill"]
        case .audioEnhance:
            return ["slider.horizontal.3", "dial.medium", "tuningfork", "waveform.path.ecg"]
        case .audioAmbient:
            return ["waveform", "waveform.circle.fill", "cloud.rain", "wind", "flame"]
        case .audioSleepTimer:
            return ["moon.zzz", "timer", "bed.double.fill", "clock"]
        case .audioTOC:
            return ["list.bullet", "list.bullet.indent", "music.note.list", "text.alignleft"]
        case .audioPodcast:
            return ["mic.and.signal.meter.fill", "waveform.badge.mic", "headphones", "bubble.left.and.bubble.right.fill"]
        case .audioSubtitles:
            return ["captions.bubble", "captions.bubble.fill", "text.bubble", "waveform"]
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
        case .settingsIPadLayout:
            return ["ipad.landscape", "sidebar.left", "rectangle.split.2x1", "rectangle.3.group"]
        case .settingsSceneAutomation:
            return ["sun.and.horizon.fill", "sun.max.fill", "moon.stars.fill", "clock.arrow.2.circlepath"]
        case .settingsLaunchAnimation:
            return ["sparkles.tv", "play.rectangle.fill", "film.fill", "wand.and.stars", "sparkles"]
        case .settingsTTS:
            return ["headphones", "headphones.circle.fill", "waveform", "speaker.wave.2.fill", "mic.fill"]
        case .settingsAI:
            return ["sparkles", "wand.and.stars", "brain.head.profile", "bubble.left.and.text.bubble.right.fill", "cpu"]
        case .settingsReadingStats:
            return ["chart.bar.xaxis", "calendar", "flame.fill", "book.pages.fill", "clock.fill"]
        case .settingsNotes:
            return ["quote.opening", "quote.bubble.fill", "bookmark.fill", "note.text", "pencil.and.outline"]
        case .settingsReplace:
            return ["wand.and.stars", "sparkles", "scissors", "line.3.horizontal.decrease.circle.fill", "eraser.fill"]
        case .settingsHighlight:
            return ["highlighter", "pencil.tip", "paintbrush.fill", "text.badge.star", "sparkle"]
        case .settingsContextualTypesetting:
            return ["sparkles.rectangle.stack", "text.quote", "paragraphsign", "wand.and.stars"]
        case .settingsSmartFormat:
            return ["text.alignleft", "text.justify.left", "doc.plaintext", "wand.and.rays"]
        case .settingsCloudSpace:
            return ["icloud.and.arrow.up", "checkmark.icloud.fill", "icloud.fill", "cloud.fill", "desktopcomputer"]
        case .settingsICloud:
            return ["icloud.fill", "icloud", "arrow.triangle.2.circlepath.icloud.fill", "cloud.fill"]
        case .settingsWebDAV:
            return ["externaldrive.badge.icloud", "icloud.fill", "arrow.triangle.2.circlepath.icloud.fill", "folder.fill", "archivebox.fill"]
        case .settingsTimeMachine:
            return ["clock.arrow.circlepath", "clock.arrow.2.circlepath", "archivebox.fill", "tray.full.fill", "externaldrive.fill"]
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
        case .themeSwitcher:
            return ["square.grid.2x2.fill", "paintpalette.fill", "swatchpalette", "sparkles"]
        case .themeOnlineStore:
            return ["sparkles.rectangle.stack", "globe", "arrow.down.circle.fill", "bag.fill", "paintpalette.fill"]
        case .themeReaderStyle:
            return ["book.pages", "book.closed", "textformat.size", "doc.richtext"]
        case .themeTabIcons:
            return ["app.badge.checkmark", "square.grid.3x3", "app.dashed", "sparkles"]
        case .themeVibeBundle:
            return ["waveform.and.mic", "sparkles.tv", "waveform", "wand.and.stars"]
        case .themeBookshelfCover:
            return ["books.vertical", "books.vertical.fill", "book.closed.fill", "photo.artframe"]
        case .themePageWallpaper:
            return ["photo.on.rectangle.angled", "photo.fill", "sparkles.rectangle.stack", "sun.max"]
        case .themeCardAppearance:
            return ["rectangle.3.group", "rectangle.split.3x3", "square.on.square", "rectangle.roundedtop"]
        case .themeGlobalFont:
            return ["textformat", "textformat.abc", "character", "a.circle.fill", "textformat.size"]
        case .themeAssetLibrary:
            return ["photo.stack", "folder.fill", "tray.full.fill", "square.stack.3d.up"]
        case .themePhotoWizard:
            return ["wand.and.stars", "photo.badge.plus", "eyedropper.halffull", "sparkles"]
        case .themeImportPack:
            return ["square.and.arrow.down", "tray.and.arrow.down", "shippingbox", "doc.badge.plus"]
        case .themeLiveBridge:
            return ["antenna.radiowaves.left.and.right", "dot.radiowaves.left.and.right", "bolt.horizontal.circle", "wand.and.stars", "network"]
        case .themeAIGuide:
            return ["doc.richtext", "sparkles.rectangle.stack", "doc.text.fill", "wand.and.stars"]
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
                ThemeIconSlot.tabAICompanion.rawValue: ThemeIconOverride(symbolName: "sparkles.rectangle.stack.fill"),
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
                ThemeIconSlot.tabAICompanion.rawValue: ThemeIconOverride(symbolName: "bubble.left.and.text.bubble.right.fill"),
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

    /// Resolves the active `ThemeIconOverride` for this slot, allowing newer slots to fall back
    /// seamlessly to matching legacy slots on older 74/90-slot theme packs.
    func resolvedOverride(in pack: ThemePack) -> ThemeIconOverride? {
        if let direct = pack.iconOverrides[rawValue] {
            return direct
        }
        switch self {
        case .tabJournal, .settingsReadingStats:
            return pack.iconOverrides[ThemeIconSlot.bookshelfStats.rawValue]
        case .settingsCloudSpace:
            return pack.iconOverrides[ThemeIconSlot.settingsICloud.rawValue]
        case .themeOnlineStore:
            return pack.iconOverrides[ThemeIconSlot.themeImportPack.rawValue]
        case .themeVibeBundle:
            return pack.iconOverrides[ThemeIconSlot.settingsLaunchAnimation.rawValue]
        default:
            return nil
        }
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

    @State private var loadedIcon: UIImage?
    @State private var loadedKey: String = ""

    private var activePack: ThemePack {
        explicitPack ?? themeManager.effectivePack(for: colorScheme)
    }

    private var activeOverride: ThemeIconOverride? {
        slot.resolvedOverride(in: activePack)
    }

    var body: some View {
        let ov = activeOverride
        let resolvedName = ov?.resolvedImageFilename(isDark: colorScheme == .dark, isSelected: isSelected)
        let cachedImg: UIImage? = {
            guard let resolvedName, !resolvedName.isEmpty else { return nil }
            if loadedKey == resolvedName, let loadedIcon { return loadedIcon }
            if let hit = themeManager.assetStore.cachedThumbnail(named: resolvedName, maxPixelSize: 96) {
                return hit
            }
            // Hold the previous state's custom icon while decoding the new state image
            // so switching tab selection never flashes an SF Symbol for 1–2 frames.
            return loadedIcon
        }()

        Group {
            if let ov, let img = cachedImg {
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
        .task(id: resolvedName ?? "") {
            guard let resolvedName, !resolvedName.isEmpty else {
                if !loadedKey.isEmpty || loadedIcon != nil {
                    loadedKey = ""
                    loadedIcon = nil
                }
                return
            }
            if themeManager.assetStore.cachedThumbnail(named: resolvedName, maxPixelSize: 96) != nil {
                // Already rendered synchronously on frame 0 via `cachedImg`; avoid extra @State churn on tab switches.
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: resolvedName,
                maxPixelSize: 96,
                from: themeManager.assetStore
            )
            if !Task.isCancelled {
                loadedKey = resolvedName
                loadedIcon = decoded
            }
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

    @State private var loadedIcon: UIImage?
    @State private var loadedKey: String = ""

    private var activePack: ThemePack {
        explicitPack ?? themeManager.effectivePack(for: colorScheme)
    }

    private var activeOverride: ThemeIconOverride? {
        slot.resolvedOverride(in: activePack)
    }

    var body: some View {
        let ov = activeOverride
        let resolvedName = ov?.resolvedImageFilename(isDark: colorScheme == .dark, isSelected: false)
        let cachedImg: UIImage? = {
            guard let resolvedName, !resolvedName.isEmpty else { return nil }
            if loadedKey == resolvedName, let loadedIcon { return loadedIcon }
            if let hit = themeManager.assetStore.cachedThumbnail(named: resolvedName, maxPixelSize: 96) {
                return hit
            }
            // Hold the previous state's custom icon while decoding the new state image
            // so switching tab selection never flashes an SF Symbol for 1–2 frames.
            return loadedIcon
        }()

        Group {
            if let ov, let img = cachedImg {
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
        .task(id: resolvedName ?? "") {
            guard let resolvedName, !resolvedName.isEmpty else {
                if !loadedKey.isEmpty || loadedIcon != nil {
                    loadedKey = ""
                    loadedIcon = nil
                }
                return
            }
            if themeManager.assetStore.cachedThumbnail(named: resolvedName, maxPixelSize: 96) != nil {
                // Already rendered synchronously on frame 0 via `cachedImg`; avoid extra @State churn on tab switches.
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: resolvedName,
                maxPixelSize: 96,
                from: themeManager.assetStore
            )
            if !Task.isCancelled {
                loadedKey = resolvedName
                loadedIcon = decoded
            }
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
        if let ov,
           let resolvedName = ov.resolvedImageFilename(isDark: colorScheme == .dark, isSelected: false),
           let scaled = themeManager.assetStore.tabBarImage(named: resolvedName, originalColors: ov.useOriginalColors) {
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
