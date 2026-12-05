import Foundation
import Observation
import SwiftUI

/// Central observable store for built-in + custom `ThemePack` instances.
/// Persists user themes cleanly in `Application Support/ThemePacks/packs.json`.
@Observable
@MainActor
final class ThemeManager {
    static let shared = ThemeManager()

    private enum Keys {
        static let activePackID = "theme.activePackID"
        static let appearanceMode = "theme.appearanceMode"
        static let autoSwitchDayNightPacks = "theme.autoSwitchDayNightPacks"
        static let dayPackID = "theme.dayPackID"
        static let nightPackID = "theme.nightPackID"
        static let useScheduledDayNight = "theme.useScheduledDayNight"
        static let nightStartMinutes = "theme.nightStartMinutes"
        static let nightEndMinutes = "theme.nightEndMinutes"
        static let bookThemeBindings = "theme.bookThemeBindings"
    }

    static let shareCodePrefix = "GUANYE-THEME:v2:"

    private let defaults: UserDefaults
    private let storageFileURL: URL
    let assetStore: ThemeAssetStore

    var customPacks: [ThemePack] = []
    var activePackID: String {
        didSet {
            defaults.set(activePackID, forKey: Keys.activePackID)
        }
    }
    var appearanceMode: AppAppearanceMode {
        didSet {
            defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
        }
    }
    var autoSwitchDayNightPacks: Bool {
        didSet {
            defaults.set(autoSwitchDayNightPacks, forKey: Keys.autoSwitchDayNightPacks)
        }
    }
    var dayPackID: String {
        didSet {
            defaults.set(dayPackID, forKey: Keys.dayPackID)
        }
    }
    var nightPackID: String {
        didSet {
            defaults.set(nightPackID, forKey: Keys.nightPackID)
        }
    }
    var useScheduledDayNight: Bool {
        didSet {
            defaults.set(useScheduledDayNight, forKey: Keys.useScheduledDayNight)
        }
    }
    /// Minutes from midnight (0...1439), default 22:00 (1320).
    var nightStartMinutes: Int {
        didSet {
            let clamped = min(max(nightStartMinutes, 0), 1439)
            if clamped != nightStartMinutes { nightStartMinutes = clamped; return }
            defaults.set(clamped, forKey: Keys.nightStartMinutes)
        }
    }
    /// Minutes from midnight (0...1439), default 07:00 (420).
    var nightEndMinutes: Int {
        didSet {
            let clamped = min(max(nightEndMinutes, 0), 1439)
            if clamped != nightEndMinutes { nightEndMinutes = clamped; return }
            defaults.set(clamped, forKey: Keys.nightEndMinutes)
        }
    }
    /// Incremented periodically when scheduled Day/Night switching is active so SwiftUI views refresh automatically.
    var scheduleTick: Int = 0
    /// Per-book theme bindings (`bookID.uuidString -> packID`) persisted across launches.
    var bookThemeBindings: [String: String] = [:] {
        didSet {
            defaults.set(bookThemeBindings, forKey: Keys.bookThemeBindings)
        }
    }
    /// Non-nil while the user is reading a book that may have a per-book theme override.
    var activeBookOverrideID: UUID? = nil

