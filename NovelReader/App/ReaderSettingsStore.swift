import Foundation
import Observation
import SwiftUI
import UIKit

enum BookshelfProgressStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case glassRing = "glassRing"
    case bottomBarPie = "bottomBarPie"
    case moonPhase = "moonPhase"
    case pageEdgeGauge = "pageEdgeGauge"
    case fiveNodeBamboo = "fiveNodeBamboo"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .glassRing: return "液态玻璃环"
        case .bottomBarPie: return "底槽扇形"
        case .moonPhase: return "月相盈亏"
        case .pageEdgeGauge: return "书页切口"
        case .fiveNodeBamboo: return "五节水墨"
        case .none: return "关闭"
        }
    }

    var systemImage: String {
        switch self {
        case .glassRing: return "circle.circle"
        case .bottomBarPie: return "chart.pie"
        case .moonPhase: return "moonphase.waxing.gibbous"
        case .pageEdgeGauge: return "book.pages"
        case .fiveNodeBamboo: return "ellipsis.rectangle"
        case .none: return "eye.slash"
        }
    }
}

enum BookshelfLayoutMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case spine3D = "spine3d"
    case kaleidoscope = "kaleidoscope"
    case vinylCrate = "vinylCrate"
    case deskFlatLay = "deskFlatLay"
    case coverFlowArc = "coverFlowArc"
    case indexCardBox = "indexCardBox"
    case foldingScreen = "foldingScreen"
    case rotatingTower = "rotatingTower"
    case readingTimeline = "readingTimeline"
    case orbitalBookshelf = "orbitalBookshelf"
    case grid = "grid"
    case list = "list"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spine3D: return "立体书脊"
        case .kaleidoscope: return "万花筒"
        case .vinylCrate: return "黑胶唱片箱"
        case .deskFlatLay: return "俯视书桌"
        case .coverFlowArc: return "弧形书廊"
        case .indexCardBox: return "索引卡盒"
        case .foldingScreen: return "折页屏风"
        case .rotatingTower: return "旋转书塔"
        case .readingTimeline: return "时间轴胶片"
        case .orbitalBookshelf: return "书海星轨"
        case .grid: return "封面网格"
        case .list: return "精简列表"
        }
    }

    var systemImage: String {
        switch self {
        case .spine3D: return "books.vertical"
        case .kaleidoscope: return "circle.hexagongrid"
        case .vinylCrate: return "tray.full"
        case .deskFlatLay: return "book.pages"
        case .coverFlowArc: return "rectangle.stack"
        case .indexCardBox: return "folder.badge.gearshape"
        case .foldingScreen: return "rectangle.split.3x1"
        case .rotatingTower: return "cylinder.split.1x2"
        case .readingTimeline: return "film.stack"
        case .orbitalBookshelf: return "sparkles"
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }

    /// True when the layout displays a top interactive showcase stage paired with the Archive Index grid below.
    var isInteractiveShowcase: Bool {
        switch self {
        case .spine3D, .kaleidoscope, .vinylCrate, .deskFlatLay, .coverFlowArc,
             .indexCardBox, .foldingScreen, .rotatingTower, .orbitalBookshelf:
            return true
        case .readingTimeline, .grid, .list:
            return false
        }
    }
}

enum DiscoverRefreshInterval: String, CaseIterable, Identifiable, Codable, Sendable {
    case manualOnly = "manual"
    case minutes15 = "15m"
    case hour1 = "1h"
    case hours6 = "6h"
    case hours24 = "24h"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manualOnly: return "仅手动刷新"
        case .minutes15: return "每 15 分钟"
        case .hour1: return "每 1 小时"
        case .hours6: return "每 6 小时"
        case .hours24: return "每 24 小时"
        }
    }

    /// `nil` means cached results never expire automatically (only pull-to-refresh or manual button reloads).
    var intervalSeconds: TimeInterval? {
        switch self {
        case .manualOnly: return nil
        case .minutes15: return 15 * 60
        case .hour1: return 60 * 60
        case .hours6: return 6 * 60 * 60
        case .hours24: return 24 * 60 * 60
        }
    }
}

enum ShelfSortOrder: String, CaseIterable, Identifiable, Sendable {
    case recentRead = "recentRead"
    case recentUpdate = "recentUpdate"
    case addedAt = "addedAt"
    case title = "title"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recentRead: return "最近阅读"
        case .recentUpdate: return "最近更新"
        case .addedAt: return "入架时间"
        case .title: return "书名排序"
        }
    }
}

enum TapPagingLayout: String, CaseIterable, Identifiable, Sendable {
    case standard = "standard"
    case oneHandForward = "oneHandForward"
    case leftHanded = "leftHanded"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "标准（左退右进）"
        case .oneHandForward: return "单手（左右皆进）"
        case .leftHanded: return "左手（左进右退）"
        }
    }

    var shortName: String {
        switch self {
        case .standard: return "标准"
        case .oneHandForward: return "单手皆进"
        case .leftHanded: return "左手"
        }
    }
}

