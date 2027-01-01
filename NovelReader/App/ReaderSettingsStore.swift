import CoreGraphics
import CoreText
import Foundation
import Observation
import SwiftUI
import UIKit

@Observable
@MainActor
final class ReaderSettingsStore {
    enum Keys {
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
        static let panguSpacing = "reader.panguSpacingEnabled"
        static let punctuationCompression = "reader.punctuationCompressionEnabled"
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
        static let swipeUpToExit = "reader.swipeUpToExit"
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
        static let hiddenOptionalTabs = "app.tabBar.hiddenOptionalTabs"
        static let chapterPreloadCount = "reader.chapterPreloadCount"
        static let discoverSourceOrder = "discover.sourceOrder.v1"
        static let discoverRefreshInterval = "discover.refreshInterval.v1"
        static let bookProfiles = "reader.bookProfiles.v1"
        static let landscapeDualColumn = "reader.landscapeDualColumn"
        static let verticalWritingEnabled = "reader.verticalWritingEnabled"
        static let verticalWritingStandardTapDirection = "reader.verticalWritingStandardTapDirection"
        static let autoSilentSourceFailover = "reader.autoSilentSourceFailover"
        static let readerSingleColumnWidthMode = "reader.ipad.singleColumnWidthMode"
        static let mangaAutoDoublePageInLandscape = "reader.manga.autoDoublePageInLandscape"
        static let ipadNavigationStyle = "app.ipad.navigationStyle"
        static let readerCompanionSidebarRememberOpen = "reader.ipad.companionRememberOpen"
        static let readerCompanionSidebarWidth = "reader.ipad.companionWidth"
        static let landscapeWallpaperFitMode = "theme.ipad.landscapeWallpaperFitMode"
        static let pencilDirectHighlightEnabled = "reader.ipad.pencilDirectHighlight"
    }

    static let defaultChapterPreloadCount = 2
    static let maxChapterPreloadCount = 10
    static let didRestoreExternalPreferences = Notification.Name("NovelReader.ReaderSettingsStore.didRestoreExternalPreferences")

    static func clampedChapterPreloadCount(_ value: Int) -> Int {
        min(max(0, value), maxChapterPreloadCount)
    }

    let defaults: UserDefaults
    let themeManager: ThemeManager
    let highlightRuleStore: HighlightRuleStore
    let contextualTypesettingStore: ContextualTypesettingStore
    let eyeCare: EyeCareSettingsStore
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

    var activeScopedBookID: UUID? = nil
    var bookProfiles: [String: BookReadingProfile] = [:]

