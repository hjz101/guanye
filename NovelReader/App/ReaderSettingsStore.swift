import Foundation
import Observation
import SwiftUI
import UIKit

enum BookshelfLayoutMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case spine3D = "spine3d"
    case grid = "grid"
    case list = "list"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spine3D: return "立体书脊"
        case .grid: return "封面网格"
        case .list: return "精简列表"
        }
    }

    var systemImage: String {
        switch self {
        case .spine3D: return "books.vertical"
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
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
        static let shelfSortOrder = "shelf.sortOrder"
        static let shelfPrecacheLatestChapter = "shelf.precacheLatestChapter"
        static let volumeKeyPaging = "reader.volumeKeyPaging"
        static let keepScreenAwake = "reader.keepScreenAwake"
        static let brightnessGesture = "reader.brightnessGesture"
        static let autoPageInterval = "reader.autoPageInterval"
        static let appLockEnabled = "security.appLockEnabled"
        static let showInlineComments = "reader.showInlineComments"
        static let tapPagingLayout = "reader.tapPagingLayout"
        static let mangaReadingMode = "reader.manga.mode"
        static let mangaDoublePage = "reader.manga.doublePage"
        static let tapZones = "reader.tapZones.v1"
        static let showFooterTimeAndBattery = "reader.showFooterTimeAndBattery"
        static let hideStatusBarWhileReading = "reader.hideStatusBarWhileReading"
        static let followThemePaperColors = "reader.followThemePaperColors"
        static let tabBarFourPlusOneEnabled = "app.tabBarFourPlusOneEnabled"
        static let chapterPreloadCount = "reader.chapterPreloadCount"
        static let discoverSourceOrder = "discover.sourceOrder.v1"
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
    var pageTurnMode: PageTurnMode {
        didSet { defaults.set(pageTurnMode.rawValue, forKey: Keys.pageTurnMode) }
    }
    var fontFamily: ReaderFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: Keys.fontFamily) }
    }
    /// Non-empty when user selected an imported `.ttf`/`.otf` font.
    var customFontPostScriptName: String {
        didSet { defaults.set(customFontPostScriptName, forKey: Keys.customFontPSName) }
    }
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }
    var lineSpacing: Double {
        didSet { defaults.set(lineSpacing, forKey: Keys.lineSpacing) }
    }
    var paragraphSpacing: Double {
        didSet { defaults.set(paragraphSpacing, forKey: Keys.paragraphSpacing) }
    }
    var topMargin: Double {
        didSet { defaults.set(topMargin, forKey: Keys.topMargin) }
    }
    var bottomMargin: Double {
        didSet { defaults.set(bottomMargin, forKey: Keys.bottomMargin) }
    }
    var leftMargin: Double {
        didSet {
            defaults.set(leftMargin, forKey: Keys.leftMargin)
            defaults.set((leftMargin + rightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    var rightMargin: Double {
        didSet {
            defaults.set(rightMargin, forKey: Keys.rightMargin)
            defaults.set((leftMargin + rightMargin) * 0.5, forKey: Keys.horizontalMargin)
        }
    }
    var horizontalMargin: Double {
        get { (leftMargin + rightMargin) * 0.5 }
        set {
            leftMargin = newValue
            rightMargin = newValue
            defaults.set(newValue, forKey: Keys.horizontalMargin)
        }
    }
    var letterSpacing: Double {
        didSet { defaults.set(letterSpacing, forKey: Keys.letterSpacing) }
    }
    var firstLineIndentEnabled: Bool {
        didSet { defaults.set(firstLineIndentEnabled, forKey: Keys.firstLineIndent) }
    }
    var textAlignment: ReaderTextAlignment {
        didSet { defaults.set(textAlignment.rawValue, forKey: Keys.textAlignment) }
    }
    var chineseScriptMode: ChineseScriptMode {
        didSet { defaults.set(chineseScriptMode.rawValue, forKey: Keys.chineseScriptMode) }
    }
    var shelfLayoutMode: BookshelfLayoutMode {
        didSet {
            defaults.set(shelfLayoutMode.rawValue, forKey: Keys.shelfLayoutMode)
            defaults.set(shelfLayoutMode != .list, forKey: Keys.shelfIsGrid)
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

    var importedFonts: [ImportedFont] = []

    init(
        defaults: UserDefaults = .standard,
        themeManager: ThemeManager = .shared,
        highlightRuleStore: HighlightRuleStore = .shared,
        eyeCare: EyeCareSettingsStore = .shared
    ) {
        self.defaults = defaults
        self.themeManager = themeManager
        self.highlightRuleStore = highlightRuleStore
        self.eyeCare = eyeCare
        self.appSkin = AppSkinKind(rawValue: defaults.string(forKey: Keys.appSkin) ?? "") ?? .pureGlass
        self.theme = ReaderTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .paper
        self.customBackgroundHex = defaults.string(forKey: Keys.customBgHex) ?? "#F3ECE0"
        self.customTextHex = defaults.string(forKey: Keys.customTextHex) ?? "#2C241B"
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.pageTurnMode) ?? "") ?? .curl
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: Keys.fontFamily) ?? "") ?? .songti
        self.customFontPostScriptName = defaults.string(forKey: Keys.customFontPSName) ?? ""
        let storedFontSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = storedFontSize > 0 ? storedFontSize : 19
        let storedLine = defaults.object(forKey: Keys.lineSpacing) as? Double
        self.lineSpacing = storedLine ?? 10
        let storedPara = defaults.object(forKey: Keys.paragraphSpacing) as? Double
        self.paragraphSpacing = storedPara ?? 14
        let storedMargin = defaults.object(forKey: Keys.horizontalMargin) as? Double ?? 22
        let storedLeft = defaults.object(forKey: Keys.leftMargin) as? Double
        let storedRight = defaults.object(forKey: Keys.rightMargin) as? Double
        self.leftMargin = storedLeft ?? storedMargin
        self.rightMargin = storedRight ?? storedMargin
        let storedTop = defaults.object(forKey: Keys.topMargin) as? Double
        let storedBottom = defaults.object(forKey: Keys.bottomMargin) as? Double
        self.topMargin = storedTop ?? 14
        self.bottomMargin = storedBottom ?? 14
        let storedLetter = defaults.object(forKey: Keys.letterSpacing) as? Double
        self.letterSpacing = storedLetter ?? 0.3
        self.firstLineIndentEnabled = defaults.object(forKey: Keys.firstLineIndent) as? Bool ?? true
        self.textAlignment = ReaderTextAlignment(rawValue: defaults.string(forKey: Keys.textAlignment) ?? "") ?? .justified
        self.chineseScriptMode = ChineseScriptMode(rawValue: defaults.string(forKey: Keys.chineseScriptMode) ?? "") ?? .original
        if let storedLayout = defaults.string(forKey: Keys.shelfLayoutMode),
           let parsedLayout = BookshelfLayoutMode(rawValue: storedLayout) {
            self.shelfLayoutMode = parsedLayout
        } else if let legacyIsGrid = defaults.object(forKey: Keys.shelfIsGrid) as? Bool {
            self.shelfLayoutMode = legacyIsGrid ? .spine3D : .list
        } else {
            self.shelfLayoutMode = .spine3D
        }
        self.shelfSortOrder = ShelfSortOrder(rawValue: defaults.string(forKey: Keys.shelfSortOrder) ?? "") ?? .recentRead
        self.shelfPrecacheLatestChapter = defaults.bool(forKey: Keys.shelfPrecacheLatestChapter)
        self.volumeKeyPagingEnabled = defaults.object(forKey: Keys.volumeKeyPaging) as? Bool ?? false
        self.keepScreenAwake = defaults.object(forKey: Keys.keepScreenAwake) as? Bool ?? true
        self.brightnessGestureEnabled = defaults.object(forKey: Keys.brightnessGesture) as? Bool ?? true
        let storedAuto = defaults.double(forKey: Keys.autoPageInterval)
        self.autoPageIntervalSeconds = storedAuto > 0 ? storedAuto : 8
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
        self.tabBarFourPlusOneEnabled = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? false
        let storedPreloadCount = defaults.object(forKey: Keys.chapterPreloadCount) as? Int
        self.chapterPreloadCount = Self.clampedChapterPreloadCount(storedPreloadCount ?? Self.defaultChapterPreloadCount)
        self.discoverSourceOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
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
        let nextDiscoverOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
        if discoverSourceOrder != nextDiscoverOrder {
            discoverSourceOrder = nextDiscoverOrder
        }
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
        if !customFontPostScriptName.isEmpty && !importedFonts.contains(where: { $0.postScriptName == customFontPostScriptName }) {
            customFontPostScriptName = ""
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
        let pack = readerActivePack
        let isPaperDark = effectiveIsDark
        let linked = followThemePaperColors ? pack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark) : nil
        let topInset = CGFloat(min(max(36 + topMargin, 36), 110))
        let bottomInset = CGFloat(min(max(28 + bottomMargin, 28), 104))
        let resolvedLetterSpacing = CGFloat(letterSpacing)
        let eInkPaper = isEInkHighContrastPaperActive
        let resolvedLinkedBg: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkPaperHex : EyeCareSettingsStore.eInkLightPaperHex)
            : linked?.backgroundHex
        let resolvedLinkedText: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkInkHex : EyeCareSettingsStore.eInkLightInkHex)
            : linked?.textHex
        return ReaderTypographyConfig(
            fontFamily: fontFamily,
            customFontPostScriptName: customFontPostScriptName.isEmpty ? nil : customFontPostScriptName,
            fontSize: CGFloat(fontSize),
            lineSpacing: CGFloat(lineSpacing),
            paragraphSpacing: CGFloat(paragraphSpacing),
            horizontalMargin: CGFloat((leftMargin + rightMargin) * 0.5),
            leftMargin: CGFloat(leftMargin),
            rightMargin: CGFloat(rightMargin),
            verticalInsetTop: topInset,
            verticalInsetBottom: bottomInset,
            letterSpacing: resolvedLetterSpacing,
            firstLineIndentEnabled: firstLineIndentEnabled,
            textAlignment: textAlignment,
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
            themeAccentHex: UIColor(AppSkinPalette.palette(for: pack, colorScheme: isPaperDark ? .dark : .light).accent).hexString,
            paperBackgroundImageFilename: eInkPaper ? nil : pack.readerPaper.resolvedBackgroundImageFilename(isDark: isPaperDark),
            paperBackgroundBlur: eInkPaper ? 0 : pack.readerPaper.backgroundBlur,
            paperBackgroundTileMode: eInkPaper ? false : pack.readerPaper.backgroundTileMode,
            paperBackgroundOverlayOpacity: pack.readerPaper.backgroundOverlayOpacity,
            paperTexture: eInkPaper ? .xuanPaper : pack.readerPaper.texture,
            paperTextureIntensity: eInkPaper ? 0.14 : pack.readerPaper.textureIntensity,
            dialogueColorHex: pack.readerPaper.dialogueColorHex,
            ttsHighlightStyle: pack.readerPaper.ttsHighlightStyle,
            ttsHighlightHex: pack.readerPaper.ttsHighlightHex,
            highlightRules: highlightRuleStore.enabledRules(forBookTitle: bookTitle),
            showFooterTimeAndBattery: showFooterTimeAndBattery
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
        topMargin = min(max(preset.verticalMarginTop, 0), 60)
        bottomMargin = min(max(preset.verticalMarginBottom, 0), 60)
        letterSpacing = min(max(preset.letterSpacing, -1), 6)
        firstLineIndentEnabled = preset.firstLineIndentEnabled
        textAlignment = (preset.textAlignment == .leading) ? .left : .justified
    }
}