    init(
        defaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        assetStore: ThemeAssetStore = .shared
    ) {
        self.defaults = defaults
        self.assetStore = assetStore
        let dir: URL
        if let storageDirectory {
            dir = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = appSupport.appendingPathComponent("ThemePacks", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageFileURL = dir.appendingPathComponent("packs.json")

        let savedID = defaults.string(forKey: Keys.activePackID)
            ?? ThemePack.builtInID(for: .tactileBookcraft)
        self.activePackID = savedID
        self.appearanceMode = AppAppearanceMode(rawValue: defaults.string(forKey: Keys.appearanceMode) ?? "") ?? .system
        self.autoSwitchDayNightPacks = defaults.object(forKey: Keys.autoSwitchDayNightPacks) as? Bool ?? false
        self.dayPackID = defaults.string(forKey: Keys.dayPackID)
            ?? ThemePack.builtInID(for: .tactileBookcraft)
        self.nightPackID = defaults.string(forKey: Keys.nightPackID)
            ?? "builtin.pineSmokeNight"
        self.useScheduledDayNight = defaults.object(forKey: Keys.useScheduledDayNight) as? Bool ?? false
        self.nightStartMinutes = defaults.object(forKey: Keys.nightStartMinutes) as? Int ?? (22 * 60)
        self.nightEndMinutes = defaults.object(forKey: Keys.nightEndMinutes) as? Int ?? (7 * 60)
        self.bookThemeBindings = defaults.dictionary(forKey: Keys.bookThemeBindings) as? [String: String] ?? [:]

        loadCustomPacks()
        validatePackReferences()
    }

    private func validatePackReferences() {
        let validIDs = Set(allPacks.map(\.id))
        if !validIDs.contains(activePackID) {
            activePackID = ThemePack.builtInID(for: .tactileBookcraft)
        }
        if !validIDs.contains(dayPackID) {
            dayPackID = ThemePack.builtInID(for: .tactileBookcraft)
        }
        if !validIDs.contains(nightPackID) {
            nightPackID = validIDs.contains("builtin.pineSmokeNight")
                ? "builtin.pineSmokeNight"
                : ThemePack.builtInID(for: .tactileBookcraft)
        }
        let cleanedBindings = bookThemeBindings.filter { validIDs.contains($0.value) }
        if cleanedBindings.count != bookThemeBindings.count {
            bookThemeBindings = cleanedBindings
        }
    }

    var allPacks: [ThemePack] {
        ThemePack.builtInPacks + customPacks
    }

    var activePack: ThemePack {
        allPacks.first(where: { $0.id == activePackID })
            ?? ThemePack.builtInPacks[0]
    }

    /// Evaluates whether the given wall-clock date falls inside `[nightStartMinutes, nightEndMinutes)` (supports overnight wrap).
    func isScheduledNight(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if nightStartMinutes == nightEndMinutes { return false }
        if nightStartMinutes < nightEndMinutes {
            return nowMin >= nightStartMinutes && nowMin < nightEndMinutes
        } else {
            return nowMin >= nightStartMinutes || nowMin < nightEndMinutes
        }
    }

    /// Preferred ColorScheme for the root WindowGroup, honoring scheduled night window when active.
    var effectivePreferredColorScheme: ColorScheme? {
        _ = scheduleTick
        if autoSwitchDayNightPacks && useScheduledDayNight {
            return isScheduledNight() ? .dark : .light
        }
        return appearanceMode.preferredColorScheme
    }

    func refreshScheduleTick() {
        scheduleTick &+= 1
    }

    func bindTheme(_ packID: String?, for bookID: UUID) {
        let key = bookID.uuidString
        if let packID, !packID.isEmpty, allPacks.contains(where: { $0.id == packID }) {
            bookThemeBindings[key] = packID
        } else {
            bookThemeBindings.removeValue(forKey: key)
        }
    }

    func boundThemePackID(for bookID: UUID) -> String? {
        guard let id = bookThemeBindings[bookID.uuidString],
              allPacks.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    func boundThemePackName(for bookID: UUID) -> String? {
        guard let id = boundThemePackID(for: bookID) else { return nil }
        return allPacks.first(where: { $0.id == id })?.name
    }

    /// Returns the active pack for a given Light/Dark color scheme, honoring per-book override first,
    /// then Day/Night auto-switching (system or scheduled), and finally the global active pack.
    func effectivePack(for colorScheme: ColorScheme, at date: Date = .now) -> ThemePack {
        _ = scheduleTick
        if let overrideBookID = activeBookOverrideID,
           let boundID = bookThemeBindings[overrideBookID.uuidString],
           let boundPack = allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        guard autoSwitchDayNightPacks else { return activePack }
        let useNight = useScheduledDayNight ? isScheduledNight(at: date) : (colorScheme == .dark)
        let targetID = useNight ? nightPackID : dayPackID
        return allPacks.first(where: { $0.id == targetID }) ?? activePack
    }

    func selectPack(_ id: String) {
        guard allPacks.contains(where: { $0.id == id }) else { return }
        activePackID = id
    }

    func selectBuiltInSkin(_ skin: AppSkinKind) {
        activePackID = ThemePack.builtInID(for: skin)
    }

    @discardableResult
    func duplicatePack(_ source: ThemePack, name: String? = nil) -> ThemePack {
        let baseName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (baseName?.isEmpty == false) ? baseName! : "\(source.name) · 自定义"

        // Deep-copy referenced wallpaper & icon files so editing/deleting the clone never damages the original.
        var copiedMap: [String: String] = [:]
        func cloneAsset(_ filename: String?) -> String? {
            guard let filename, !filename.isEmpty else { return nil }
            if let already = copiedMap[filename] { return already }
            guard let cloned = assetStore.duplicateImage(named: filename) else { return nil }
            copiedMap[filename] = cloned
            return cloned
        }

        var chromeCopy = source.chrome
        chromeCopy.backgroundImageFilename = cloneAsset(source.chrome.backgroundImageFilename)

        var paperCopy = source.readerPaper
        paperCopy.backgroundImageFilename = cloneAsset(source.readerPaper.backgroundImageFilename)
        paperCopy.darkBackgroundImageFilename = cloneAsset(source.readerPaper.darkBackgroundImageFilename)

        var iconOverridesCopy: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in source.iconOverrides {
            var copyOv = ov
            copyOv.imageFilename = cloneAsset(ov.imageFilename)
            iconOverridesCopy[slotKey] = copyOv
        }

        let copy = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: resolvedName,
            tagline: source.isBuiltIn ? "基于「\(source.name)」改造" : source.tagline,
            isBuiltIn: false,
            baseSkin: source.baseSkin,
            chrome: chromeCopy,
            readerPaper: paperCopy,
            chapterTitle: source.chapterTitle,
            commentStyle: source.commentStyle,
            headerFooter: source.headerFooter,
            typographyPreset: source.typographyPreset,
            iconOverrides: iconOverridesCopy
        )
        customPacks.insert(copy, at: 0)
        persistCustomPacks()
        activePackID = copy.id
        return copy
    }

    func updatePack(_ updated: ThemePack, pruneOrphans: Bool = true) {
        guard !updated.isBuiltIn else { return }
        if let idx = customPacks.firstIndex(where: { $0.id == updated.id }) {
            customPacks[idx] = updated
        } else {
            customPacks.insert(updated, at: 0)
        }
        persistCustomPacks()
        if pruneOrphans {
            pruneUnreferencedAssets()
        }
    }

    func deletePack(_ id: String) {
        guard let idx = customPacks.firstIndex(where: { $0.id == id }) else { return }
        let removed = customPacks.remove(at: idx)
        if activePackID == id {
            activePackID = ThemePack.builtInID(for: removed.baseSkin)
        }
        if dayPackID == id {
            dayPackID = ThemePack.builtInID(for: .tactileBookcraft)
        }
        if nightPackID == id {
            nightPackID = "builtin.pineSmokeNight"
        }
        let remainingBindings = bookThemeBindings.filter { $0.value != id }
        if remainingBindings.count != bookThemeBindings.count {
            bookThemeBindings = remainingBindings
        }
        persistCustomPacks()
        pruneUnreferencedAssets()
    }

    // MARK: - Asset Reference-Counted Garbage Collection

    @discardableResult
    func pruneUnreferencedAssets() -> Int {
        var referenced: Set<String> = []
        for pack in allPacks {
            referenced.formUnion(pack.referencedAssetFilenames)
        }
        return assetStore.pruneUnreferencedAssets(keeping: referenced)
    }

    func assetStorageBytes() -> Int64 {
        assetStore.totalStorageBytes()
    }

    // MARK: - Compact Clipboard Share Code (`GUANYE-THEME:v2:...`)

    func exportShareCode(_ pack: ThemePack) throws -> String {
        var stripped = pack
        stripped.isBuiltIn = false
        stripped.chrome.backgroundImageFilename = nil
        stripped.readerPaper.backgroundImageFilename = nil
        stripped.readerPaper.darkBackgroundImageFilename = nil
        var strippedIcons: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in pack.iconOverrides {
            if let sym = ov.symbolName, !sym.isEmpty {
                strippedIcons[slotKey] = ThemeIconOverride(symbolName: sym, imageFilename: nil, useOriginalColors: false)
            }
        }
        stripped.iconOverrides = strippedIcons

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonData = try encoder.encode(stripped)
        let compressed = try (jsonData as NSData).compressed(using: .zlib) as Data
        return Self.shareCodePrefix + compressed.base64EncodedString()
    }

    @discardableResult
    func importShareCode(_ rawText: String) throws -> ThemePack {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "ThemeManager", code: 10, userInfo: [NSLocalizedDescriptionKey: "剪贴板为空，未找到主题口令"])
        }

        let jsonData: Data
        if let prefixRange = trimmed.range(of: Self.shareCodePrefix) {
            let payloadPart = String(trimmed[prefixRange.upperBound...])
                .components(separatedBy: .whitespacesAndNewlines)
                .first ?? ""
            guard let compressed = Data(base64Encoded: payloadPart) else {
                throw NSError(domain: "ThemeManager", code: 11, userInfo: [NSLocalizedDescriptionKey: "主题口令编码格式无效"])
            }
            jsonData = try (compressed as NSData).decompressed(using: .zlib) as Data
        } else if trimmed.hasPrefix("{") {
            jsonData = Data(trimmed.utf8)
        } else {
            throw NSError(domain: "ThemeManager", code: 12, userInfo: [NSLocalizedDescriptionKey: "未识别的主题口令（需以 \(Self.shareCodePrefix) 开头或为 JSON）"])
        }

        let decoded = try JSONDecoder().decode(ThemePack.self, from: jsonData)
        var sanitizedChrome = decoded.chrome
        sanitizedChrome.backgroundImageFilename = nil
        var sanitizedPaper = decoded.readerPaper
        sanitizedPaper.backgroundImageFilename = nil
        sanitizedPaper.darkBackgroundImageFilename = nil
        var sanitizedIcons: [String: ThemeIconOverride] = [:]
        for (slotKey, ov) in decoded.iconOverrides {
            if let sym = ov.symbolName, !sym.isEmpty {
                sanitizedIcons[slotKey] = ThemeIconOverride(symbolName: sym, imageFilename: nil, useOriginalColors: false)
            }
        }

        let cleanName = decoded.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let imported = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: cleanName.isEmpty ? "口令导入主题" : cleanName,
            tagline: decoded.tagline.isEmpty ? "通过主题口令导入" : decoded.tagline,
            isBuiltIn: false,
            baseSkin: decoded.baseSkin,
            chrome: sanitizedChrome,
            readerPaper: sanitizedPaper,
            chapterTitle: decoded.chapterTitle,
            commentStyle: decoded.commentStyle,
            headerFooter: decoded.headerFooter,
            typographyPreset: decoded.typographyPreset,
            iconOverrides: sanitizedIcons
        )
        customPacks.insert(imported, at: 0)
        persistCustomPacks()
        activePackID = imported.id
        return imported
    }

    // MARK: - JSON & Archive Export / Import

    func exportPackJSON(_ pack: ThemePack) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(pack)
    }

    @discardableResult
    func importPackJSON(_ data: Data) throws -> ThemePack {
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(ThemePack.self, from: data)
        var chrome = decoded.chrome
        chrome.backgroundImageFilename = nil
        var paper = decoded.readerPaper
        paper.backgroundImageFilename = nil
        paper.darkBackgroundImageFilename = nil
        let imported = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: decoded.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入主题" : decoded.name,
            tagline: decoded.tagline.isEmpty ? "外部导入主题包" : decoded.tagline,
            isBuiltIn: false,
            baseSkin: decoded.baseSkin,
            chrome: chrome,
            readerPaper: paper,
            chapterTitle: decoded.chapterTitle,
            commentStyle: decoded.commentStyle,
            headerFooter: decoded.headerFooter,
            typographyPreset: decoded.typographyPreset,
            iconOverrides: decoded.iconOverrides.compactMapValues { ov in
                guard let sym = ov.symbolName, !sym.isEmpty else { return nil }
                return ThemeIconOverride(symbolName: sym, imageFilename: nil, useOriginalColors: false)
            }
        )
        customPacks.insert(imported, at: 0)
        persistCustomPacks()
        activePackID = imported.id
        return imported
    }

    @discardableResult
    func importPackArchive(from fileURL: URL, assetStore: ThemeAssetStore? = nil) throws -> ThemePack {
        let store = assetStore ?? self.assetStore
        let imported = try ThemeArchiveService.importArchive(from: fileURL, assetStore: store)
        customPacks.insert(imported, at: 0)
        persistCustomPacks()
        activePackID = imported.id
        return imported
    }

    func exportPackArchive(_ pack: ThemePack, assetStore: ThemeAssetStore? = nil) throws -> URL {
        let store = assetStore ?? self.assetStore
        return try ThemeArchiveService.exportArchive(pack: pack, assetStore: store)
    }

    func resolvedPalette(colorScheme: ColorScheme) -> AppSkinPalette {
        AppSkinPalette.palette(for: effectivePack(for: colorScheme), colorScheme: colorScheme)
    }

    // MARK: - Persistence

    private func loadCustomPacks() {
        guard let data = try? Data(contentsOf: storageFileURL),
              let decoded = try? JSONDecoder().decode([ThemePack].self, from: data) else {
            customPacks = []
            return
        }
        customPacks = decoded.map { pack in
            var copy = pack
            copy.isBuiltIn = false
            return copy
        }
    }

    private func persistCustomPacks() {
        guard let data = try? JSONEncoder().encode(customPacks) else { return }
        try? data.write(to: storageFileURL, options: .atomic)
    }
}