@Observable
@MainActor
final class ReaderSettingsStore {
    private enum Keys {
        static let appSkin = "app.skin"
        static let theme = "reader.theme"
        static let customBgHex = "reader.customBgHex"
        static let customTextHex = "reader.customTextHex"
        static let pageTurnMode = "reader.pageTurnMode"
        static let fontFamily = "reader.fontFamily"
        static let customFontPSName = "reader.customFontPSName"
        static let fontSize = "reader.fontSize"
        static let lineSpacing = "reader.lineSpacing"
        static let paragraphSpacing = "reader.paragraphSpacing"
        static let horizontalMargin = "reader.horizontalMargin"
        static let topMargin = "reader.topMargin"
        static let bottomMargin = "reader.bottomMargin"
        static let leftMargin = "reader.leftMargin"
        static let rightMargin = "reader.rightMargin"
        static let letterSpacing = "reader.letterSpacing"
        static let firstLineIndent = "reader.firstLineIndent"
        static let textAlignment = "reader.textAlignment"
        static let chineseScriptMode = "reader.chineseScriptMode"
        static let shelfIsGrid = "shelf.isGrid"
        static let shelfLayoutMode = "shelf.layoutMode"
        static let shelfProgressStyle = "shelf.progressStyle"
        static let shelfShowcaseFullscreen = "shelf.showcaseFullscreen"
        static let shelfSortOrder = "shelf.sortOrder"
        static let shelfPrecacheLatestChapter = "shelf.precacheLatestChapter"
        static let volumeKeyPaging = "reader.volumeKeyPaging"
        static let keepScreenAwake = "reader.keepScreenAwake"
        static let brightnessGesture = "reader.brightnessGesture"
        static let autoPageInterval = "reader.autoPageInterval"
        static let pageTurnSpeedScale = "reader.pageTurnSpeedScale"
        static let pageTurnResponsiveness = "reader.pageTurnResponsiveness"
        static let pageTurnAnimationIntensity = "reader.pageTurnAnimationIntensity"
        static let appLockEnabled = "security.appLockEnabled"
        static let showInlineComments = "reader.showInlineComments"
        static let tapPagingLayout = "reader.tapPagingLayout"
        static let mangaReadingMode = "reader.manga.mode"
        static let mangaDoublePage = "reader.manga.doublePage"
        static let tapZones = "reader.tapZones.v1"
        static let showFooterTimeAndBattery = "reader.showFooterTimeAndBattery"
        static let hideStatusBarWhileReading = "reader.hideStatusBarWhileReading"
        static let followThemePaperColors = "reader.followThemePaperColors"
        static let applyThemeTypographyOnSwitch = "reader.applyThemeTypographyOnSwitch"
        static let tabBarFourPlusOneEnabled = "app.tabBarFourPlusOneEnabled"
        static let chapterPreloadCount = "reader.chapterPreloadCount"
        static let discoverSourceOrder = "discover.sourceOrder.v1"
        static let discoverRefreshInterval = "discover.refreshInterval.v1"
        static let bookProfiles = "reader.bookProfiles.v1"
        static let landscapeDualColumn = "reader.landscapeDualColumn"
        static let verticalWritingEnabled = "reader.verticalWritingEnabled"
        static let verticalWritingStandardTapDirection = "reader.verticalWritingStandardTapDirection"
        static let autoSilentSourceFailover = "reader.autoSilentSourceFailover"
    }

    static let defaultChapterPreloadCount = 2
    static let maxChapterPreloadCount = 10
    static let didRestoreExternalPreferences = Notification.Name("NovelReader.ReaderSettingsStore.didRestoreExternalPreferences")

    static func clampedChapterPreloadCount(_ value: Int) -> Int {
        min(max(0, value), maxChapterPreloadCount)
    }

    private let defaults: UserDefaults
    private let themeManager: ThemeManager
    private let highlightRuleStore: HighlightRuleStore
    private let contextualTypesettingStore: ContextualTypesettingStore
    private let eyeCare: EyeCareSettingsStore
    @ObservationIgnored private nonisolated(unsafe) var externalSyncObserver: NSObjectProtocol?