    var globalPageTurnMode: PageTurnMode {
        didSet { defaults.set(globalPageTurnMode.rawValue, forKey: Keys.pageTurnMode) }
    }
    var globalFontFamily: ReaderFontFamily {
        didSet { defaults.set(globalFontFamily.rawValue, forKey: Keys.fontFamily) }
    }
    var globalCustomFontPostScriptName: String {
        didSet { defaults.set(globalCustomFontPostScriptName, forKey: Keys.customFontPSName) }
    }
    var globalFontSize: Double {
        didSet { defaults.set(globalFontSize, forKey: Keys.fontSize) }
    }
    var globalLineSpacing: Double {
        didSet { defaults.set(globalLineSpacing, forKey: Keys.lineSpacing) }
    }
    var globalParagraphSpacing: Double {
        didSet { defaults.set(globalParagraphSpacing, forKey: Keys.paragraphSpacing) }
    }
    var globalTopMargin: Double {
        didSet { defaults.set(globalTopMargin, forKey: Keys.topMargin) }
    }
    var globalBottomMargin: Double {
        didSet { defaults.set(globalBottomMargin, forKey: Keys.bottomMargin) }
    }
    var globalLeftMargin: Double {
        didSet {
            defaults.set(globalLeftMargin, forKey: Keys.leftMargin)
            defaults.set((globalLeftMargin + globalRightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    var globalRightMargin: Double {
        didSet {
            defaults.set(globalRightMargin, forKey: Keys.rightMargin)
            defaults.set((globalLeftMargin + globalRightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    var globalLetterSpacing: Double {
        didSet { defaults.set(globalLetterSpacing, forKey: Keys.letterSpacing) }
    }
    var globalFirstLineIndentEnabled: Bool {
        didSet { defaults.set(globalFirstLineIndentEnabled, forKey: Keys.firstLineIndent) }
    }
    var globalTextAlignment: ReaderTextAlignment {
        didSet { defaults.set(globalTextAlignment.rawValue, forKey: Keys.textAlignment) }
    }
    var globalChineseScriptMode: ChineseScriptMode {
        didSet { defaults.set(globalChineseScriptMode.rawValue, forKey: Keys.chineseScriptMode) }
    }

    var activeScopedProfile: BookReadingProfile? {
        guard let id = activeScopedBookID else { return nil }
        return bookProfiles[id.uuidString]
    }

    func mutateActiveOrGlobal(_ mutateProfile: (inout BookReadingProfile) -> Void, globalFallback: () -> Void) {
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
    var panguSpacingEnabled: Bool {
        didSet { defaults.set(panguSpacingEnabled, forKey: Keys.panguSpacing) }
    }
    var punctuationCompressionEnabled: Bool {
        didSet { defaults.set(punctuationCompressionEnabled, forKey: Keys.punctuationCompression) }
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
    var swipeUpToExitEnabled: Bool {
        didSet { defaults.set(swipeUpToExitEnabled, forKey: Keys.swipeUpToExit) }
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
    /// Automatically enable dual-page manga spread when reading on a wide landscape viewport (iPad).
    var mangaAutoDoublePageInLandscape: Bool {
        didSet { defaults.set(mangaAutoDoublePageInLandscape, forKey: Keys.mangaAutoDoublePageInLandscape) }
    }
    /// Comfortable reading measure limit for single-column / vertical-scroll reading on iPad.
    var readerSingleColumnWidthMode: ReaderSingleColumnWidthMode {
        didSet { defaults.set(readerSingleColumnWidthMode.rawValue, forKey: Keys.readerSingleColumnWidthMode) }
    }
    /// Navigation bar placement on wide iPad screens (top capsule / left sidebar / bottom capsule).
    var ipadNavigationStyle: IPadNavigationStyle {
        didSet { defaults.set(ipadNavigationStyle.rawValue, forKey: Keys.ipadNavigationStyle) }
    }
    /// Remembers whether the reader companion sidebar stays expanded across book opens on wide screens.
    var readerCompanionSidebarRememberOpen: Bool {
        didSet { defaults.set(readerCompanionSidebarRememberOpen, forKey: Keys.readerCompanionSidebarRememberOpen) }
    }
    /// Persisted width of the resizable reader companion sidebar on iPad (300...480pt).
    var readerCompanionSidebarWidth: Double {
        didSet {
            let clamped = Double(AdaptiveLayoutMetrics.clampedCompanionSidebarWidth(CGFloat(readerCompanionSidebarWidth)))
            if readerCompanionSidebarWidth != clamped {
                readerCompanionSidebarWidth = clamped
            } else {
                defaults.set(clamped, forKey: Keys.readerCompanionSidebarWidth)
            }
        }
    }
    /// How portrait theme wallpapers adapt to wide landscape iPad viewports.
    var landscapeWallpaperFitMode: LandscapeWallpaperFitMode {
        didSet { defaults.set(landscapeWallpaperFitMode.rawValue, forKey: Keys.landscapeWallpaperFitMode) }
    }
    /// Allow Apple Pencil direct drag over reader text to trigger instant highlight/annotation.
    var pencilDirectHighlightEnabled: Bool {
        didSet { defaults.set(pencilDirectHighlightEnabled, forKey: Keys.pencilDirectHighlightEnabled) }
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
    var hiddenOptionalTabRawValues: Set<String> {
        didSet {
            let sanitized = MainTabView.RootTab.sanitizedHiddenOptionalRawValues(hiddenOptionalTabRawValues)
            if sanitized != hiddenOptionalTabRawValues {
                hiddenOptionalTabRawValues = sanitized
                return
            }
            defaults.set(Array(sanitized).sorted(), forKey: Keys.hiddenOptionalTabs)
        }
    }
    var visiblePrimaryTabs: [MainTabView.RootTab] {
        MainTabView.RootTab.primaryTabs(hiddenOptionalTabs: hiddenOptionalTabRawValues)
    }

    func isTabVisibleInDock(_ tab: MainTabView.RootTab) -> Bool {
        guard tab.isCustomizableVisibility else { return true }
        return !hiddenOptionalTabRawValues.contains(tab.rawValue)
    }

    func setTabVisibleInDock(_ isVisible: Bool, for tab: MainTabView.RootTab) {
        guard tab.isCustomizableVisibility else { return }
        if isVisible {
            hiddenOptionalTabRawValues.remove(tab.rawValue)
        } else {
            hiddenOptionalTabRawValues.insert(tab.rawValue)
        }
    }

    func resetOptionalTabsVisibility() {
        hiddenOptionalTabRawValues = []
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
        self.panguSpacingEnabled = defaults.object(forKey: Keys.panguSpacing) as? Bool ?? true
        self.punctuationCompressionEnabled = defaults.object(forKey: Keys.punctuationCompression) as? Bool ?? true
        self.volumeKeyPagingEnabled = defaults.object(forKey: Keys.volumeKeyPaging) as? Bool ?? false
        self.keepScreenAwake = defaults.object(forKey: Keys.keepScreenAwake) as? Bool ?? true
        self.brightnessGestureEnabled = defaults.object(forKey: Keys.brightnessGesture) as? Bool ?? true
        self.swipeUpToExitEnabled = defaults.object(forKey: Keys.swipeUpToExit) as? Bool ?? true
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
        self.mangaAutoDoublePageInLandscape = defaults.object(forKey: Keys.mangaAutoDoublePageInLandscape) as? Bool ?? true
        self.readerSingleColumnWidthMode = ReaderSingleColumnWidthMode(
            rawValue: defaults.string(forKey: Keys.readerSingleColumnWidthMode) ?? ""
        ) ?? .comfortable
        self.ipadNavigationStyle = IPadNavigationStyle(
            rawValue: defaults.string(forKey: Keys.ipadNavigationStyle) ?? ""
        ) ?? .topCapsule
        self.readerCompanionSidebarRememberOpen = defaults.object(forKey: Keys.readerCompanionSidebarRememberOpen) as? Bool ?? false
        let storedCompanionWidth = defaults.object(forKey: Keys.readerCompanionSidebarWidth) as? Double
        self.readerCompanionSidebarWidth = Double(
            AdaptiveLayoutMetrics.clampedCompanionSidebarWidth(CGFloat(storedCompanionWidth ?? Double(AdaptiveLayoutMetrics.companionSidebarDefaultWidth)))
        )
        self.landscapeWallpaperFitMode = LandscapeWallpaperFitMode(
            rawValue: defaults.string(forKey: Keys.landscapeWallpaperFitMode) ?? ""
        ) ?? .ambientExtend
        self.pencilDirectHighlightEnabled = defaults.object(forKey: Keys.pencilDirectHighlightEnabled) as? Bool ?? true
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
        self.tabBarFourPlusOneEnabled = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? true
        self.hiddenOptionalTabRawValues = MainTabView.RootTab.sanitizedHiddenOptionalRawValues(
            defaults.stringArray(forKey: Keys.hiddenOptionalTabs) ?? []
        )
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

}
