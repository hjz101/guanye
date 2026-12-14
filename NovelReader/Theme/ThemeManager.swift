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
        static let readerPackID = "theme.readerPackID"
        static let appearanceMode = "theme.appearanceMode"
        static let autoSwitchDayNightPacks = "theme.autoSwitchDayNightPacks"
        static let dayPackID = "theme.dayPackID"
        static let nightPackID = "theme.nightPackID"
        static let useScheduledDayNight = "theme.useScheduledDayNight"
        static let useSolarDayNight = "theme.useSolarDayNight"
        static let nightStartMinutes = "theme.nightStartMinutes"
        static let nightEndMinutes = "theme.nightEndMinutes"
        static let bookThemeBindings = "theme.bookThemeBindings"
        static let groupThemeBindings = "theme.groupThemeBindings"
        static let pinnedPackIDs = "theme.pinnedPackIDs"
    }

    static let shareCodePrefix = "GUANYE-THEME:v2:"

    private let defaults: UserDefaults
    private let storageFileURL: URL
    private let scheduleNow: () -> Date
    private let scheduleSleep: @MainActor (UInt64) async throws -> Void
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var applicationActive = false
    @ObservationIgnored private var scheduleGeneration: UInt64 = 0
    let assetStore: ThemeAssetStore
    private var originalRecoveryData: Data?
    private var hasUnrecoveredPacks = false
    private var storageReadFailed = false
    private(set) var storageWarning: String?
    private(set) var storageError: String?
    private(set) var recoveryBackupURL: URL?

    private var recoveryDirectory: URL {
        storageFileURL.deletingLastPathComponent().appendingPathComponent("Recovery", isDirectory: true)
    }

    var customPacks: [ThemePack] = []
    var activePackID: String {
        didSet {
            defaults.set(activePackID, forKey: Keys.activePackID)
            prewarmActiveWallpapers()
        }
    }
    /// Optional independent theme pack dedicated to the Reader (`nil` = follow global theme).
    var readerPackID: String? {
        didSet {
            if let readerPackID, !readerPackID.isEmpty {
                defaults.set(readerPackID, forKey: Keys.readerPackID)
            } else {
                defaults.removeObject(forKey: Keys.readerPackID)
            }
            prewarmActiveWallpapers()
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
            refreshScheduleTick()
            reconcileScheduleTask()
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
            if useScheduledDayNight && useSolarDayNight { useSolarDayNight = false }
            refreshScheduleTick()
            reconcileScheduleTask()
        }
    }
    var useSolarDayNight: Bool {
        didSet {
            defaults.set(useSolarDayNight, forKey: Keys.useSolarDayNight)
            if useSolarDayNight && useScheduledDayNight { useScheduledDayNight = false }
            refreshScheduleTick()
            reconcileScheduleTask()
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
    /// Per-shelf-group theme bindings (`shelfGroup -> packID`) persisted across launches.
    var groupThemeBindings: [String: String] = [:] {
        didSet {
            defaults.set(groupThemeBindings, forKey: Keys.groupThemeBindings)
        }
    }
    /// Pinned favorite theme pack IDs shown first in Theme Studio.
    var pinnedPackIDs: Set<String> = [] {
        didSet {
            defaults.set(Array(pinnedPackIDs), forKey: Keys.pinnedPackIDs)
        }
    }
    /// Incremented whenever shared asset library contents change so SwiftUI views refresh immediately.
    var assetLibraryRevision: Int = 0
    /// Non-nil while the user is reading a book that may have a per-book theme override.
    var activeBookOverrideID: UUID? = nil
    /// Non-nil while the user is reading a book belonging to a shelf group that may have a group theme binding.
    var activeBookGroupOverride: String? = nil

    @ObservationIgnored private var resolvedPaletteCache: [ColorScheme: (pack: ThemePack, palette: AppSkinPalette)] = [:]
    @ObservationIgnored private var resolvedReaderPaletteCache: [ColorScheme: (pack: ThemePack, palette: AppSkinPalette)] = [:]

    init(
        defaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        assetStore: ThemeAssetStore = .shared,
        scheduleNow: @escaping () -> Date = { .now },
        scheduleSleep: @escaping @MainActor (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.defaults = defaults
        self.assetStore = assetStore
        self.scheduleNow = scheduleNow
        self.scheduleSleep = scheduleSleep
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
            ?? ThemePack.builtInID(for: .pureGlass)
        self.activePackID = savedID
        let savedReaderID = defaults.string(forKey: Keys.readerPackID)
        self.readerPackID = (savedReaderID?.isEmpty == false) ? savedReaderID : nil
        self.appearanceMode = AppAppearanceMode(rawValue: defaults.string(forKey: Keys.appearanceMode) ?? "") ?? .system
        self.autoSwitchDayNightPacks = defaults.object(forKey: Keys.autoSwitchDayNightPacks) as? Bool ?? false
        self.dayPackID = defaults.string(forKey: Keys.dayPackID)
            ?? ThemePack.builtInID(for: .pureGlass)
        self.nightPackID = defaults.string(forKey: Keys.nightPackID)
            ?? ThemePack.builtInID(for: .midnightPrism)
        self.useScheduledDayNight = defaults.object(forKey: Keys.useScheduledDayNight) as? Bool ?? false
        self.useSolarDayNight = defaults.object(forKey: Keys.useSolarDayNight) as? Bool ?? false
        self.nightStartMinutes = defaults.object(forKey: Keys.nightStartMinutes) as? Int ?? (22 * 60)
        self.nightEndMinutes = defaults.object(forKey: Keys.nightEndMinutes) as? Int ?? (7 * 60)
        self.bookThemeBindings = defaults.dictionary(forKey: Keys.bookThemeBindings) as? [String: String] ?? [:]
        self.groupThemeBindings = defaults.dictionary(forKey: Keys.groupThemeBindings) as? [String: String] ?? [:]
        self.pinnedPackIDs = Set(defaults.stringArray(forKey: Keys.pinnedPackIDs) ?? [])

        loadCustomPacks()
        validatePackReferences()
        prewarmActiveWallpapers()
    }

    func prewarmActiveWallpapers() {
        assetStore.prewarmWallpapers(for: activePack)
        if let readerPack, readerPack.id != activePack.id {
            assetStore.prewarmWallpapers(for: readerPack)
        }
    }

    func bumpAssetLibraryRevision() {
        assetLibraryRevision &+= 1
    }

    func referenceCount(for asset: ThemeLibraryAsset) -> Int {
        guard let filename = asset.filename, !filename.isEmpty else { return 0 }
        return allPacks.filter { $0.referencedAssetFilenames.contains(filename) }.count
    }

    /// Precomputes filename -> pack reference count in O(P) so 500-item asset grids stay O(1) per cell.
    var referenceCountByFilename: [String: Int] {
        var counts: [String: Int] = [:]
        for pack in allPacks {
            for name in pack.referencedAssetFilenames {
                counts[name, default: 0] += 1
            }
        }
        return counts
    }

    var allReferencedAssetFilenames: Set<String> {
        allPacks.reduce(into: Set<String>()) { $0.formUnion($1.referencedAssetFilenames) }
    }

    @discardableResult
    func collectAssetsIntoLibrary(from pack: ThemePack) -> Int {
        let count = assetStore.collectAssets(from: pack)
        if count > 0 { bumpAssetLibraryRevision() }
        return count
    }

    private func validatePackReferences() {
        // Missing packs may still be present in the preserved, unreadable original.
        guard !hasUnrecoveredPacks, !storageReadFailed else { return }
        let validIDs = Set(allPacks.map(\.id))
        if !validIDs.contains(activePackID) {
            activePackID = ThemePack.builtInID(for: .pureGlass)
        }
        if let readerID = readerPackID, !validIDs.contains(readerID) {
            readerPackID = nil
        }
        if !validIDs.contains(dayPackID) {
            dayPackID = ThemePack.builtInID(for: .pureGlass)
        }
        if !validIDs.contains(nightPackID) {
            nightPackID = ThemePack.builtInID(for: .midnightPrism)
        }
        let cleanedBindings = bookThemeBindings.filter { validIDs.contains($0.value) }
        if cleanedBindings.count != bookThemeBindings.count {
            bookThemeBindings = cleanedBindings
        }
        let cleanedGroups = groupThemeBindings.filter { validIDs.contains($0.value) }
        if cleanedGroups.count != groupThemeBindings.count {
            groupThemeBindings = cleanedGroups
        }
        let cleanedPins = pinnedPackIDs.intersection(validIDs)
        if cleanedPins.count != pinnedPackIDs.count {
            pinnedPackIDs = cleanedPins
        }
    }

    var allPacks: [ThemePack] {
        ThemePack.builtInPacks + customPacks
    }

    var activePack: ThemePack {
        allPacks.first(where: { $0.id == activePackID })
            ?? ThemePack.builtInPacks[0]
    }

    /// Explicitly selected independent reader theme pack, or `nil` when following the global theme.
    var readerPack: ThemePack? {
        guard let readerPackID, !readerPackID.isEmpty else { return nil }
        return allPacks.first(where: { $0.id == readerPackID })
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

    /// Preferred ColorScheme for the root WindowGroup, honoring solar or scheduled night window when active.
    var effectivePreferredColorScheme: ColorScheme? {
        _ = scheduleTick
        if autoSwitchDayNightPacks && useSolarDayNight {
            return SolarTimeCalculator.isNight(at: scheduleNow()) ? .dark : .light
        }
        if autoSwitchDayNightPacks && useScheduledDayNight {
            return isScheduledNight(at: scheduleNow()) ? .dark : .light
        }
        return appearanceMode.preferredColorScheme
    }

    func refreshScheduleTick() {
        scheduleTick &+= 1
    }

    /// The application lifecycle owns this, including while a reader is presented.
    func setApplicationActive(_ active: Bool) {
        let becameActive = active && !applicationActive
        applicationActive = active
        if becameActive { refreshScheduleTick() }
        reconcileScheduleTask()
    }

    private func reconcileScheduleTask() {
        guard applicationActive, autoSwitchDayNightPacks, (useScheduledDayNight || useSolarDayNight) else {
            scheduleGeneration &+= 1
            scheduleTask?.cancel()
            scheduleTask = nil
            return
        }
        guard scheduleTask == nil else { return }
        scheduleGeneration &+= 1
        let generation = scheduleGeneration
        let now = scheduleNow
        let sleep = scheduleSleep
        scheduleTask = Task { [weak self] in
            defer {
                if self?.scheduleGeneration == generation { self?.scheduleTask = nil }
            }
            while !Task.isCancelled {
                let seconds = now().timeIntervalSince1970
                let delay = seconds.isFinite ? min(60, max(0.05, 60 - seconds.truncatingRemainder(dividingBy: 60))) : 60
                do { try await sleep(UInt64(delay * 1_000_000_000)) } catch { return }
                guard !Task.isCancelled, let self, self.scheduleGeneration == generation else { return }
                self.refreshScheduleTick()
            }
        }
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

    func bindTheme(_ packID: String?, forShelfGroup groupName: String) {
        let key = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if let packID, !packID.isEmpty, allPacks.contains(where: { $0.id == packID }) {
            groupThemeBindings[key] = packID
        } else {
            groupThemeBindings.removeValue(forKey: key)
        }
    }

    func boundThemePackID(forShelfGroup groupName: String) -> String? {
        let key = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let id = groupThemeBindings[key],
              allPacks.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    func togglePinPack(_ id: String) {
        if pinnedPackIDs.contains(id) {
            pinnedPackIDs.remove(id)
        } else if allPacks.contains(where: { $0.id == id }) {
            pinnedPackIDs.insert(id)
        }
    }

    func isPackPinned(_ id: String) -> Bool {
        pinnedPackIDs.contains(id)
    }

    /// Returns the active pack for a given Light/Dark color scheme, honoring per-book override first,
    /// then shelf-group binding, then Day/Night auto-switching, and finally the global active pack.
    func effectivePack(for colorScheme: ColorScheme, at date: Date? = nil) -> ThemePack {
        _ = scheduleTick
        if let overrideBookID = activeBookOverrideID,
           let boundID = bookThemeBindings[overrideBookID.uuidString],
           let boundPack = allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        if let group = activeBookGroupOverride,
           let boundID = boundThemePackID(forShelfGroup: group),
           let boundPack = allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        guard autoSwitchDayNightPacks else { return activePack }
        let now = date ?? scheduleNow()
        let useNight: Bool
        if useSolarDayNight {
            useNight = SolarTimeCalculator.isNight(at: now)
        } else if useScheduledDayNight {
            useNight = isScheduledNight(at: now)
        } else {
            useNight = (colorScheme == .dark)
        }
        let targetID = useNight ? nightPackID : dayPackID
        return allPacks.first(where: { $0.id == targetID }) ?? activePack
    }

    /// Returns the active reader theme pack, honoring:
    /// 1) per-book binding, 2) shelf-group binding, 3) independent `readerPackID`, 4) global `effectivePack`.
    func effectiveReaderPack(for colorScheme: ColorScheme, at date: Date? = nil) -> ThemePack {
        _ = scheduleTick
        if let overrideBookID = activeBookOverrideID,
           let boundID = bookThemeBindings[overrideBookID.uuidString],
           let boundPack = allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        if let group = activeBookGroupOverride,
           let boundID = boundThemePackID(forShelfGroup: group),
           let boundPack = allPacks.first(where: { $0.id == boundID }) {
            return boundPack
        }
        if let dedicated = readerPack {
            return dedicated
        }
        return effectivePack(for: colorScheme, at: date)
    }

    func selectPack(_ id: String) {
        guard allPacks.contains(where: { $0.id == id }) else { return }
        activePackID = id
    }

    func selectReaderPack(_ id: String?) {
        guard let id, !id.isEmpty else {
            readerPackID = nil
            return
        }
        guard allPacks.contains(where: { $0.id == id }) else { return }
        readerPackID = id
    }

    func selectBuiltInSkin(_ skin: AppSkinKind) {
        activePackID = ThemePack.builtInID(for: skin)
    }

    @discardableResult
    func duplicatePack(_ source: ThemePack, name: String? = nil, activateGlobal: Bool = true) throws -> ThemePack {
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
        chromeCopy.darkBackgroundImageFilename = cloneAsset(source.chrome.darkBackgroundImageFilename)
        chromeCopy.settingsCard.backgroundImageFilename = cloneAsset(source.chrome.settingsCard.backgroundImageFilename)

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
            iconOverrides: iconOverridesCopy,
            chapterTitleCSS: source.chapterTitleCSS,
            commentBubbleCSS: source.commentBubbleCSS,
            godCommentCSS: source.godCommentCSS
        )
        guard persistCustomPacks([copy] + customPacks) else {
            for filename in copiedMap.values { assetStore.deleteImage(named: filename) }
            throw persistenceFailure
        }
        if activateGlobal { activePackID = copy.id }
        return copy
    }

    @discardableResult
    func updatePack(_ updated: ThemePack, pruneOrphans: Bool = true) -> Bool {
        guard !updated.isBuiltIn else { return false }
        var candidate = customPacks
        if let idx = candidate.firstIndex(where: { $0.id == updated.id }) {
            if candidate[idx] == updated { return true }
            candidate[idx] = updated
        } else {
            candidate.insert(updated, at: 0)
        }
        guard persistCustomPacks(candidate) else { return false }
        if pruneOrphans {
            pruneUnreferencedAssets()
        }
        return true
    }

    @discardableResult
    func deletePack(_ id: String) -> Bool {
        guard let idx = customPacks.firstIndex(where: { $0.id == id }) else { return true }
        var candidate = customPacks
        let removed = candidate.remove(at: idx)
        guard persistCustomPacks(candidate) else { return false }
        if activePackID == id {
            activePackID = ThemePack.builtInID(for: removed.baseSkin)
        }
        if readerPackID == id {
            readerPackID = nil
        }
        if dayPackID == id {
            dayPackID = ThemePack.builtInID(for: .pureGlass)
        }
        if nightPackID == id {
            nightPackID = ThemePack.builtInID(for: .midnightPrism)
        }
        let remainingBindings = bookThemeBindings.filter { $0.value != id }
        if remainingBindings.count != bookThemeBindings.count {
            bookThemeBindings = remainingBindings
        }
        let remainingGroupBindings = groupThemeBindings.filter { $0.value != id }
        if remainingGroupBindings.count != groupThemeBindings.count {
            groupThemeBindings = remainingGroupBindings
        }
        pinnedPackIDs.remove(id)
        LaunchAnimationStore.shared.bindAnimation(nil, forThemePackID: id)
        LoadingAnimationStore.shared.bindAnimation(nil, forThemePackID: id)
        AmbientSoundStore.shared.bindSound(nil, forThemePackID: id)
        pruneUnreferencedAssets()
        return true
    }

    // MARK: - Asset Reference-Counted Garbage Collection

    @discardableResult
    func pruneUnreferencedAssets() -> Int {
        guard !hasUnrecoveredPacks, !storageReadFailed else { return 0 }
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
        stripped.chrome.darkBackgroundImageFilename = nil
        stripped.chrome.settingsCard.backgroundImageFilename = nil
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

    /// Extracts a top-level `{...}` JSON object even when wrapped in AI Markdown code fences or prose.
    nonisolated static func extractJSONObjectString(from rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Prefer content inside a fenced block (` ```json ... ``` `) when present.
        var candidates: [Substring] = []
        if let fenceStart = trimmed.range(of: "```") {
            let afterOpen = trimmed[fenceStart.upperBound...]
            let contentStart = afterOpen.firstIndex(of: "\n").map { afterOpen.index(after: $0) } ?? afterOpen.startIndex
            if let fenceEnd = trimmed[contentStart...].range(of: "```") {
                candidates.append(trimmed[contentStart..<fenceEnd.lowerBound])
            }
        }
        candidates.append(trimmed[...])

        for candidate in candidates {
            guard let openIndex = candidate.firstIndex(of: "{") else { continue }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openIndex
            while idx < candidate.endIndex {
                let ch = candidate[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(candidate[openIndex...idx])
                        }
                    }
                }
                idx = candidate.index(after: idx)
            }
        }
        return nil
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
        } else if let extracted = Self.extractJSONObjectString(from: trimmed) {
            jsonData = Data(extracted.utf8)
        } else {
            throw NSError(domain: "ThemeManager", code: 12, userInfo: [NSLocalizedDescriptionKey: "未识别的主题口令（需以 \(Self.shareCodePrefix) 开头或为 JSON）"])
        }

        let decoded = try JSONDecoder().decode(ThemePack.self, from: jsonData)
        var sanitizedChrome = decoded.chrome
        sanitizedChrome.backgroundImageFilename = nil
        sanitizedChrome.darkBackgroundImageFilename = nil
        sanitizedChrome.settingsCard.backgroundImageFilename = nil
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
            iconOverrides: sanitizedIcons,
            chapterTitleCSS: decoded.chapterTitleCSS,
            commentBubbleCSS: decoded.commentBubbleCSS,
            godCommentCSS: decoded.godCommentCSS
        )
        guard persistCustomPacks([imported] + customPacks) else { throw persistenceFailure }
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
    func importPackJSON(_ data: Data, activateGlobal: Bool = true) throws -> ThemePack {
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(ThemePack.self, from: data)
        var chrome = decoded.chrome
        chrome.backgroundImageFilename = nil
        chrome.darkBackgroundImageFilename = nil
        chrome.settingsCard.backgroundImageFilename = nil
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
            },
            chapterTitleCSS: decoded.chapterTitleCSS,
            commentBubbleCSS: decoded.commentBubbleCSS,
            godCommentCSS: decoded.godCommentCSS
        )
        guard persistCustomPacks([imported] + customPacks) else { throw persistenceFailure }
        if activateGlobal { activePackID = imported.id }
        return imported
    }

    @discardableResult
    func importPackArchiveBundle(
        from fileURL: URL,
        assetStore: ThemeAssetStore? = nil,
        activateGlobal: Bool = true,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        widgetStore: JournalWidgetStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard
    ) throws -> ThemeArchiveImportResult {
        guard !storageReadFailed, !hasUnrecoveredPacks else {
            throw persistenceFailure
        }
        let store = assetStore ?? self.assetStore
        let resolvedLaunch = launchStore ?? LaunchAnimationStore.shared
        let resolvedLoading = loadingStore ?? LoadingAnimationStore.shared
        let resolvedAmbient = AmbientSoundStore.shared
        let resolvedWidgets = widgetStore ?? JournalWidgetStore.shared
        let result = try ThemeArchiveService.importArchiveBundle(
            from: fileURL,
            assetStore: store,
            launchStore: resolvedLaunch,
            loadingStore: resolvedLoading,
            ambientStore: resolvedAmbient,
            widgetStore: resolvedWidgets,
            fontDirectory: fontDirectory,
            fontDefaults: fontDefaults
        )
        let imported = result.pack
        guard persistCustomPacks([imported] + customPacks) else {
            for filename in imported.referencedAssetFilenames { store.deleteImage(named: filename) }
            resolvedLaunch.bindAnimation(nil, forThemePackID: imported.id)
            resolvedLoading.bindAnimation(nil, forThemePackID: imported.id)
            resolvedAmbient.bindSound(nil, forThemePackID: imported.id)
            throw persistenceFailure
        }
        if activateGlobal { activePackID = imported.id }
        return result
    }

    @discardableResult
    func importPackArchive(from fileURL: URL, assetStore: ThemeAssetStore? = nil, activateGlobal: Bool = true) throws -> ThemePack {
        try importPackArchiveBundle(from: fileURL, assetStore: assetStore, activateGlobal: activateGlobal).pack
    }

    // MARK: - Preview-Before-Save Staging (`StagedThemeImport`)

    struct StagedThemeImport: Identifiable, Sendable {
        let id: String
        var pack: ThemePack
        let extrasSummaryText: String?
        let importedFontNames: [String]
        let sourceLabel: String
        let newlyAddedAssets: Set<String>

        init(
            pack: ThemePack,
            extrasSummaryText: String? = nil,
            importedFontNames: [String] = [],
            sourceLabel: String,
            newlyAddedAssets: Set<String> = []
        ) {
            self.id = pack.id
            self.pack = pack
            self.extrasSummaryText = extrasSummaryText
            self.importedFontNames = importedFontNames
            self.sourceLabel = sourceLabel
            self.newlyAddedAssets = newlyAddedAssets
        }
    }

    /// Parses a share code or JSON text into a staged `ThemePack` without saving to disk yet.
    func stageImportShareCode(_ rawText: String) throws -> StagedThemeImport {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "ThemeManager", code: 10, userInfo: [NSLocalizedDescriptionKey: "剪贴板为空，未找到主题口令"])
        }

        let jsonData: Data
        let sourceLabel: String
        if let prefixRange = trimmed.range(of: Self.shareCodePrefix) {
            let payloadPart = String(trimmed[prefixRange.upperBound...])
                .components(separatedBy: .whitespacesAndNewlines)
                .first ?? ""
            guard let compressed = Data(base64Encoded: payloadPart) else {
                throw NSError(domain: "ThemeManager", code: 11, userInfo: [NSLocalizedDescriptionKey: "主题口令编码格式无效"])
            }
            jsonData = try (compressed as NSData).decompressed(using: .zlib) as Data
            sourceLabel = "主题口令"
        } else if let extracted = Self.extractJSONObjectString(from: trimmed) {
            jsonData = Data(extracted.utf8)
            sourceLabel = "JSON 文本"
        } else {
            throw NSError(domain: "ThemeManager", code: 12, userInfo: [NSLocalizedDescriptionKey: "未识别的主题口令（需以 \(Self.shareCodePrefix) 开头或为 JSON）"])
        }

        let decoded = try JSONDecoder().decode(ThemePack.self, from: jsonData)
        var sanitizedChrome = decoded.chrome
        sanitizedChrome.backgroundImageFilename = nil
        sanitizedChrome.darkBackgroundImageFilename = nil
        sanitizedChrome.settingsCard.backgroundImageFilename = nil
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
        let stagedPack = ThemePack(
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
            iconOverrides: sanitizedIcons,
            chapterTitleCSS: decoded.chapterTitleCSS,
            commentBubbleCSS: decoded.commentBubbleCSS,
            godCommentCSS: decoded.godCommentCSS
        )
        return StagedThemeImport(pack: stagedPack, sourceLabel: sourceLabel)
    }

    /// Parses a standalone `.json` theme file into a staged `ThemePack` without saving to disk yet.
    func stageImportPackJSON(_ data: Data) throws -> StagedThemeImport {
        let decoded = try JSONDecoder().decode(ThemePack.self, from: data)
        var chrome = decoded.chrome
        chrome.backgroundImageFilename = nil
        chrome.darkBackgroundImageFilename = nil
        chrome.settingsCard.backgroundImageFilename = nil
        var paper = decoded.readerPaper
        paper.backgroundImageFilename = nil
        paper.darkBackgroundImageFilename = nil
        let stagedPack = ThemePack(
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
            },
            chapterTitleCSS: decoded.chapterTitleCSS,
            commentBubbleCSS: decoded.commentBubbleCSS,
            godCommentCSS: decoded.godCommentCSS
        )
        return StagedThemeImport(pack: stagedPack, sourceLabel: "JSON 文件")
    }

    /// Unpacks a `.qtheme` archive for live preview without persisting the `ThemePack` yet.
    /// Any newly extracted asset files are tracked so `discardStagedImport` can clean them up on cancel.
    func stageImportArchiveBundle(from fileURL: URL) throws -> StagedThemeImport {
        guard !storageReadFailed, !hasUnrecoveredPacks else {
            throw persistenceFailure
        }
        let existingRefs = allReferencedAssetFilenames
        let result = try ThemeArchiveService.importArchiveBundle(
            from: fileURL,
            assetStore: assetStore,
            launchStore: LaunchAnimationStore.shared,
            loadingStore: LoadingAnimationStore.shared,
            ambientStore: AmbientSoundStore.shared,
            widgetStore: JournalWidgetStore.shared
        )
        let newlyAdded = result.pack.referencedAssetFilenames.subtracting(existingRefs)
        return StagedThemeImport(
            pack: result.pack,
            extrasSummaryText: result.extrasSummaryText,
            importedFontNames: result.importedFontNames,
            sourceLabel: ".qtheme 主题包",
            newlyAddedAssets: newlyAdded
        )
    }

    /// Commits a previewed staged import into `customPacks` and optionally activates it globally.
    @discardableResult
    func commitStagedImport(
        _ staged: StagedThemeImport,
        customName: String? = nil,
        activateGlobal: Bool = true
    ) throws -> ThemePack {
        var pack = staged.pack
        if let customName {
            let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { pack.name = trimmed }
        }
        guard persistCustomPacks([pack] + customPacks) else {
            discardStagedImport(staged)
            throw persistenceFailure
        }
        if activateGlobal { activePackID = pack.id }
        return pack
    }

    /// Discards a previewed staged import and deletes any unreferenced asset files it extracted.
    func discardStagedImport(_ staged: StagedThemeImport) {
        let protected = allReferencedAssetFilenames
        for filename in staged.newlyAddedAssets where !protected.contains(filename) {
            assetStore.deleteImage(named: filename)
        }
        LaunchAnimationStore.shared.bindAnimation(nil, forThemePackID: staged.pack.id)
        LoadingAnimationStore.shared.bindAnimation(nil, forThemePackID: staged.pack.id)
        AmbientSoundStore.shared.bindSound(nil, forThemePackID: staged.pack.id)
    }

    func buildExportBundle(
        for pack: ThemePack,
        includeBoundSplash: Bool = true,
        overrideSplashItem: LaunchAnimationItem? = nil,
        includeBoundLoader: Bool = true,
        overrideLoaderItem: LoadingAnimationItem? = nil,
        includeBoundAmbient: Bool = true,
        widgets: [JournalWidgetDefinition] = [],
        fontURLs: [URL]? = nil,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        widgetStore: JournalWidgetStore? = nil
    ) -> ThemeArchiveExportBundle {
        let resolvedLaunch = launchStore ?? LaunchAnimationStore.shared
        let resolvedLoading = loadingStore ?? LoadingAnimationStore.shared
        let resolvedAmbient = ambientStore ?? AmbientSoundStore.shared
        let resolvedWidgets = widgetStore ?? JournalWidgetStore.shared

        var bundle = ThemeArchiveExportBundle()

        let splashCandidate: LaunchAnimationItem? = {
            if let overrideSplashItem { return overrideSplashItem }
            guard includeBoundSplash,
                  let boundID = resolvedLaunch.boundAnimationID(forThemePackID: pack.id) else { return nil }
            return resolvedLaunch.item(forID: boundID)
        }()
        if let splash = splashCandidate {
            if splash.isBuiltIn {
                bundle.builtInSplashID = splash.id
            } else if let data = try? resolvedLaunch.exportPackageData(for: splash) {
                bundle.splashPackageData = data
            }
        }

        let loaderCandidate: LoadingAnimationItem? = {
            if let overrideLoaderItem { return overrideLoaderItem }
            guard includeBoundLoader,
                  let boundID = resolvedLoading.boundAnimationID(forThemePackID: pack.id) else { return nil }
            return resolvedLoading.item(forID: boundID)
        }()
        if let loader = loaderCandidate {
            if loader.isBuiltIn {
                bundle.builtInLoaderID = loader.id
            } else if let data = try? resolvedLoading.exportPackageData(for: loader) {
                bundle.loaderPackageData = data
            }
        }

        if includeBoundAmbient,
           let boundAmbientID = resolvedAmbient.boundSoundID(forThemePackID: pack.id),
           let ambientItem = resolvedAmbient.item(forID: boundAmbientID) {
            if ambientItem.isBuiltIn {
                bundle.builtInAmbientID = ambientItem.id
            } else if let audioURL = resolvedAmbient.audioFileURL(for: ambientItem) {
                bundle.ambientAudioURL = audioURL
                bundle.ambientAudioName = ambientItem.name
            }
        }

        for widget in widgets {
            if let data = try? resolvedWidgets.exportWidgetData(widget) {
                bundle.widgetPackages.append((filename: widget.name, data: data))
            }
        }

        if let fontURLs {
            bundle.fontFileURLs = fontURLs
        } else if let psName = pack.typographyPreset?.customFontPostScriptName,
                  !psName.isEmpty,
                  let url = CustomFontManager.fontFileURL(forPostScriptName: psName) {
            bundle.fontFileURLs = [url]
        }

        return bundle
    }

    func exportPackArchive(
        _ pack: ThemePack,
        bundle: ThemeArchiveExportBundle? = nil,
        assetStore: ThemeAssetStore? = nil
    ) throws -> URL {
        let store = assetStore ?? self.assetStore
        let resolvedBundle = bundle ?? buildExportBundle(for: pack)
        return try ThemeArchiveService.exportArchive(pack: pack, assetStore: store, bundle: resolvedBundle)
    }

    func resolvedPalette(colorScheme: ColorScheme) -> AppSkinPalette {
        let pack = effectivePack(for: colorScheme)
        if let cached = resolvedPaletteCache[colorScheme], cached.pack == pack {
            return cached.palette
        }
        ThemeDisplayFontBridge.set(pack.chrome.titleFontStyle)
        let palette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
        resolvedPaletteCache[colorScheme] = (pack, palette)
        return palette
    }

    func resolvedReaderPalette(colorScheme: ColorScheme) -> AppSkinPalette {
        let pack = effectiveReaderPack(for: colorScheme)
        if let cached = resolvedReaderPaletteCache[colorScheme], cached.pack == pack {
            return cached.palette
        }
        let palette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
        resolvedReaderPaletteCache[colorScheme] = (pack, palette)
        return palette
    }

    // MARK: - Persistence

    private func loadCustomPacks() {
        let backups = (try? FileManager.default.contentsOfDirectory(at: recoveryDirectory, includingPropertiesForKeys: nil)) ?? []
        if let backup = backups.first(where: { $0.pathExtension == "json" }) {
            hasUnrecoveredPacks = true
            recoveryBackupURL = backup
            storageWarning = "曾有主题配置无法读取，原始配置保存在 Recovery 目录，素材清理已暂停。"
        }
        guard FileManager.default.fileExists(atPath: storageFileURL.path) else { return }
        let data: Data
        do { data = try Data(contentsOf: storageFileURL) }
        catch {
            storageReadFailed = true
            storageError = "无法读取主题配置，已暂停保存和素材清理：\(error.localizedDescription)"
            return
        }
        let decoded: [ThemePack]
        do { decoded = try JSONDecoder().decode([ThemePack].self, from: data) }
        catch {
            originalRecoveryData = data
            hasUnrecoveredPacks = true
            let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
            decoded = elements?.compactMap { element in
                guard let bytes = try? JSONSerialization.data(withJSONObject: element, options: [.fragmentsAllowed]) else { return nil }
                return try? JSONDecoder().decode(ThemePack.self, from: bytes)
            } ?? []
            storageWarning = "主题配置有损坏，已恢复 \(decoded.count) 个主题。原件将在下次保存前备份；未恢复主题的绑定和素材会保留。"
        }
        customPacks = decoded.map { pack in
            var copy = pack
            copy.isBuiltIn = false
            return copy
        }
    }

    var persistenceFailure: NSError {
        NSError(domain: "ThemeManager", code: 20, userInfo: [NSLocalizedDescriptionKey: storageError ?? "主题保存失败"])
    }

    private func persistCustomPacks(_ candidate: [ThemePack]) -> Bool {
        do {
            guard !storageReadFailed else { throw persistenceFailure }
            let data = try JSONEncoder().encode(candidate)
            if let original = originalRecoveryData {
                try FileManager.default.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
                let backup = recoveryDirectory.appendingPathComponent("packs-original-\(UUID().uuidString).json")
                try original.write(to: backup, options: .atomic)
                guard try Data(contentsOf: backup) == original else {
                    throw NSError(domain: "ThemeManager", code: 21, userInfo: [NSLocalizedDescriptionKey: "原始主题备份校验失败"])
                }
                recoveryBackupURL = backup
                originalRecoveryData = nil
                storageWarning = "已备份原始主题配置至 Recovery/\(backup.lastPathComponent)。未恢复主题的绑定和素材会保留。"
            }
            try data.write(to: storageFileURL, options: .atomic)
            customPacks = candidate
            storageError = nil
            return true
        } catch {
            storageError = "主题未保存，原配置保持不变：\(error.localizedDescription)"
            return false
        }
    }
}