    var appSkin: AppSkinKind {
        didSet { defaults.set(appSkin.rawValue, forKey: Keys.appSkin) }
    }
    var theme: ReaderTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }
    var customBackgroundHex: String {
        didSet { defaults.set(customBackgroundHex, forKey: Keys.customBgHex) }
    }
    var customTextHex: String {
        didSet { defaults.set(customTextHex, forKey: Keys.customTextHex) }
    }

    private(set) var activeScopedBookID: UUID? = nil
    private(set) var bookProfiles: [String: BookReadingProfile] = [:]

    private var globalPageTurnMode: PageTurnMode {
        didSet { defaults.set(globalPageTurnMode.rawValue, forKey: Keys.pageTurnMode) }
    }
    private var globalFontFamily: ReaderFontFamily {
        didSet { defaults.set(globalFontFamily.rawValue, forKey: Keys.fontFamily) }
    }
    private var globalCustomFontPostScriptName: String {
        didSet { defaults.set(globalCustomFontPostScriptName, forKey: Keys.customFontPSName) }
    }
    private var globalFontSize: Double {
        didSet { defaults.set(globalFontSize, forKey: Keys.fontSize) }
    }
    private var globalLineSpacing: Double {
        didSet { defaults.set(globalLineSpacing, forKey: Keys.lineSpacing) }
    }
    private var globalParagraphSpacing: Double {
        didSet { defaults.set(globalParagraphSpacing, forKey: Keys.paragraphSpacing) }
    }
    private var globalTopMargin: Double {
        didSet { defaults.set(globalTopMargin, forKey: Keys.topMargin) }
    }
    private var globalBottomMargin: Double {
        didSet { defaults.set(globalBottomMargin, forKey: Keys.bottomMargin) }
    }
    private var globalLeftMargin: Double {
        didSet {
            defaults.set(globalLeftMargin, forKey: Keys.leftMargin)
            defaults.set((globalLeftMargin + globalRightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    private var globalRightMargin: Double {
        didSet {
            defaults.set(globalRightMargin, forKey: Keys.rightMargin)
            defaults.set((globalLeftMargin + globalRightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    private var globalLetterSpacing: Double {
        didSet { defaults.set(globalLetterSpacing, forKey: Keys.letterSpacing) }
    }
    private var globalFirstLineIndentEnabled: Bool {
        didSet { defaults.set(globalFirstLineIndentEnabled, forKey: Keys.firstLineIndent) }
    }
    private var globalTextAlignment: ReaderTextAlignment {
        didSet { defaults.set(globalTextAlignment.rawValue, forKey: Keys.textAlignment) }
    }
    private var globalChineseScriptMode: ChineseScriptMode {
        didSet { defaults.set(globalChineseScriptMode.rawValue, forKey: Keys.chineseScriptMode) }
    }

    private var activeScopedProfile: BookReadingProfile? {
        guard let id = activeScopedBookID else { return nil }
        return bookProfiles[id.uuidString]
    }

    private func mutateActiveOrGlobal(_ mutateProfile: (inout BookReadingProfile) -> Void, globalFallback: () -> Void) {
        if let id = activeScopedBookID, var profile = bookProfiles[id.uuidString] {
            mutateProfile(&profile)
            bookProfiles[id.uuidString] = profile
            persistBookProfiles()
        } else {
            globalFallback()
        }
    }

    var pageTurnMode: PageTurnMode {
        get { activeScopedProfile?.pageTurnMode ?? globalPageTurnMode }
        set { mutateActiveOrGlobal({ $0.pageTurnMode = newValue }, globalFallback: { globalPageTurnMode = newValue }) }
    }
    var fontFamily: ReaderFontFamily {
        get { activeScopedProfile?.fontFamily ?? globalFontFamily }
        set { mutateActiveOrGlobal({ $0.fontFamily = newValue }, globalFallback: { globalFontFamily = newValue }) }
    }
    /// Non-empty when user selected an imported `.ttf`/`.otf` font.
    var customFontPostScriptName: String {
        get { activeScopedProfile?.customFontPostScriptName ?? globalCustomFontPostScriptName }
        set { mutateActiveOrGlobal({ $0.customFontPostScriptName = newValue }, globalFallback: { globalCustomFontPostScriptName = newValue }) }
    }
    var fontSize: Double {
        get { activeScopedProfile?.fontSize ?? globalFontSize }
        set { mutateActiveOrGlobal({ $0.fontSize = newValue }, globalFallback: { globalFontSize = newValue }) }
    }
    var lineSpacing: Double {
        get { activeScopedProfile?.lineSpacing ?? globalLineSpacing }
        set { mutateActiveOrGlobal({ $0.lineSpacing = newValue }, globalFallback: { globalLineSpacing = newValue }) }
    }
    var paragraphSpacing: Double {
        get { activeScopedProfile?.paragraphSpacing ?? globalParagraphSpacing }
        set { mutateActiveOrGlobal({ $0.paragraphSpacing = newValue }, globalFallback: { globalParagraphSpacing = newValue }) }
    }
    var topMargin: Double {
        get { activeScopedProfile?.topMargin ?? globalTopMargin }
        set { mutateActiveOrGlobal({ $0.topMargin = newValue }, globalFallback: { globalTopMargin = newValue }) }
    }
    var bottomMargin: Double {
        get { activeScopedProfile?.bottomMargin ?? globalBottomMargin }
        set { mutateActiveOrGlobal({ $0.bottomMargin = newValue }, globalFallback: { globalBottomMargin = newValue }) }
    }
    var leftMargin: Double {
        get { activeScopedProfile?.leftMargin ?? globalLeftMargin }
        set { mutateActiveOrGlobal({ $0.leftMargin = newValue }, globalFallback: { globalLeftMargin = newValue }) }
    }
    var rightMargin: Double {
        get { activeScopedProfile?.rightMargin ?? globalRightMargin }
        set { mutateActiveOrGlobal({ $0.rightMargin = newValue }, globalFallback: { globalRightMargin = newValue }) }
    }
    var horizontalMargin: Double {
        get { (leftMargin + rightMargin) * 0.5 }
        set {
            if let id = activeScopedBookID, var profile = bookProfiles[id.uuidString] {
                profile.leftMargin = newValue
                profile.rightMargin = newValue
                bookProfiles[id.uuidString] = profile
                persistBookProfiles()
            } else {
                globalLeftMargin = newValue
                globalRightMargin = newValue
                defaults.set(newValue, forKey: Keys.horizontalMargin)
            }
        }
    }
    var letterSpacing: Double {
        get { activeScopedProfile?.letterSpacing ?? globalLetterSpacing }
        set { mutateActiveOrGlobal({ $0.letterSpacing = newValue }, globalFallback: { globalLetterSpacing = newValue }) }
    }
    var firstLineIndentEnabled: Bool {
        get { activeScopedProfile?.firstLineIndentEnabled ?? globalFirstLineIndentEnabled }
        set { mutateActiveOrGlobal({ $0.firstLineIndentEnabled = newValue }, globalFallback: { globalFirstLineIndentEnabled = newValue }) }
    }
    var textAlignment: ReaderTextAlignment {
        get { activeScopedProfile?.textAlignment ?? globalTextAlignment }
        set { mutateActiveOrGlobal({ $0.textAlignment = newValue }, globalFallback: { globalTextAlignment = newValue }) }
    }
    var chineseScriptMode: ChineseScriptMode {
        get { activeScopedProfile?.chineseScriptMode ?? globalChineseScriptMode }
        set { mutateActiveOrGlobal({ $0.chineseScriptMode = newValue }, globalFallback: { globalChineseScriptMode = newValue }) }
    }
    var shelfLayoutMode: BookshelfLayoutMode {
        didSet {
            defaults.set(shelfLayoutMode.rawValue, forKey: Keys.shelfLayoutMode)
            defaults.set(shelfLayoutMode != .list, forKey: Keys.shelfIsGrid)
        }
    }
    var shelfProgressStyle: BookshelfProgressStyle {
        didSet {
            defaults.set(shelfProgressStyle.rawValue, forKey: Keys.shelfProgressStyle)
        }
    }
    /// When true, interactive showcase layouts (3D spine & 7 creative stages) display full-screen without the Archive Index grid below.
    var shelfShowcaseFullscreen: Bool {
        didSet {
            defaults.set(shelfShowcaseFullscreen, forKey: Keys.shelfShowcaseFullscreen)
        }
    }
    var shelfIsGrid: Bool {
        get { shelfLayoutMode != .list }
        set { shelfLayoutMode = newValue ? .grid : .list }
    }
    var shelfSortOrder: ShelfSortOrder {
        didSet { defaults.set(shelfSortOrder.rawValue, forKey: Keys.shelfSortOrder) }
    }
    var shelfPrecacheLatestChapter: Bool {
        didSet { defaults.set(shelfPrecacheLatestChapter, forKey: Keys.shelfPrecacheLatestChapter) }
    }
    var volumeKeyPagingEnabled: Bool {
        didSet { defaults.set(volumeKeyPagingEnabled, forKey: Keys.volumeKeyPaging) }
    }
    var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: Keys.keepScreenAwake) }
    }
    var brightnessGestureEnabled: Bool {
        didSet { defaults.set(brightnessGestureEnabled, forKey: Keys.brightnessGesture) }
    }
    var autoPageIntervalSeconds: Double {
        didSet { defaults.set(autoPageIntervalSeconds, forKey: Keys.autoPageInterval) }
    }
    var pageTurnSpeedScale: Double {
        didSet { defaults.set(pageTurnSpeedScale, forKey: Keys.pageTurnSpeedScale) }
    }
    var pageTurnResponsiveness: Double {
        didSet { defaults.set(pageTurnResponsiveness, forKey: Keys.pageTurnResponsiveness) }
    }
    var pageTurnAnimationIntensity: Double {
        didSet { defaults.set(pageTurnAnimationIntensity, forKey: Keys.pageTurnAnimationIntensity) }
    }
    var pageTurnTuning: PageTurnTuning {
        get {
            PageTurnTuning(
                speedScale: pageTurnSpeedScale,
                responsiveness: pageTurnResponsiveness,
                animationIntensity: pageTurnAnimationIntensity
            )
        }
        set {
            pageTurnSpeedScale = newValue.clampedSpeed
            pageTurnResponsiveness = newValue.clampedResponsiveness
            pageTurnAnimationIntensity = newValue.clampedIntensity
        }
    }
    var appLockEnabled: Bool {
        didSet { defaults.set(appLockEnabled, forKey: Keys.appLockEnabled) }
    }
    var showInlineComments: Bool {
        didSet { defaults.set(showInlineComments, forKey: Keys.showInlineComments) }
    }
    var tapPagingLayout: TapPagingLayout {
        didSet { defaults.set(tapPagingLayout.rawValue, forKey: Keys.tapPagingLayout) }
    }

    /// Manga reading direction and landscape double-page spread.
    var mangaReadingMode: MangaReadingMode {
        didSet { defaults.set(mangaReadingMode.rawValue, forKey: Keys.mangaReadingMode) }
    }
    var mangaDoublePageEnabled: Bool {
        didSet { defaults.set(mangaDoublePageEnabled, forKey: Keys.mangaDoublePage) }
    }

    /// Custom 3×3 tap grid. Persisted even while the legacy `tapPagingLayout` remains the selector,
    /// so switching back and forth never discards a user's custom grid.
    var tapZones: TapZoneConfiguration {
        didSet {
            let safe = tapZones.withMenuGuaranteed
            if safe != tapZones { tapZones = safe; return }
            if let data = try? JSONEncoder().encode(safe.actions) {
                defaults.set(data, forKey: Keys.tapZones)
            }
        }
    }
    var showFooterTimeAndBattery: Bool {
        didSet { defaults.set(showFooterTimeAndBattery, forKey: Keys.showFooterTimeAndBattery) }
    }
    var hideStatusBarWhileReading: Bool {
        didSet { defaults.set(hideStatusBarWhileReading, forKey: Keys.hideStatusBarWhileReading) }
    }
    var followThemePaperColors: Bool {
        didSet { defaults.set(followThemePaperColors, forKey: Keys.followThemePaperColors) }
    }
    /// When true, switching themes also applies the theme's bundled `typographyPreset` (default false to protect user reading layout).
    var applyThemeTypographyOnSwitch: Bool {
        didSet { defaults.set(applyThemeTypographyOnSwitch, forKey: Keys.applyThemeTypographyOnSwitch) }
    }
    var landscapeDualColumnEnabled: Bool {
        didSet { defaults.set(landscapeDualColumnEnabled, forKey: Keys.landscapeDualColumn) }
    }
    var verticalWritingEnabled: Bool {
        didSet { defaults.set(verticalWritingEnabled, forKey: Keys.verticalWritingEnabled) }
    }
    /// When false (default), vertical-writing mode mirrors left/right tap zones for authentic RTL classical page turns.
    var verticalWritingStandardTapDirection: Bool {
        didSet { defaults.set(verticalWritingStandardTapDirection, forKey: Keys.verticalWritingStandardTapDirection) }
    }
    var autoSilentSourceFailover: Bool {
        didSet { defaults.set(autoSilentSourceFailover, forKey: Keys.autoSilentSourceFailover) }
    }

    var effectiveTapZones: TapZoneConfiguration {
        if verticalWritingEnabled && !verticalWritingStandardTapDirection {
            return tapZones.mirroredHorizontally
        }
        return tapZones
    }
    var tabBarFourPlusOneEnabled: Bool {
        didSet { defaults.set(tabBarFourPlusOneEnabled, forKey: Keys.tabBarFourPlusOneEnabled) }
    }
    var chapterPreloadCount: Int {
        didSet {
            let clamped = Self.clampedChapterPreloadCount(chapterPreloadCount)
            if clamped != chapterPreloadCount {
                chapterPreloadCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.chapterPreloadCount)
        }
    }
    var chapterPreloadBadgeText: String {
        chapterPreloadCount == 0 ? "已关闭" : "后续 \(chapterPreloadCount) 章"
    }

    /// Persisted `bookSourceUrl` ordering for Discover (`全部源` aggregated shelves & source picker).
    var discoverSourceOrder: [String] {
        didSet {
            let deduplicated = Self.deduplicatedSourceURLs(discoverSourceOrder)
            if deduplicated != discoverSourceOrder {
                discoverSourceOrder = deduplicated
                return
            }
            defaults.set(deduplicated, forKey: Keys.discoverSourceOrder)
        }
    }
    var discoverRefreshInterval: DiscoverRefreshInterval {
        didSet { defaults.set(discoverRefreshInterval.rawValue, forKey: Keys.discoverRefreshInterval) }
    }

    var importedFonts: [ImportedFont] = []

    init(
        defaults: UserDefaults = .standard,
        themeManager: ThemeManager = .shared,
        highlightRuleStore: HighlightRuleStore = .shared,
        contextualTypesettingStore: ContextualTypesettingStore = .shared,
        eyeCare: EyeCareSettingsStore = .shared
    ) {
        self.defaults = defaults
        self.themeManager = themeManager
        self.highlightRuleStore = highlightRuleStore
        self.contextualTypesettingStore = contextualTypesettingStore
        self.eyeCare = eyeCare
        self.appSkin = AppSkinKind(rawValue: defaults.string(forKey: Keys.appSkin) ?? "") ?? .pureGlass
        self.theme = ReaderTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .paper
        self.customBackgroundHex = defaults.string(forKey: Keys.customBgHex) ?? "#F3ECE0"
        self.customTextHex = defaults.string(forKey: Keys.customTextHex) ?? "#2C241B"
        self.globalPageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.pageTurnMode) ?? "") ?? .curl
        self.globalFontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: Keys.fontFamily) ?? "") ?? .songti
        self.globalCustomFontPostScriptName = defaults.string(forKey: Keys.customFontPSName) ?? ""
        let storedFontSize = defaults.double(forKey: Keys.fontSize)
        self.globalFontSize = storedFontSize > 0 ? storedFontSize : 19
        let storedLine = defaults.object(forKey: Keys.lineSpacing) as? Double
        self.globalLineSpacing = storedLine ?? 10
        let storedPara = defaults.object(forKey: Keys.paragraphSpacing) as? Double
        self.globalParagraphSpacing = storedPara ?? 14
        let storedMargin = defaults.object(forKey: Keys.horizontalMargin) as? Double ?? 22
        let storedLeft = defaults.object(forKey: Keys.leftMargin) as? Double
        let storedRight = defaults.object(forKey: Keys.rightMargin) as? Double
        self.globalLeftMargin = storedLeft ?? storedMargin
        self.globalRightMargin = storedRight ?? storedMargin
        let storedTop = defaults.object(forKey: Keys.topMargin) as? Double
        let storedBottom = defaults.object(forKey: Keys.bottomMargin) as? Double
        self.globalTopMargin = storedTop ?? 14
        self.globalBottomMargin = storedBottom ?? 14
        let storedLetter = defaults.object(forKey: Keys.letterSpacing) as? Double
        self.globalLetterSpacing = storedLetter ?? 0.3
        self.globalFirstLineIndentEnabled = defaults.object(forKey: Keys.firstLineIndent) as? Bool ?? true
        self.globalTextAlignment = ReaderTextAlignment(rawValue: defaults.string(forKey: Keys.textAlignment) ?? "") ?? .justified
        self.globalChineseScriptMode = ChineseScriptMode(rawValue: defaults.string(forKey: Keys.chineseScriptMode) ?? "") ?? .original
        if let profileData = defaults.data(forKey: Keys.bookProfiles),
           let decodedProfiles = try? JSONDecoder().decode([String: BookReadingProfile].self, from: profileData) {
            self.bookProfiles = decodedProfiles
        }
        if let storedLayout = defaults.string(forKey: Keys.shelfLayoutMode),
           let parsedLayout = BookshelfLayoutMode(rawValue: storedLayout) {
            self.shelfLayoutMode = parsedLayout
        } else if let legacyIsGrid = defaults.object(forKey: Keys.shelfIsGrid) as? Bool {
            self.shelfLayoutMode = legacyIsGrid ? .spine3D : .list
        } else {
            self.shelfLayoutMode = .spine3D
        }
        self.shelfProgressStyle = BookshelfProgressStyle(
            rawValue: defaults.string(forKey: Keys.shelfProgressStyle) ?? ""
        ) ?? .glassRing
        self.shelfShowcaseFullscreen = defaults.object(forKey: Keys.shelfShowcaseFullscreen) as? Bool ?? false
        self.shelfSortOrder = ShelfSortOrder(rawValue: defaults.string(forKey: Keys.shelfSortOrder) ?? "") ?? .recentRead
        self.shelfPrecacheLatestChapter = defaults.bool(forKey: Keys.shelfPrecacheLatestChapter)
        self.volumeKeyPagingEnabled = defaults.object(forKey: Keys.volumeKeyPaging) as? Bool ?? false
        self.keepScreenAwake = defaults.object(forKey: Keys.keepScreenAwake) as? Bool ?? true
        self.brightnessGestureEnabled = defaults.object(forKey: Keys.brightnessGesture) as? Bool ?? true
        let storedAuto = defaults.double(forKey: Keys.autoPageInterval)
        self.autoPageIntervalSeconds = storedAuto > 0 ? storedAuto : 8
        let storedSpeed = defaults.object(forKey: Keys.pageTurnSpeedScale) as? Double
        let storedResp = defaults.object(forKey: Keys.pageTurnResponsiveness) as? Double
        let storedIntensity = defaults.object(forKey: Keys.pageTurnAnimationIntensity) as? Double
        let loadedTuning = PageTurnTuning(
            speedScale: storedSpeed ?? PageTurnTuning.default.speedScale,
            responsiveness: storedResp ?? PageTurnTuning.default.responsiveness,
            animationIntensity: storedIntensity ?? PageTurnTuning.default.animationIntensity
        )
        self.pageTurnSpeedScale = loadedTuning.speedScale
        self.pageTurnResponsiveness = loadedTuning.responsiveness
        self.pageTurnAnimationIntensity = loadedTuning.animationIntensity
        self.appLockEnabled = defaults.object(forKey: Keys.appLockEnabled) as? Bool ?? false
        self.showInlineComments = defaults.object(forKey: Keys.showInlineComments) as? Bool ?? true
        self.tapPagingLayout = TapPagingLayout(rawValue: defaults.string(forKey: Keys.tapPagingLayout) ?? "") ?? .standard
        self.mangaReadingMode = MangaReadingMode(rawValue: defaults.string(forKey: Keys.mangaReadingMode) ?? "") ?? .vertical
        self.mangaDoublePageEnabled = defaults.object(forKey: Keys.mangaDoublePage) as? Bool ?? false
        let loadedZones: TapZoneConfiguration
        if let data = defaults.data(forKey: Keys.tapZones),
           let decoded = try? JSONDecoder().decode(TapZoneConfiguration.self, from: data) {
            loadedZones = decoded
        } else {
            // Upgrading user has only the legacy layout: derive the grid from it so their
            // left-handed / full-screen preference keeps working instead of snapping to classic.
            let legacyRaw = defaults.string(forKey: Keys.tapPagingLayout) ?? ""
            let legacyLayout = TapPagingLayout(rawValue: legacyRaw) ?? .standard
            let preset: TapZonePreset
            switch legacyLayout {
            case .leftHanded: preset = .leftHanded
            case .oneHandForward: preset = .fullScreenNext
            case .standard: preset = .classic
            }
            loadedZones = preset.configuration
        }
        let migratedZones = loadedZones.withMenuGuaranteed
        self.tapZones = migratedZones
        // Property observers do not fire during init, so persist the derived grid explicitly.
        // Otherwise every launch would recompute it from the legacy layout.
        if let data = try? JSONEncoder().encode(migratedZones.actions) {
            defaults.set(data, forKey: Keys.tapZones)
        }
        self.showFooterTimeAndBattery = defaults.object(forKey: Keys.showFooterTimeAndBattery) as? Bool ?? true
        self.hideStatusBarWhileReading = defaults.object(forKey: Keys.hideStatusBarWhileReading) as? Bool ?? true
        self.followThemePaperColors = defaults.object(forKey: Keys.followThemePaperColors) as? Bool ?? true
        self.applyThemeTypographyOnSwitch = defaults.object(forKey: Keys.applyThemeTypographyOnSwitch) as? Bool ?? false
        self.landscapeDualColumnEnabled = defaults.object(forKey: Keys.landscapeDualColumn) as? Bool ?? true
        self.verticalWritingEnabled = defaults.object(forKey: Keys.verticalWritingEnabled) as? Bool ?? false
        self.verticalWritingStandardTapDirection = defaults.object(forKey: Keys.verticalWritingStandardTapDirection) as? Bool ?? false
        self.autoSilentSourceFailover = defaults.object(forKey: Keys.autoSilentSourceFailover) as? Bool ?? true
        self.tabBarFourPlusOneEnabled = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? false
        let storedPreloadCount = defaults.object(forKey: Keys.chapterPreloadCount) as? Int
        self.chapterPreloadCount = Self.clampedChapterPreloadCount(storedPreloadCount ?? Self.defaultChapterPreloadCount)
        self.discoverSourceOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
        self.discoverRefreshInterval = DiscoverRefreshInterval(
            rawValue: defaults.string(forKey: Keys.discoverRefreshInterval) ?? ""
        ) ?? .hour1
        self.importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        externalSyncObserver = NotificationCenter.default.addObserver(
            forName: Self.didRestoreExternalPreferences,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadSyncedPreferencesFromDefaults()
            }
        }
    }

    deinit {
        if let observer = externalSyncObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func reloadSyncedPreferencesFromDefaults() {
        let storedPreload = defaults.object(forKey: Keys.chapterPreloadCount) as? Int
        let nextPreload = Self.clampedChapterPreloadCount(storedPreload ?? Self.defaultChapterPreloadCount)
        if chapterPreloadCount != nextPreload {
            chapterPreloadCount = nextPreload
        }
        let nextTab = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? false
        if tabBarFourPlusOneEnabled != nextTab {
            tabBarFourPlusOneEnabled = nextTab
        }
        let nextDualCol = defaults.object(forKey: Keys.landscapeDualColumn) as? Bool ?? true
        if landscapeDualColumnEnabled != nextDualCol {
            landscapeDualColumnEnabled = nextDualCol
        }
        let nextDiscoverOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
        if discoverSourceOrder != nextDiscoverOrder {
            discoverSourceOrder = nextDiscoverOrder
        }
        let nextProgressStyle = BookshelfProgressStyle(
            rawValue: defaults.string(forKey: Keys.shelfProgressStyle) ?? ""
        ) ?? .glassRing
        if shelfProgressStyle != nextProgressStyle {
            shelfProgressStyle = nextProgressStyle
        }
        let nextTuning = PageTurnTuning(
            speedScale: (defaults.object(forKey: Keys.pageTurnSpeedScale) as? Double) ?? PageTurnTuning.default.speedScale,
            responsiveness: (defaults.object(forKey: Keys.pageTurnResponsiveness) as? Double) ?? PageTurnTuning.default.responsiveness,
            animationIntensity: (defaults.object(forKey: Keys.pageTurnAnimationIntensity) as? Double) ?? PageTurnTuning.default.animationIntensity
        )
        if pageTurnTuning != nextTuning {
            pageTurnTuning = nextTuning
        }
        if let profileData = defaults.data(forKey: Keys.bookProfiles),
           let decodedProfiles = try? JSONDecoder().decode([String: BookReadingProfile].self, from: profileData),
           bookProfiles != decodedProfiles {
            bookProfiles = decodedProfiles
        }
    }

    // MARK: - Per-Book Reading Profile Management

    private func persistBookProfiles() {
        if bookProfiles.isEmpty {
            defaults.removeObject(forKey: Keys.bookProfiles)
        } else if let data = try? JSONEncoder().encode(bookProfiles) {
            defaults.set(data, forKey: Keys.bookProfiles)
        }
    }

    func activateBookScope(_ bookID: UUID?) {
        activeScopedBookID = bookID
    }

    func deactivateBookScope(_ bookID: UUID) {
        if activeScopedBookID == bookID {
            activeScopedBookID = nil
        }
    }

    func hasBookProfile(for bookID: UUID?) -> Bool {
        guard let bookID else { return false }
        return bookProfiles[bookID.uuidString] != nil
    }

    func bookProfile(for bookID: UUID?) -> BookReadingProfile? {
        guard let bookID else { return nil }
        return bookProfiles[bookID.uuidString]
    }

    /// Snapshots current global defaults into a dedicated per-book profile when enabled,
    /// or removes the override when disabled so the book falls back to global settings.
    func setBookProfileEnabled(_ enabled: Bool, for bookID: UUID) {
        let key = bookID.uuidString
        if enabled {
            guard bookProfiles[key] == nil else { return }
            bookProfiles[key] = BookReadingProfile(
                fontFamily: globalFontFamily,
                customFontPostScriptName: globalCustomFontPostScriptName,
                fontSize: globalFontSize,
                lineSpacing: globalLineSpacing,
                paragraphSpacing: globalParagraphSpacing,
                leftMargin: globalLeftMargin,
                rightMargin: globalRightMargin,
                topMargin: globalTopMargin,
                bottomMargin: globalBottomMargin,
                letterSpacing: globalLetterSpacing,
                firstLineIndentEnabled: globalFirstLineIndentEnabled,
                textAlignment: globalTextAlignment,
                pageTurnMode: globalPageTurnMode,
                chineseScriptMode: globalChineseScriptMode,
                replaceRulesEnabled: true
            )
            persistBookProfiles()
        } else {
            guard bookProfiles.removeValue(forKey: key) != nil else { return }
            persistBookProfiles()
        }
    }

    func updateBookProfile(for bookID: UUID, _ mutate: (inout BookReadingProfile) -> Void) {
        let key = bookID.uuidString
        guard var profile = bookProfiles[key] else { return }
        mutate(&profile)
        bookProfiles[key] = profile
        persistBookProfiles()
    }

    func effectivePageTurnMode(for bookID: UUID?) -> PageTurnMode {
        if eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkAutoFlashTransition {
            return .eInkFlash
        }
        if let profile = bookProfile(for: bookID) {
            return profile.pageTurnMode
        }
        return globalPageTurnMode
    }

    func chineseScriptMode(for bookID: UUID?) -> ChineseScriptMode {
        bookProfile(for: bookID)?.chineseScriptMode ?? globalChineseScriptMode
    }

    func replaceRulesEnabled(for bookID: UUID?) -> Bool {
        bookProfile(for: bookID)?.replaceRulesEnabled ?? true
    }

    private static func deduplicatedSourceURLs(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(urls.count)
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    func sortSourcesForDiscover(_ sources: [LegadoBookSource]) -> [LegadoBookSource] {
        guard sources.count > 1 else { return sources }
        let indexByURL = Dictionary(uniqueKeysWithValues: discoverSourceOrder.enumerated().map { ($1, $0) })
        return sources.sorted { lhs, rhs in
            let lRank = indexByURL[lhs.bookSourceUrl]
            let rRank = indexByURL[rhs.bookSourceUrl]
            if let lRank, let rRank, lRank != rRank {
                return lRank < rRank
            }
            if lRank != nil && rRank == nil { return true }
            if lRank == nil && rRank != nil { return false }
            if let lCustom = lhs.customOrder, let rCustom = rhs.customOrder, lCustom != rCustom {
                return lCustom < rCustom
            }
            if lhs.customOrder != nil && rhs.customOrder == nil { return true }
            if lhs.customOrder == nil && rhs.customOrder != nil { return false }
            let nameCmp = lhs.bookSourceName.localizedStandardCompare(rhs.bookSourceName)
            if nameCmp != .orderedSame {
                return nameCmp == .orderedAscending
            }
            return lhs.bookSourceUrl < rhs.bookSourceUrl
        }
    }

    func moveDiscoverSources(current: [LegadoBookSource], fromOffsets: IndexSet, toOffset: Int) {
        var urls = sortSourcesForDiscover(current).map(\.bookSourceUrl)
        urls.move(fromOffsets: fromOffsets, toOffset: toOffset)
        discoverSourceOrder = urls
    }

    func pinDiscoverSourceToTop(_ sourceURL: String, current: [LegadoBookSource]) {
        var urls = sortSourcesForDiscover(current).map(\.bookSourceUrl)
        urls.removeAll { $0 == sourceURL }
        urls.insert(sourceURL, at: 0)
        discoverSourceOrder = urls
    }

    func resetDiscoverSourceOrder() {
        discoverSourceOrder = []
    }

    func applyTapZonePreset(_ preset: TapZonePreset) {
        tapZones = preset.configuration
        tapPagingLayout = .standard
        // The legacy layout no longer drives taps once a custom grid exists; keep the preset name
        // readable in old UI that still shows `tapPagingLayout`.
        switch preset {
        case .leftHanded: tapPagingLayout = .leftHanded
        case .fullScreenNext: tapPagingLayout = .oneHandForward
        case .classic, .vertical: tapPagingLayout = .standard
        }
    }

    func refreshImportedFonts() {
        importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        let validNames = Set(importedFonts.map(\.postScriptName))
        if !globalCustomFontPostScriptName.isEmpty && !validNames.contains(globalCustomFontPostScriptName) {
            globalCustomFontPostScriptName = ""
        }
        var changedProfiles = false
        for (key, var profile) in bookProfiles where !profile.customFontPostScriptName.isEmpty && !validNames.contains(profile.customFontPostScriptName) {
            profile.customFontPostScriptName = ""
            bookProfiles[key] = profile
            changedProfiles = true
        }
        if changedProfiles {
            persistBookProfiles()
        }
    }

    /// Theme-pack selection is based on the base theme. Linked paper colors may be darker or
    /// lighter than the base, so deciding `effectiveIsDark` from them would recurse.
    private var baseIsDark: Bool {
        if theme == .custom {
            return (UIColor(hexString: customBackgroundHex) ?? theme.backgroundUIColor).isPerceivedDark
        }
        return theme.isDark
    }

    /// Active `ThemePack` matching the reader's current Light/Dark state (honors per-book binding,
    /// then independent reader theme pack, then global theme).
    private var readerActivePack: ThemePack {
        themeManager.effectiveReaderPack(for: baseIsDark ? .dark : .light)
    }

    /// True when the active ThemePack defines linked paper colors AND the reader is following it.
    var isUsingThemeLinkedPaperColors: Bool {
        guard followThemePaperColors else { return false }
        return readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark) != nil
    }

    var isEInkHighContrastPaperActive: Bool {
        eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkHighContrastPaper
    }

    var effectivePageTurnMode: PageTurnMode {
        if eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkAutoFlashTransition {
            return .eInkFlash
        }
        return pageTurnMode
    }

    var effectiveBackgroundUIColor: UIColor {
        if isEInkHighContrastPaperActive {
            let hex = baseIsDark ? EyeCareSettingsStore.eInkDarkPaperHex : EyeCareSettingsStore.eInkLightPaperHex
            if let col = UIColor(hexString: hex) { return col }
        }
        if followThemePaperColors,
           let linked = readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark),
           let col = UIColor(hexString: linked.backgroundHex) {
            return col
        }
        if theme == .custom, let custom = UIColor(hexString: customBackgroundHex) {
            return custom
        }
        return theme.backgroundUIColor
    }

    var effectiveTextUIColor: UIColor {
        if isEInkHighContrastPaperActive {
            let hex = baseIsDark ? EyeCareSettingsStore.eInkDarkInkHex : EyeCareSettingsStore.eInkLightInkHex
            if let col = UIColor(hexString: hex) { return col }
        }
        if followThemePaperColors,
           let linked = readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark),
           let col = UIColor(hexString: linked.textHex) {
            return col
        }
        if theme == .custom, let custom = UIColor(hexString: customTextHex) {
            return custom
        }
        return theme.textUIColor
    }

    var effectiveIsDark: Bool {
        // The rendered decorations/highlights must match the paper actually on screen,
        // even when a light base theme links to a dark paper from a theme pack.
        effectiveBackgroundUIColor.isPerceivedDark
    }

    var readerPalette: AppSkinPalette {
        themeManager.resolvedReaderPalette(colorScheme: effectiveIsDark ? .dark : .light)
    }

    var effectiveBackgroundColor: Color { Color(uiColor: effectiveBackgroundUIColor) }
    var effectiveTextColor: Color { Color(uiColor: effectiveTextUIColor) }

    var activeFontDisplayName: String {
        if !customFontPostScriptName.isEmpty,
           let matched = importedFonts.first(where: { $0.postScriptName == customFontPostScriptName }) {
            return matched.displayName
        }
        return fontFamily.displayName
    }

    var typographyConfig: ReaderTypographyConfig {
        typographyConfig(forBookTitle: "")
    }

    func typographyConfig(forBookTitle bookTitle: String) -> ReaderTypographyConfig {
        typographyConfig(forBookID: activeScopedBookID, bookTitle: bookTitle)
    }

    func typographyConfig(forBookID bookID: UUID?, bookTitle: String) -> ReaderTypographyConfig {
        let profile = bookProfile(for: bookID)
        let resolvedFontFamily = profile?.fontFamily ?? globalFontFamily
        let resolvedCustomFontPS = profile?.customFontPostScriptName ?? globalCustomFontPostScriptName
        let resolvedFontSize = profile?.fontSize ?? globalFontSize
        let resolvedLineSpacing = profile?.lineSpacing ?? globalLineSpacing
        let resolvedParagraphSpacing = profile?.paragraphSpacing ?? globalParagraphSpacing
        let resolvedLeftMargin = profile?.leftMargin ?? globalLeftMargin
        let resolvedRightMargin = profile?.rightMargin ?? globalRightMargin
        let resolvedTopMargin = profile?.topMargin ?? globalTopMargin
        let resolvedBottomMargin = profile?.bottomMargin ?? globalBottomMargin
        let resolvedLetterSpacingVal = profile?.letterSpacing ?? globalLetterSpacing
        let resolvedIndent = profile?.firstLineIndentEnabled ?? globalFirstLineIndentEnabled
        let resolvedAlignment = profile?.textAlignment ?? globalTextAlignment

        let pack = readerActivePack
        let isPaperDark = effectiveIsDark
        let linked = followThemePaperColors ? pack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark) : nil
        let topInset = CGFloat(min(max(36 + resolvedTopMargin, 36), 150))
        let bottomInset = CGFloat(min(max(28 + resolvedBottomMargin, 28), 104))
        let resolvedLetterSpacing = CGFloat(resolvedLetterSpacingVal)
        let eInkPaper = isEInkHighContrastPaperActive
        let resolvedLinkedBg: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkPaperHex : EyeCareSettingsStore.eInkLightPaperHex)
            : linked?.backgroundHex
        let resolvedLinkedText: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkInkHex : EyeCareSettingsStore.eInkLightInkHex)
            : linked?.textHex
        return ReaderTypographyConfig(
            fontFamily: resolvedFontFamily,
            customFontPostScriptName: resolvedCustomFontPS.isEmpty ? nil : resolvedCustomFontPS,
            fontSize: CGFloat(resolvedFontSize),
            lineSpacing: CGFloat(resolvedLineSpacing),
            paragraphSpacing: CGFloat(resolvedParagraphSpacing),
            horizontalMargin: CGFloat((resolvedLeftMargin + resolvedRightMargin) * 0.5),
            leftMargin: CGFloat(resolvedLeftMargin),
            rightMargin: CGFloat(resolvedRightMargin),
            verticalInsetTop: topInset,
            verticalInsetBottom: bottomInset,
            letterSpacing: resolvedLetterSpacing,
            firstLineIndentEnabled: resolvedIndent,
            textAlignment: resolvedAlignment,
            theme: theme,
            customBackgroundHex: theme == .custom ? customBackgroundHex : nil,
            customTextHex: theme == .custom ? customTextHex : nil,
            linkedBackgroundHex: resolvedLinkedBg,
            linkedTextHex: resolvedLinkedText,
            chapterTitleStyle: pack.chapterTitle,
            commentStyle: pack.commentStyle,
            headerFooterStyle: pack.headerFooter,
            chapterTitleCSS: pack.chapterTitleCSS,
            commentBubbleCSS: pack.commentBubbleCSS,
            godCommentCSS: pack.godCommentCSS,
            themeAccentHex: UIColor(ThemeManager.shared.compiledSnapshot(for: pack).appearance(for: isPaperDark ? .dark : .light).palette.accent).hexString,
            paperBackgroundImageFilename: eInkPaper ? nil : pack.readerPaper.resolvedBackgroundImageFilename(isDark: isPaperDark),
            paperBackgroundBlur: eInkPaper ? 0 : pack.readerPaper.backgroundBlur,
            paperBackgroundTileMode: eInkPaper ? false : pack.readerPaper.backgroundTileMode,
            paperBackgroundOverlayOpacity: pack.readerPaper.backgroundOverlayOpacity,
            paperTexture: eInkPaper ? .xuanPaper : pack.readerPaper.texture,
            paperTextureIntensity: eInkPaper ? 0.14 : pack.readerPaper.textureIntensity,
            dialogueColorHex: contextualTypesettingStore.resolvedDialogueColorHex(themePaper: pack.readerPaper),
            dialogueHighlightStyle: contextualTypesettingStore.resolvedDialogueStyle(themePaper: pack.readerPaper),
            dialogueBubbleStripQuotes: contextualTypesettingStore.resolvedStripQuotes(themePaper: pack.readerPaper),
            immersiveEffects: contextualTypesettingStore.resolvedImmersiveEffects(themePaper: pack.readerPaper),
            ttsHighlightStyle: pack.readerPaper.ttsHighlightStyle,
            ttsHighlightHex: pack.readerPaper.ttsHighlightHex,
            highlightRules: highlightRuleStore.enabledRules(forBookTitle: bookTitle),
            showFooterTimeAndBattery: showFooterTimeAndBattery,
            dualColumnInLandscape: landscapeDualColumnEnabled,
            bionicReadingEnabled: ReadingEnhancementStore.shared.bionicReadingEnabled,
            bionicStrength: ReadingEnhancementStore.shared.bionicStrength,
            verticalWritingEnabled: verticalWritingEnabled
        )
    }

    func currentTypographyPreset() -> ThemeTypographyPreset {
        ThemeTypographyPreset(
            fontFamily: fontFamily,
            customFontPostScriptName: customFontPostScriptName.isEmpty ? nil : customFontPostScriptName,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            horizontalMargin: (leftMargin + rightMargin) * 0.5,
            leftMargin: leftMargin,
            rightMargin: rightMargin,
            firstLineIndentEnabled: firstLineIndentEnabled,
            letterSpacing: letterSpacing,
            verticalMarginTop: topMargin,
            verticalMarginBottom: bottomMargin,
            textAlignment: textAlignment == .left ? .leading : .justified
        )
    }

    func applyTypographyPresetIfAllowed(_ preset: ThemeTypographyPreset?) {
        guard applyThemeTypographyOnSwitch, let preset else { return }
        applyTypographyPreset(preset)
    }

    func applyTypographyPreset(_ preset: ThemeTypographyPreset) {
        fontFamily = preset.fontFamily
        if let psName = preset.customFontPostScriptName,
           !psName.isEmpty,
           importedFonts.contains(where: { $0.postScriptName == psName }) {
            customFontPostScriptName = psName
        } else {
            customFontPostScriptName = ""
        }
        fontSize = min(max(preset.fontSize, 13), 32)
        lineSpacing = min(max(preset.lineSpacing, 4), 24)
        paragraphSpacing = min(max(preset.paragraphSpacing, 4), 32)
        leftMargin = min(max(preset.resolvedLeftMargin, 8), 60)
        rightMargin = min(max(preset.resolvedRightMargin, 8), 60)
        topMargin = min(max(preset.verticalMarginTop, 0), 100)
        bottomMargin = min(max(preset.verticalMarginBottom, 0), 60)
        letterSpacing = min(max(preset.letterSpacing, -1), 6)
        firstLineIndentEnabled = preset.firstLineIndentEnabled
        textAlignment = (preset.textAlignment == .leading) ? .left : .justified
    }
}
