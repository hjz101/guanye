import Foundation
import Observation
import SwiftUI

/// Central observable facade for built-in + custom `ThemePack` instances.
/// Delegates persistence to `ThemeRepository`, routing to `ThemeResolver`,
/// import/export staging to `ThemePackagePipeline`, and companion cleanup to `ThemeAttachmentRegistry`.
@Observable
@MainActor
final class ThemeManager {
    static let shared = ThemeManager()
    static let shareCodePrefix = ThemePackagePipeline.shareCodePrefix

    typealias StagedThemeImport = ThemePackagePipeline.StagedThemeImport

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

    private let defaults: UserDefaults
    private let repository: ThemeRepository
    private let scheduleNow: () -> Date
    private let scheduleSleep: @MainActor (UInt64) async throws -> Void
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var applicationActive = false
    @ObservationIgnored private var scheduleGeneration: UInt64 = 0

    let assetStore: ThemeAssetStore
    private(set) var storageWarning: String?
    private(set) var storageError: String?
    private(set) var recoveryBackupURL: URL?

    var customPacks: [ThemePack] = [] {
        didSet {
            cachedAllPacks = nil
            routingRevision &+= 1
        }
    }
    var activePackID: String {
        didSet {
            routingRevision &+= 1
            defaults.set(activePackID, forKey: Keys.activePackID)
            prewarmActiveWallpapers()
            syncWidgetThemePalette()
        }
    }
    /// Optional independent theme pack dedicated to the Reader (`nil` = follow global theme).
    var readerPackID: String? {
        didSet {
            routingRevision &+= 1
            if let readerPackID, !readerPackID.isEmpty {
                defaults.set(readerPackID, forKey: Keys.readerPackID)
            } else {
                defaults.removeObject(forKey: Keys.readerPackID)
            }
            prewarmActiveWallpapers()
        }
    }
    /// In-memory session-only reader theme override applied by F14 auto-switch rules.
    /// Never written to UserDefaults so process termination inside ReaderView never corrupts user preferences.
    var ephemeralAutoReaderPackID: String? {
        didSet {
            routingRevision &+= 1
            prewarmActiveWallpapers()
        }
    }
    var appearanceMode: AppAppearanceMode {
        didSet {
            routingRevision &+= 1
            defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
        }
    }
    var autoSwitchDayNightPacks: Bool {
        didSet {
            routingRevision &+= 1
            defaults.set(autoSwitchDayNightPacks, forKey: Keys.autoSwitchDayNightPacks)
            refreshScheduleTick()
            reconcileScheduleTask()
            prewarmActiveWallpapers()
        }
    }
    var dayPackID: String {
        didSet {
            routingRevision &+= 1
            defaults.set(dayPackID, forKey: Keys.dayPackID)
            prewarmActiveWallpapers()
        }
    }
    var nightPackID: String {
        didSet {
            routingRevision &+= 1
            defaults.set(nightPackID, forKey: Keys.nightPackID)
            prewarmActiveWallpapers()
        }
    }
    var useScheduledDayNight: Bool {
        didSet {
            routingRevision &+= 1
            defaults.set(useScheduledDayNight, forKey: Keys.useScheduledDayNight)
            if useScheduledDayNight && useSolarDayNight { useSolarDayNight = false }
            refreshScheduleTick()
            reconcileScheduleTask()
        }
    }
    var useSolarDayNight: Bool {
        didSet {
            routingRevision &+= 1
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
            routingRevision &+= 1
            defaults.set(clamped, forKey: Keys.nightStartMinutes)
        }
    }
    /// Minutes from midnight (0...1439), default 07:00 (420).
    var nightEndMinutes: Int {
        didSet {
            let clamped = min(max(nightEndMinutes, 0), 1439)
            if clamped != nightEndMinutes { nightEndMinutes = clamped; return }
            routingRevision &+= 1
            defaults.set(clamped, forKey: Keys.nightEndMinutes)
        }
    }
    /// Incremented periodically when scheduled Day/Night switching is active so SwiftUI views refresh automatically.
    var scheduleTick: Int = 0 {
        didSet {
            routingRevision &+= 1
        }
    }
    /// Per-book theme bindings (`bookID.uuidString -> packID`) persisted across launches.
    var bookThemeBindings: [String: String] = [:] {
        didSet {
            routingRevision &+= 1
            defaults.set(bookThemeBindings, forKey: Keys.bookThemeBindings)
        }
    }
    /// Per-shelf-group theme bindings (`shelfGroup -> packID`) persisted across launches.
    var groupThemeBindings: [String: String] = [:] {
        didSet {
            routingRevision &+= 1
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
    var activeBookOverrideID: UUID? = nil {
        didSet {
            routingRevision &+= 1
        }
    }
    /// Non-nil while the user is reading a book belonging to a shelf group that may have a group theme binding.
    var activeBookGroupOverride: String? = nil {
        didSet {
            routingRevision &+= 1
        }
    }

    private struct CachedResolvedRoute {
        let revision: UInt64
        let minuteBucket: Int?
        let pack: ThemePack
        let snapshot: CompiledThemeSnapshot
    }

    @ObservationIgnored private var cachedAllPacks: [ThemePack]? = nil
    @ObservationIgnored private var routingRevision: UInt64 = 0
    @ObservationIgnored private var cachedGlobalRoutes: [ColorScheme: CachedResolvedRoute] = [:]
    @ObservationIgnored private var cachedReaderRoutes: [ColorScheme: CachedResolvedRoute] = [:]
    @ObservationIgnored private var compiledSnapshotCache: [String: CompiledThemeSnapshot] = [:]
    @ObservationIgnored private var compiledSnapshotLRU: [String] = []
    @ObservationIgnored private var pendingPersistTask: Task<Void, Never>?
    @ObservationIgnored private var lastScheduledScheme: ColorScheme?

    init(
        defaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        assetStore: ThemeAssetStore = .shared,
        scheduleNow: @escaping () -> Date = { .now },
        scheduleSleep: @escaping @MainActor (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.defaults = defaults
        self.repository = ThemeRepository(storageDirectory: storageDirectory)
        self.assetStore = assetStore
        self.scheduleNow = scheduleNow
        self.scheduleSleep = scheduleSleep

        self.activePackID = defaults.string(forKey: Keys.activePackID)
            ?? ThemePack.builtInID(for: .pureGlass)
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

        customPacks = repository.loadCustomPacks()
        syncRepositoryState()
        validatePackReferences()
        prewarmActiveWallpapers()
    }

    // MARK: - Asset & Wallpaper Helpers

    func prewarmActiveWallpapers() {
        var seen = Set<String>()
        let candidates: [ThemePack?] = [
            activePack,
            effectivePack(for: .light),
            effectivePack(for: .dark),
            readerPack
        ]
        for pack in candidates.compactMap({ $0 }) where seen.insert(pack.id).inserted {
            assetStore.prewarmWallpapers(for: pack)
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

    // MARK: - Pack Lookup & Routing

    var allPacks: [ThemePack] {
        let currentCustom = customPacks
        if let cached = cachedAllPacks {
            return cached
        }
        let combined = ThemePack.builtInPacks + currentCustom
        cachedAllPacks = combined
        return combined
    }

    var activePack: ThemePack {
        allPacks.first(where: { $0.id == activePackID })
            ?? ThemePack.builtInPacks[0]
    }

    /// Explicitly selected independent reader theme pack (or ephemeral F14 auto-rule override),
    /// or `nil` when following the global theme.
    var readerPack: ThemePack? {
        if let ephemeral = ephemeralAutoReaderPackID, !ephemeral.isEmpty,
           let pack = allPacks.first(where: { $0.id == ephemeral }) {
            return pack
        }
        guard let readerPackID, !readerPackID.isEmpty else { return nil }
        return allPacks.first(where: { $0.id == readerPackID })
    }

    private var routingContext: ThemeResolver.RoutingContext {
        ThemeResolver.RoutingContext(
            allPacks: allPacks,
            activePack: activePack,
            readerPack: readerPack,
            activeBookOverrideID: activeBookOverrideID,
            activeBookGroupOverride: activeBookGroupOverride,
            bookThemeBindings: bookThemeBindings,
            groupThemeBindings: groupThemeBindings,
            appearanceMode: appearanceMode,
            autoSwitchDayNightPacks: autoSwitchDayNightPacks,
            useSolarDayNight: useSolarDayNight,
            useScheduledDayNight: useScheduledDayNight,
            nightStartMinutes: nightStartMinutes,
            nightEndMinutes: nightEndMinutes,
            dayPackID: dayPackID,
            nightPackID: nightPackID
        )
    }

    /// Evaluates whether the given wall-clock date falls inside `[nightStartMinutes, nightEndMinutes)` (supports overnight wrap).
    func isScheduledNight(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        ThemeResolver.isScheduledNight(
            at: date,
            nightStartMinutes: nightStartMinutes,
            nightEndMinutes: nightEndMinutes,
            calendar: calendar
        )
    }

    /// Preferred ColorScheme for the root WindowGroup, honoring solar or scheduled night window when active.
    var effectivePreferredColorScheme: ColorScheme? {
        _ = scheduleTick
        return ThemeResolver.effectivePreferredColorScheme(context: routingContext, now: scheduleNow())
    }

    func refreshScheduleTick() {
        guard autoSwitchDayNightPacks && (useScheduledDayNight || useSolarDayNight) else { return }
        scheduleTick &+= 1
    }

    /// The application lifecycle owns this, including while a reader is presented.
    func setApplicationActive(_ active: Bool) {
        let becameActive = active && !applicationActive
        applicationActive = active
        if !active {
            flushPendingPackPersistence()
        }
        if becameActive {
            lastScheduledScheme = ThemeResolver.effectivePreferredColorScheme(context: routingContext, now: scheduleNow())
            refreshScheduleTick()
        }
        reconcileScheduleTask()
    }

    private func reconcileScheduleTask() {
        guard applicationActive, autoSwitchDayNightPacks, (useScheduledDayNight || useSolarDayNight) else {
            scheduleGeneration &+= 1
            scheduleTask?.cancel()
            scheduleTask = nil
            lastScheduledScheme = nil
            return
        }
        guard scheduleTask == nil else { return }
        scheduleGeneration &+= 1
        let generation = scheduleGeneration
        let now = scheduleNow
        let sleep = scheduleSleep
        lastScheduledScheme = ThemeResolver.effectivePreferredColorScheme(context: routingContext, now: now())
        scheduleTask = Task { [weak self] in
            defer {
                if self?.scheduleGeneration == generation { self?.scheduleTask = nil }
            }
            while !Task.isCancelled {
                let seconds = now().timeIntervalSince1970
                let delay = seconds.isFinite ? min(60, max(0.05, 60 - seconds.truncatingRemainder(dividingBy: 60))) : 60
                do { try await sleep(UInt64(delay * 1_000_000_000)) } catch { return }
                guard !Task.isCancelled, let self, self.scheduleGeneration == generation else { return }
                let resolved = ThemeResolver.effectivePreferredColorScheme(context: self.routingContext, now: now())
                if resolved != self.lastScheduledScheme {
                    self.lastScheduledScheme = resolved
                    self.refreshScheduleTick()
                }
            }
        }
    }

    // MARK: - Bindings & Pins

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
        ThemeResolver.boundThemePackID(
            forShelfGroup: groupName,
            groupThemeBindings: groupThemeBindings,
            allPacks: allPacks
        )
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

    private var usesClockRouting: Bool {
        autoSwitchDayNightPacks && (useScheduledDayNight || useSolarDayNight)
    }

    private func currentMinuteBucket(now: Date) -> Int? {
        usesClockRouting ? Int(floor(now.timeIntervalSince1970 / 60.0)) : nil
    }

    private func trackGlobalRoutingDependencies() {
        _ = customPacks
        _ = activePackID
        _ = appearanceMode
        _ = autoSwitchDayNightPacks
        _ = dayPackID
        _ = nightPackID
        _ = useScheduledDayNight
        _ = useSolarDayNight
        _ = nightStartMinutes
        _ = nightEndMinutes
        _ = scheduleTick
    }

    private func trackReaderRoutingDependencies() {
        trackGlobalRoutingDependencies()
        _ = readerPackID
        _ = ephemeralAutoReaderPackID
        _ = bookThemeBindings
        _ = groupThemeBindings
        _ = activeBookOverrideID
        _ = activeBookGroupOverride
    }

    private func cachedGlobalRoute(for colorScheme: ColorScheme) -> CachedResolvedRoute {
        trackGlobalRoutingDependencies()
        let now = usesClockRouting ? scheduleNow() : Date.distantPast
        let bucket = currentMinuteBucket(now: now)
        if let hit = cachedGlobalRoutes[colorScheme],
           hit.revision == routingRevision,
           hit.minuteBucket == bucket {
            return hit
        }
        let pack = ThemeResolver.effectivePack(
            context: routingContext,
            colorScheme: colorScheme,
            now: usesClockRouting ? now : scheduleNow()
        )
        let route = CachedResolvedRoute(
            revision: routingRevision,
            minuteBucket: bucket,
            pack: pack,
            snapshot: compiledSnapshot(for: pack)
        )
        cachedGlobalRoutes[colorScheme] = route
        return route
    }

    private func cachedReaderRoute(for colorScheme: ColorScheme) -> CachedResolvedRoute {
        trackReaderRoutingDependencies()
        let now = usesClockRouting ? scheduleNow() : Date.distantPast
        let bucket = currentMinuteBucket(now: now)
        if let hit = cachedReaderRoutes[colorScheme],
           hit.revision == routingRevision,
           hit.minuteBucket == bucket {
            return hit
        }
        let pack = ThemeResolver.effectiveReaderPack(
            context: routingContext,
            colorScheme: colorScheme,
            now: usesClockRouting ? now : scheduleNow()
        )
        let route = CachedResolvedRoute(
            revision: routingRevision,
            minuteBucket: bucket,
            pack: pack,
            snapshot: compiledSnapshot(for: pack)
        )
        cachedReaderRoutes[colorScheme] = route
        return route
    }

    /// Returns the active pack for a given Light/Dark color scheme.
    func effectivePack(for colorScheme: ColorScheme, at date: Date? = nil) -> ThemePack {
        if date == nil {
            return cachedGlobalRoute(for: colorScheme).pack
        }
        _ = scheduleTick
        return ThemeResolver.effectivePack(
            context: routingContext,
            colorScheme: colorScheme,
            now: date ?? scheduleNow()
        )
    }

    /// Returns the active reader theme pack.
    func effectiveReaderPack(for colorScheme: ColorScheme, at date: Date? = nil) -> ThemePack {
        if date == nil {
            return cachedReaderRoute(for: colorScheme).pack
        }
        _ = scheduleTick
        return ThemeResolver.effectiveReaderPack(
            context: routingContext,
            colorScheme: colorScheme,
            now: date ?? scheduleNow()
        )
    }

    func selectPack(_ id: String) {
        guard allPacks.contains(where: { $0.id == id }) else { return }
        activePackID = id
    }

    func selectReaderPack(_ id: String?) {
        // Explicit user selection always supersedes any transient F14 auto-switch rule.
        if ephemeralAutoReaderPackID != nil {
            ephemeralAutoReaderPackID = nil
        }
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

    // MARK: - Pack CRUD

    @discardableResult
    func duplicatePack(_ source: ThemePack, name: String? = nil, activateGlobal: Bool = true) throws -> ThemePack {
        let baseName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (baseName?.isEmpty == false) ? baseName! : "\(source.name) · 自定义"

        // Deep-copy referenced wallpaper & icon files so editing/deleting the clone never damages the original.
        var copiedMap: [String: String] = [:]
        let remapped = source.remappingAssetFilenames { filename, _ in
            if let already = copiedMap[filename] { return already }
            guard let cloned = assetStore.duplicateImage(named: filename) else { return nil }
            copiedMap[filename] = cloned
            return cloned
        }

        let copy = ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: resolvedName,
            tagline: source.isBuiltIn ? "基于「\(source.name)」改造" : source.tagline,
            isBuiltIn: false,
            baseSkin: remapped.baseSkin,
            chrome: remapped.chrome,
            readerPaper: remapped.readerPaper,
            chapterTitle: remapped.chapterTitle,
            commentStyle: remapped.commentStyle,
            headerFooter: remapped.headerFooter,
            typographyPreset: remapped.typographyPreset,
            iconOverrides: remapped.iconOverrides,
            chapterTitleCSS: remapped.chapterTitleCSS,
            commentBubbleCSS: remapped.commentBubbleCSS,
            godCommentCSS: remapped.godCommentCSS,
            surfaceTokens: remapped.surfaceTokens,
            bookDetail: remapped.bookDetail
        )
        guard persistCustomPacks([copy] + customPacks) else {
            for filename in copiedMap.values { assetStore.deleteImage(named: filename) }
            throw persistenceFailure
        }
        if activateGlobal { activePackID = copy.id }
        return copy
    }

    @discardableResult
    func updatePack(_ updated: ThemePack, pruneOrphans: Bool = true, deferDiskWrite: Bool = false) -> Bool {
        guard !updated.isBuiltIn else { return false }
        var candidate = customPacks
        if let idx = candidate.firstIndex(where: { $0.id == updated.id }) {
            if candidate[idx] == updated { return true }
            var nextPack = updated
            // Mark locally edited if user modified a theme installed from an online Theme Hub
            // without changing its remote revision metadata.
            if let oldRemote = candidate[idx].remoteSource,
               let newRemote = nextPack.remoteSource,
               oldRemote == newRemote,
               !newRemote.hasLocalEdits {
                nextPack.remoteSource?.hasLocalEdits = true
            }
            candidate[idx] = nextPack
        } else {
            candidate.insert(updated, at: 0)
        }
        if deferDiskWrite {
            customPacks = candidate
            scheduleDeferredPackPersistence()
            return true
        }
        guard persistCustomPacks(candidate) else { return false }
        if pruneOrphans {
            pruneUnreferencedAssets()
        }
        return true
    }

    /// Flushes any coalesced in-memory slider edits to `packs.json` immediately.
    func flushPendingPackPersistence() {
        guard pendingPersistTask != nil else { return }
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        _ = persistCustomPacks(customPacks)
    }

    private func scheduleDeferredPackPersistence() {
        pendingPersistTask?.cancel()
        pendingPersistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.pendingPersistTask = nil
            _ = self.persistCustomPacks(self.customPacks)
        }
    }

    struct ThemePackAssociatedAssetsSummary: Equatable {
        let libraryAssetIDs: Set<UUID>
        let attachmentCount: Int

        var totalCount: Int {
            libraryAssetIDs.count + attachmentCount
        }
    }

    /// Computes removable library assets and exclusive custom companion attachments imported with `pack`.
    func associatedAssetsSummary(
        for pack: ThemePack,
        attachmentProviders: [any ThemeAttachmentProvider]? = nil
    ) -> ThemePackAssociatedAssetsSummary {
        let otherPacks = customPacks.filter { $0.id != pack.id }
        let otherPackNames = Set(otherPacks.map(\.name))
        let otherReferencedFiles = otherPacks.reduce(into: Set<String>()) { $0.formUnion($1.referencedAssetFilenames) }
        let packReferencedFiles = pack.referencedAssetFilenames
        let libraryItems = assetStore.libraryAssets(kind: nil, includeBuiltInSVG: false)

        var matchedIDs = Set<UUID>()
        for asset in libraryItems where !asset.isBuiltIn {
            if asset.sourcePackID == pack.id {
                matchedIDs.insert(asset.id)
            } else if asset.sourcePackID == nil,
                      !pack.name.isEmpty,
                      asset.groupName == pack.name,
                      !otherPackNames.contains(pack.name) {
                matchedIDs.insert(asset.id)
            } else if asset.sourcePackID == nil,
                      asset.groupName == nil,
                      let filename = asset.filename,
                      packReferencedFiles.contains(filename),
                      !otherReferencedFiles.contains(filename) {
                matchedIDs.insert(asset.id)
            }
        }

        let attachmentSnapshot = ThemeAttachmentRegistry.exclusiveCustomAttachmentSnapshot(
            forThemePackID: pack.id,
            packName: pack.name,
            providers: attachmentProviders
        )
        return ThemePackAssociatedAssetsSummary(
            libraryAssetIDs: matchedIDs,
            attachmentCount: attachmentSnapshot.totalCount
        )
    }

    @discardableResult
    func deletePack(
        _ id: String,
        deleteImportedAssets: Bool = false,
        attachmentProviders: [any ThemeAttachmentProvider]? = nil
    ) -> Bool {
        guard let idx = customPacks.firstIndex(where: { $0.id == id }) else { return true }
        var candidate = customPacks
        let removed = candidate.remove(at: idx)
        let summary = deleteImportedAssets
            ? associatedAssetsSummary(for: removed, attachmentProviders: attachmentProviders)
            : nil
        let attachmentSnapshot = deleteImportedAssets
            ? ThemeAttachmentRegistry.exclusiveCustomAttachmentSnapshot(
                forThemePackID: removed.id,
                packName: removed.name,
                providers: attachmentProviders
            )
            : nil

        guard persistCustomPacks(candidate) else { return false }
        if activePackID == id { activePackID = ThemePack.builtInID(for: removed.baseSkin) }
        if readerPackID == id { readerPackID = nil }
        if dayPackID == id { dayPackID = ThemePack.builtInID(for: .pureGlass) }
        if nightPackID == id { nightPackID = ThemePack.builtInID(for: .midnightPrism) }
        let remainingBindings = bookThemeBindings.filter { $0.value != id }
        if remainingBindings.count != bookThemeBindings.count { bookThemeBindings = remainingBindings }
        let remainingGroupBindings = groupThemeBindings.filter { $0.value != id }
        if remainingGroupBindings.count != groupThemeBindings.count { groupThemeBindings = remainingGroupBindings }
        pinnedPackIDs.remove(id)
        ThemeAttachmentRegistry.unbindAll(forThemePackID: id, providers: attachmentProviders)

        if deleteImportedAssets {
            var didMutateAssets = false
            if let ids = summary?.libraryAssetIDs, !ids.isEmpty {
                let removedCount = (try? assetStore.deleteLibraryAssets(
                    ids: ids,
                    referencedByPacks: allReferencedAssetFilenames
                )) ?? 0
                if removedCount > 0 { didMutateAssets = true }
            }
            if let attachmentSnapshot, attachmentSnapshot.totalCount > 0 {
                if ThemeAttachmentRegistry.deleteSnapshot(attachmentSnapshot) > 0 {
                    didMutateAssets = true
                }
            }
            if didMutateAssets {
                bumpAssetLibraryRevision()
            }
        }
        pruneUnreferencedAssets()
        return true
    }

    // MARK: - Asset Garbage Collection

    @discardableResult
    func pruneUnreferencedAssets() -> Int {
        guard repository.canSafelyPruneOrValidate else { return 0 }
        return assetStore.pruneUnreferencedAssets(keeping: allReferencedAssetFilenames)
    }

    func assetStorageBytes() -> Int64 {
        assetStore.totalStorageBytes()
    }

    // MARK: - Share Code, JSON & `.qtheme` Pipeline Delegation

    func exportShareCode(_ pack: ThemePack) throws -> String {
        try ThemePackagePipeline.exportShareCode(pack)
    }

    nonisolated static func extractJSONObjectString(from rawText: String) -> String? {
        ThemePackagePipeline.extractJSONObjectString(from: rawText)
    }

    @discardableResult
    func importShareCode(_ rawText: String) throws -> ThemePack {
        let staged = try ThemePackagePipeline.stageShareCode(rawText)
        return try commitStagedImport(staged, activateGlobal: true)
    }

    func exportPackJSON(_ pack: ThemePack) throws -> Data {
        try ThemePackagePipeline.exportPackJSON(pack)
    }

    @discardableResult
    func importPackJSON(_ data: Data, activateGlobal: Bool = true) throws -> ThemePack {
        let staged = try ThemePackagePipeline.stagePackJSON(data)
        return try commitStagedImport(staged, activateGlobal: activateGlobal)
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
        guard repository.canSafelyPruneOrValidate else {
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
            ThemeAttachmentRegistry.unbindAll(
                forThemePackID: imported.id,
                providers: [resolvedLaunch, resolvedLoading, resolvedAmbient]
            )
            throw persistenceFailure
        }
        if activateGlobal { activePackID = imported.id }
        return result
    }

    @discardableResult
    func importPackArchive(from fileURL: URL, assetStore: ThemeAssetStore? = nil, activateGlobal: Bool = true) throws -> ThemePack {
        try importPackArchiveBundle(from: fileURL, assetStore: assetStore, activateGlobal: activateGlobal).pack
    }

    /// Installs a `.qtheme` archive downloaded from an online Theme Hub, or updates an existing local
    /// theme in-place while preserving its `ThemePack.id` (keeping per-book & day/night bindings intact).
    @discardableResult
    func installOrUpdateRemotePackArchive(
        from fileURL: URL,
        remoteMetadata: ThemeRemoteSourceMetadata,
        replaceExistingPackID: String? = nil,
        assetStore: ThemeAssetStore? = nil,
        activateGlobal: Bool = true
    ) throws -> ThemeArchiveImportResult {
        guard repository.canSafelyPruneOrValidate else {
            throw persistenceFailure
        }
        let store = assetStore ?? self.assetStore
        let resolvedLaunch = LaunchAnimationStore.shared
        let resolvedLoading = LoadingAnimationStore.shared
        let resolvedAmbient = AmbientSoundStore.shared
        let resolvedWidgets = JournalWidgetStore.shared

        let result = try ThemeArchiveService.importArchiveBundle(
            from: fileURL,
            assetStore: store,
            launchStore: resolvedLaunch,
            loadingStore: resolvedLoading,
            ambientStore: resolvedAmbient,
            widgetStore: resolvedWidgets
        )

        var imported = result.pack
        var cleanRemote = remoteMetadata
        cleanRemote.hasLocalEdits = false
        imported.remoteSource = cleanRemote

        if let replaceID = replaceExistingPackID,
           let idx = customPacks.firstIndex(where: { $0.id == replaceID }) {
            // Preserve the existing local ThemePack.id so book bindings, day/night slots, and activePackID never break.
            let preservedID = customPacks[idx].id
            let rebound = ThemePack(
                id: preservedID,
                version: imported.version,
                name: imported.name,
                tagline: imported.tagline,
                isBuiltIn: false,
                baseSkin: imported.baseSkin,
                chrome: imported.chrome,
                readerPaper: imported.readerPaper,
                chapterTitle: imported.chapterTitle,
                commentStyle: imported.commentStyle,
                headerFooter: imported.headerFooter,
                typographyPreset: imported.typographyPreset,
                iconOverrides: imported.iconOverrides,
                chapterTitleCSS: imported.chapterTitleCSS,
                commentBubbleCSS: imported.commentBubbleCSS,
                godCommentCSS: imported.godCommentCSS,
                surfaceTokens: imported.surfaceTokens,
                bookDetail: imported.bookDetail,
                remoteSource: cleanRemote
            )
            var candidate = customPacks
            candidate[idx] = rebound
            guard persistCustomPacks(candidate) else {
                for filename in imported.referencedAssetFilenames { store.deleteImage(named: filename) }
                ThemeAttachmentRegistry.unbindAll(
                    forThemePackID: imported.id,
                    providers: [resolvedLaunch, resolvedLoading, resolvedAmbient]
                )
                throw persistenceFailure
            }
            if imported.id != preservedID {
                if let splashID = resolvedLaunch.boundAnimationID(forThemePackID: imported.id) {
                    resolvedLaunch.bindAnimation(splashID, forThemePackID: preservedID)
                }
                if let loaderID = resolvedLoading.boundAnimationID(forThemePackID: imported.id) {
                    resolvedLoading.bindAnimation(loaderID, forThemePackID: preservedID)
                }
                if let ambientID = resolvedAmbient.boundSoundID(forThemePackID: imported.id) {
                    resolvedAmbient.bindSound(ambientID, forThemePackID: preservedID)
                }
                ThemeAttachmentRegistry.unbindAll(
                    forThemePackID: imported.id,
                    providers: [resolvedLaunch, resolvedLoading, resolvedAmbient]
                )
            }
            pruneUnreferencedAssets()
            if activateGlobal { activePackID = rebound.id }
            return ThemeArchiveImportResult(
                pack: rebound,
                importedSplashName: result.importedSplashName,
                importedLoaderName: result.importedLoaderName,
                importedAmbientName: result.importedAmbientName,
                importedWidgetNames: result.importedWidgetNames,
                importedFontNames: result.importedFontNames,
                importedFonts: result.importedFonts
            )
        } else {
            guard persistCustomPacks([imported] + customPacks) else {
                for filename in imported.referencedAssetFilenames { store.deleteImage(named: filename) }
                ThemeAttachmentRegistry.unbindAll(
                    forThemePackID: imported.id,
                    providers: [resolvedLaunch, resolvedLoading, resolvedAmbient]
                )
                throw persistenceFailure
            }
            if activateGlobal { activePackID = imported.id }
            return ThemeArchiveImportResult(
                pack: imported,
                importedSplashName: result.importedSplashName,
                importedLoaderName: result.importedLoaderName,
                importedAmbientName: result.importedAmbientName,
                importedWidgetNames: result.importedWidgetNames,
                importedFontNames: result.importedFontNames,
                importedFonts: result.importedFonts
            )
        }
    }

    func stageImportShareCode(_ rawText: String) throws -> StagedThemeImport {
        try ThemePackagePipeline.stageShareCode(rawText)
    }

    func stageImportPackJSON(_ data: Data) throws -> StagedThemeImport {
        try ThemePackagePipeline.stagePackJSON(data)
    }

    func stageImportArchiveBundle(
        from fileURL: URL,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard
    ) throws -> StagedThemeImport {
        guard repository.canSafelyPruneOrValidate else {
            throw persistenceFailure
        }
        return try ThemePackagePipeline.stageArchiveBundle(
            from: fileURL,
            assetStore: assetStore,
            existingReferencedAssets: allReferencedAssetFilenames,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            fontDirectory: fontDirectory,
            fontDefaults: fontDefaults
        )
    }

    @discardableResult
    func commitStagedImport(
        _ staged: StagedThemeImport,
        customName: String? = nil,
        activateGlobal: Bool = true,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard
    ) throws -> ThemePack {
        var pack = staged.pack
        if let customName {
            let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { pack.name = trimmed }
        }
        guard persistCustomPacks([pack] + customPacks) else {
            discardStagedImport(
                staged,
                launchStore: launchStore,
                loadingStore: loadingStore,
                ambientStore: ambientStore,
                fontDirectory: fontDirectory,
                fontDefaults: fontDefaults
            )
            throw persistenceFailure
        }
        let resolvedLaunch = launchStore ?? LaunchAnimationStore.shared
        if staged.hasBoundSplash || staged.newlyImportedSplashID != nil || resolvedLaunch.boundAnimationID(forThemePackID: pack.id) != nil {
            resolvedLaunch.isEnabled = true
        }
        if activateGlobal { activePackID = pack.id }
        return pack
    }

    func discardStagedImport(
        _ staged: StagedThemeImport,
        launchStore: LaunchAnimationStore? = nil,
        loadingStore: LoadingAnimationStore? = nil,
        ambientStore: AmbientSoundStore? = nil,
        fontDirectory: URL? = nil,
        fontDefaults: UserDefaults = .standard
    ) {
        let resolvedLaunch = launchStore ?? LaunchAnimationStore.shared
        let resolvedLoading = loadingStore ?? LoadingAnimationStore.shared
        let resolvedAmbient = ambientStore ?? AmbientSoundStore.shared

        let protected = allReferencedAssetFilenames
        for filename in staged.newlyAddedAssets where !protected.contains(filename) {
            assetStore.deleteImage(named: filename)
        }
        ThemeAttachmentRegistry.unbindAll(
            forThemePackID: staged.pack.id,
            providers: [resolvedLaunch, resolvedLoading, resolvedAmbient]
        )
        if let splashID = staged.newlyImportedSplashID {
            resolvedLaunch.deleteCustomItem(id: splashID)
        }
        if let loaderID = staged.newlyImportedLoaderID {
            resolvedLoading.deleteCustomItem(id: loaderID)
        }
        if let ambientID = staged.newlyImportedAmbientID,
           let ambientItem = resolvedAmbient.customItems.first(where: { $0.id == ambientID }) {
            resolvedAmbient.deleteCustomSound(ambientItem)
        }
        let referencedFontPSNames = Set(allPacks.compactMap { $0.typographyPreset?.customFontPostScriptName })
        for font in staged.newlyImportedFonts where !referencedFontPSNames.contains(font.postScriptName) {
            CustomFontManager.deleteFont(font, directory: fontDirectory, defaults: fontDefaults)
        }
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
        ThemePackagePipeline.buildExportBundle(
            for: pack,
            includeBoundSplash: includeBoundSplash,
            overrideSplashItem: overrideSplashItem,
            includeBoundLoader: includeBoundLoader,
            overrideLoaderItem: overrideLoaderItem,
            includeBoundAmbient: includeBoundAmbient,
            widgets: widgets,
            fontURLs: fontURLs,
            launchStore: launchStore,
            loadingStore: loadingStore,
            ambientStore: ambientStore,
            widgetStore: widgetStore
        )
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

    // MARK: - Compiled Theme Snapshot & Palette Resolution

    /// Returns an immutable precompiled snapshot (Light + Dark palettes, card surface styles, and reader CSS) for `pack`.
    /// Uses a 64-entry single-key LRU eviction policy (never wipes the whole cache) so libraries with 20–60+ themes never thrash.
    func compiledSnapshot(for pack: ThemePack) -> CompiledThemeSnapshot {
        if let cached = compiledSnapshotCache[pack.id], cached.pack == pack {
            if compiledSnapshotLRU.last != pack.id {
                compiledSnapshotLRU.removeAll(where: { $0 == pack.id })
                compiledSnapshotLRU.append(pack.id)
            }
            return cached
        }
        let snapshot = CompiledThemeSnapshot(pack: pack)
        if compiledSnapshotCache[pack.id] == nil, compiledSnapshotCache.count >= 64,
           let oldestKey = compiledSnapshotLRU.first {
            compiledSnapshotLRU.removeFirst()
            compiledSnapshotCache.removeValue(forKey: oldestKey)
        }
        compiledSnapshotCache[pack.id] = snapshot
        compiledSnapshotLRU.removeAll(where: { $0 == pack.id })
        compiledSnapshotLRU.append(pack.id)
        return snapshot
    }

    func resolvedPalette(colorScheme: ColorScheme, forTabKey tabKey: String? = nil) -> AppSkinPalette {
        let route = cachedGlobalRoute(for: colorScheme)
        ThemeDisplayFontBridge.set(route.pack.chrome.titleFontStyle)
        let basePalette = route.snapshot.appearance(for: colorScheme).palette
        guard let tabKey,
              let tabOverride = route.pack.chrome.tabWallpaperOverrides[tabKey],
              (tabOverride.hasAnyImage || tabOverride.blur != nil || tabOverride.overlayOpacity != nil) else {
            return basePalette
        }
        return AppSkinPalette.palette(for: route.pack, colorScheme: colorScheme, tabKey: tabKey)
    }

    func resolvedReaderPalette(colorScheme: ColorScheme) -> AppSkinPalette {
        cachedReaderRoute(for: colorScheme).snapshot.appearance(for: colorScheme).palette
    }

    func resolvedReaderCSS(colorScheme: ColorScheme) -> ResolvedReaderCSS {
        cachedReaderRoute(for: colorScheme).snapshot.appearance(for: colorScheme).readerCSS
    }

    // MARK: - Repository Sync & Validation

    var persistenceFailure: NSError {
        repository.persistenceFailure
    }

    private func syncRepositoryState() {
        storageWarning = repository.storageWarning
        storageError = repository.storageError
        recoveryBackupURL = repository.recoveryBackupURL
    }

    private func persistCustomPacks(_ candidate: [ThemePack]) -> Bool {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        let ok = repository.saveCustomPacks(candidate)
        syncRepositoryState()
        if ok {
            customPacks = candidate
        }
        return ok
    }

    private func validatePackReferences() {
        guard repository.canSafelyPruneOrValidate else { return }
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
        if cleanedBindings.count != bookThemeBindings.count { bookThemeBindings = cleanedBindings }
        let cleanedGroups = groupThemeBindings.filter { validIDs.contains($0.value) }
        if cleanedGroups.count != groupThemeBindings.count { groupThemeBindings = cleanedGroups }
        let cleanedPins = pinnedPackIDs.intersection(validIDs)
        if cleanedPins.count != pinnedPackIDs.count { pinnedPackIDs = cleanedPins }
    }

    /// Publishes the active theme's light/dark canvas, ink, and accent hexes into the App Group
    /// so Home Screen & Lock Screen widgets match the user's current theme automatically.
    func syncWidgetThemePalette() {
        let light = resolvedPalette(colorScheme: .light)
        let dark = resolvedPalette(colorScheme: .dark)
        let snapshot = WidgetThemePaletteSnapshot(
            lightCanvasHex: Self.hexRGB(from: light.canvasTop),
            darkCanvasHex: Self.hexRGB(from: dark.canvasTop),
            lightInkPrimaryHex: Self.hexRGB(from: light.inkPrimary),
            darkInkPrimaryHex: Self.hexRGB(from: dark.inkPrimary),
            lightInkMutedHex: Self.hexRGB(from: light.inkMuted),
            darkInkMutedHex: Self.hexRGB(from: dark.inkMuted),
            lightAccentHex: Self.hexRGB(from: light.accent),
            darkAccentHex: Self.hexRGB(from: dark.accent)
        )
        Task.detached(priority: .utility) {
            WidgetThemePaletteStore.save(snapshot)
        }
    }

    private static func hexRGB(from color: Color) -> String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(
            format: "#%02X%02X%02X",
            Int((min(max(r, 0), 1) * 255).rounded()),
            Int((min(max(g, 0), 1) * 255).rounded()),
            Int((min(max(b, 0), 1) * 255).rounded())
        )
    }
}
