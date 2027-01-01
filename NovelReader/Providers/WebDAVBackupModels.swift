import Foundation
import Observation
import SwiftData
import UIKit

struct WebDAVConfigSnapshot: Sendable {
    let serverURL: String
    let username: String
    let password: String
    let remoteFolder: String
    var credentialFailure: CredentialFailure? = nil
    var skipConditionalWriteHeaders: Bool = false
}

struct WebDAVBackupScope: Codable, Sendable, Equatable {
    var booksAndProgress: Bool = true
    var sourcesAndRules: Bool = true
    var notesAndStudy: Bool = true
    var readerPreferences: Bool = true
    var customTemplates: Bool = true
    var themes: Bool = true
    var localBooks: Bool = true

    static let all = WebDAVBackupScope()
    static let totalCount = 7

    var enabledCount: Int {
        [booksAndProgress, sourcesAndRules, notesAndStudy, readerPreferences, customTemplates, themes, localBooks]
            .filter { $0 }.count
    }

    var isEmpty: Bool { enabledCount == 0 }

    /// Whether every JSON snapshot category is selected (excludes binary `localBooks` ZIPs).
    var isFullSnapshot: Bool {
        booksAndProgress && sourcesAndRules && notesAndStudy && readerPreferences && customTemplates && themes
    }

    /// Lightweight scope for 30s background silent sync: keeps user's JSON selections
    /// while skipping heavy local book archives and themes (which require asset syncing).
    var forSilentAutoSync: WebDAVBackupScope {
        var copy = self
        copy.localBooks = false
        copy.themes = false
        return copy
    }
}

struct WebDAVSyncProgress: Sendable, Equatable {
    enum Phase: String, Sendable {
        case queuing = "准备同步队列"
        case snapshotting = "打包核心数据"
        case uploadingSnapshot = "上传核心数据"
        case syncingThemes = "同步主题素材"
        case syncingLocalBooks = "同步本地书籍"
        case downloadingSnapshot = "下载云端备份"
        case restoringThemes = "恢复主题素材"
        case restoringLocalBooks = "恢复本地书籍"
        case mergingData = "合并书架与进度"
    }

    var phase: Phase
    var currentItem: String
    var overallFraction: Double
    var stageCompleted: Int = 0
    var stageTotal: Int = 0
    var completedStages: [String] = []
    var hasWarnings: Bool = false
}

@Observable
@MainActor
final class WebDAVConfigStore {
    static let shared = WebDAVConfigStore()

    private enum Keys {
        static let serverURL = "webdav.serverURL"
        static let username = "webdav.username"
        static let remoteFolder = "webdav.remoteFolder"
        static let lastBackupDate = "webdav.lastBackupDate"
        static let autoSyncEnabled = "webdav.autoSyncEnabled"
        static let backupBooksAndProgress = "webdav.backupBooksAndProgress"
        static let backupSourcesAndRules = "webdav.backupSourcesAndRules"
        static let backupNotesAndStudy = "webdav.backupNotesAndStudy"
        static let backupReaderPreferences = "webdav.backupReaderPreferences"
        static let backupCustomTemplates = "webdav.backupCustomTemplates"
        static let backupLocalBooks = "webdav.backupLocalBooks"
        static let backupThemes = "webdav.backupThemes"
        static let compatSkipETagLock = "webdav.compatSkipETagLock"
        static let passwordAccount = "webdav.appPassword"
    }

    private let defaults: UserDefaults
    private let credentials: CredentialVault

    var serverURL: String {
        didSet { defaults.set(serverURL, forKey: Keys.serverURL) }
    }
    var username: String {
        didSet { defaults.set(username, forKey: Keys.username) }
    }
    var password: String {
        get { credentials.value(account: Keys.passwordAccount) }
        set { credentials.set(newValue, account: Keys.passwordAccount) }
    }
    var credentialState: CredentialState { credentials.state(account: Keys.passwordAccount) }
    func retryCredential() { credentials.retry(account: Keys.passwordAccount) }
    func flushCredentials() { credentials.flush(account: Keys.passwordAccount) }
    var remoteFolder: String {
        didSet { defaults.set(remoteFolder, forKey: Keys.remoteFolder) }
    }
    var autoSyncEnabled: Bool {
        didSet { defaults.set(autoSyncEnabled, forKey: Keys.autoSyncEnabled) }
    }
    var backupBooksAndProgress: Bool {
        didSet { defaults.set(backupBooksAndProgress, forKey: Keys.backupBooksAndProgress) }
    }
    var backupSourcesAndRules: Bool {
        didSet { defaults.set(backupSourcesAndRules, forKey: Keys.backupSourcesAndRules) }
    }
    var backupNotesAndStudy: Bool {
        didSet { defaults.set(backupNotesAndStudy, forKey: Keys.backupNotesAndStudy) }
    }
    var backupReaderPreferences: Bool {
        didSet { defaults.set(backupReaderPreferences, forKey: Keys.backupReaderPreferences) }
    }
    var backupCustomTemplates: Bool {
        didSet { defaults.set(backupCustomTemplates, forKey: Keys.backupCustomTemplates) }
    }
    var backupLocalBooks: Bool {
        didSet { defaults.set(backupLocalBooks, forKey: Keys.backupLocalBooks) }
    }
    var backupThemes: Bool {
        didSet { defaults.set(backupThemes, forKey: Keys.backupThemes) }
    }

    var backupScope: WebDAVBackupScope {
        WebDAVBackupScope(
            booksAndProgress: backupBooksAndProgress,
            sourcesAndRules: backupSourcesAndRules,
            notesAndStudy: backupNotesAndStudy,
            readerPreferences: backupReaderPreferences,
            customTemplates: backupCustomTemplates,
            themes: backupThemes,
            localBooks: backupLocalBooks
        )
    }

    func setAllBackupScopes(_ enabled: Bool) {
        backupBooksAndProgress = enabled
        backupSourcesAndRules = enabled
        backupNotesAndStudy = enabled
        backupReaderPreferences = enabled
        backupCustomTemplates = enabled
        backupThemes = enabled
        backupLocalBooks = enabled
    }
    /// Skips If-Match / If-None-Match headers for WebDAV gateways (Alist / OpenList / cloud-drive proxies)
    /// that return HTTP 412 even on fresh PUTs.
    var compatSkipETagLock: Bool {
        didSet { defaults.set(compatSkipETagLock, forKey: Keys.compatSkipETagLock) }
    }
    var lastAutoSyncStatus: String = ""
    var lastBackupDate: Date? {
        didSet {
            if let d = lastBackupDate {
                defaults.set(d.timeIntervalSince1970, forKey: Keys.lastBackupDate)
            } else {
                defaults.removeObject(forKey: Keys.lastBackupDate)
            }
        }
    }

    var isCredentialsReady: Bool {
        !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    init(defaults: UserDefaults = .standard, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.credentials = credentials
        self.serverURL = defaults.string(forKey: Keys.serverURL) ?? "https://dav.jianguoyun.com/dav/"
        self.username = defaults.string(forKey: Keys.username) ?? ""
        let folder = defaults.string(forKey: Keys.remoteFolder) ?? "NovelReader"
        self.remoteFolder = folder.isEmpty ? "NovelReader" : folder
        self.autoSyncEnabled = defaults.object(forKey: Keys.autoSyncEnabled) as? Bool ?? false
        self.backupBooksAndProgress = defaults.object(forKey: Keys.backupBooksAndProgress) as? Bool ?? true
        self.backupSourcesAndRules = defaults.object(forKey: Keys.backupSourcesAndRules) as? Bool ?? true
        self.backupNotesAndStudy = defaults.object(forKey: Keys.backupNotesAndStudy) as? Bool ?? true
        self.backupReaderPreferences = defaults.object(forKey: Keys.backupReaderPreferences) as? Bool ?? true
        self.backupCustomTemplates = defaults.object(forKey: Keys.backupCustomTemplates) as? Bool ?? true
        self.backupLocalBooks = defaults.object(forKey: Keys.backupLocalBooks) as? Bool ?? true
        self.backupThemes = defaults.object(forKey: Keys.backupThemes) as? Bool ?? true
        self.compatSkipETagLock = defaults.object(forKey: Keys.compatSkipETagLock) as? Bool ?? false
        let ts = defaults.double(forKey: Keys.lastBackupDate)
        self.lastBackupDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    var snapshot: WebDAVConfigSnapshot {
        WebDAVConfigSnapshot(
            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            remoteFolder: remoteFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
            credentialFailure: credentialState.readFailure,
            skipConditionalWriteHeaders: compatSkipETagLock
        )
    }
}

/// Throttled background WebDAV auto-sync coordinator triggered on reader exit / app background.
@MainActor
final class WebDAVAutoSyncCoordinator {
    static let shared = WebDAVAutoSyncCoordinator()

    private var lastAttemptDate: Date = .distantPast
    private var lastForegroundSyncDate: Date = .distantPast
    private var activeTask: Task<Void, Never>?
    let minimumCooldownSeconds: TimeInterval = 30
    let foregroundResumeCooldownSeconds: TimeInterval = 60

    private init() {}

    /// Triggered when the app returns to foreground; intentionally does NOT pull cloud over local.
    func scheduleForegroundResumeSync(modelContext: ModelContext, force: Bool = false) {
        // Cloud restore is now explicit only; automatic sync is incremental local -> cloud on background.
    }

    func scheduleSilentSync(modelContext: ModelContext, trigger: String, force: Bool = false) {
        let store = WebDAVConfigStore.shared
        let silentScope = store.backupScope.forSilentAutoSync
        guard store.autoSyncEnabled, store.isCredentialsReady, !silentScope.isEmpty else { return }
        if !force && Date().timeIntervalSince(lastAttemptDate) < minimumCooldownSeconds {
            return
        }
        guard activeTask == nil else { return }

        lastAttemptDate = .now
        let snapshot = store.snapshot

        activeTask = Task { [weak self] in
            var bgTaskID: UIBackgroundTaskIdentifier = .invalid
            bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "WebDAVAutoSync") {
                self?.activeTask?.cancel()
                if bgTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTaskID)
                    bgTaskID = .invalid
                }
            }
            defer {
                self?.activeTask = nil
                if bgTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTaskID)
                    bgTaskID = .invalid
                }
            }
            let service = WebDAVSyncService(config: snapshot)
            do {
                // Background tasks only get ~30s on iOS: incremental local-overwrites-cloud JSON snapshot only.
                _ = try await service.uploadCurrentSnapshot(
                    from: modelContext,
                    scope: silentScope,
                    syncThemeAssets: false,
                    syncLocalBooks: false,
                    forceOverwrite: true,
                    incremental: true,
                    isSilentAutoSync: true
                )
                store.lastBackupDate = .now
                store.lastAutoSyncStatus = "自动增量备份成功（\(trigger)）"
                AppDiagnosticLog.shared.info(.sync, store.lastAutoSyncStatus)
            } catch is CancellationError {
                store.lastAutoSyncStatus = "自动备份已超时取消（\(trigger)）"
            } catch {
                store.lastAutoSyncStatus = "自动备份失败（\(trigger)）：\(error.localizedDescription)"
                AppDiagnosticLog.shared.error(.sync, store.lastAutoSyncStatus)
            }
        }
    }
}

// MARK: - Portable Backup Schema

struct NovelReaderBackupPayload: Codable, Sendable {
    static let currentSchemaVersion = 4
    let schemaVersion: Int
    let exportedAt: Date
    let books: [BookBackupDTO]
    let bookSources: [BookSourceBackupDTO]
    let replaceRules: [ReplaceRuleBackupDTO]
    let themes: ThemeBackupDTO?
    let notes: [ReaderNoteBackupDTO]
    let readingSessions: [ReadingSessionBackupDTO]
    let pendingTXTRecoveries: [PendingTXTRecoveryPayload]
    let preferences: AppPreferencesBackupDTO?
    var extendedData: ExtendedUserBackupDTO? = nil

    init(
        schemaVersion: Int,
        exportedAt: Date,
        books: [BookBackupDTO],
        bookSources: [BookSourceBackupDTO],
        replaceRules: [ReplaceRuleBackupDTO],
        themes: ThemeBackupDTO? = nil,
        notes: [ReaderNoteBackupDTO] = [],
        readingSessions: [ReadingSessionBackupDTO] = [],
        pendingTXTRecoveries: [PendingTXTRecoveryPayload] = [],
        preferences: AppPreferencesBackupDTO? = nil,
        extendedData: ExtendedUserBackupDTO? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.books = books
        self.bookSources = bookSources
        self.replaceRules = replaceRules
        self.themes = themes
        self.notes = notes
        self.readingSessions = readingSessions
        self.pendingTXTRecoveries = pendingTXTRecoveries
        self.preferences = preferences
        self.extendedData = extendedData
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        exportedAt = try c.decode(Date.self, forKey: .exportedAt)
        books = try c.decodeIfPresent([BookBackupDTO].self, forKey: .books) ?? []
        bookSources = try c.decodeIfPresent([BookSourceBackupDTO].self, forKey: .bookSources) ?? []
        replaceRules = try c.decodeIfPresent([ReplaceRuleBackupDTO].self, forKey: .replaceRules) ?? []
        themes = try c.decodeIfPresent(ThemeBackupDTO.self, forKey: .themes)
        notes = try c.decodeIfPresent([ReaderNoteBackupDTO].self, forKey: .notes) ?? []
        readingSessions = try c.decodeIfPresent([ReadingSessionBackupDTO].self, forKey: .readingSessions) ?? []
        pendingTXTRecoveries = try c.decodeIfPresent([PendingTXTRecoveryPayload].self, forKey: .pendingTXTRecoveries) ?? []
        preferences = try c.decodeIfPresent(AppPreferencesBackupDTO.self, forKey: .preferences)
        extendedData = try c.decodeIfPresent(ExtendedUserBackupDTO.self, forKey: .extendedData)
        try validateVersion()
    }

    func validateVersion() throws {
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw BookProviderError.parseError("不支持备份版本 \(schemaVersion)，请更新应用后再恢复或同步")
        }
    }

    /// Preserves remote categories that were unchecked in a narrowed `scope` backup so shrinking backup scope
    /// never silently erases previously backed-up notes, bookshelf items, sources, themes, or preferences.
    func preservingUnselectedCategories(
        from remote: NovelReaderBackupPayload,
        scope: WebDAVBackupScope
    ) -> NovelReaderBackupPayload {
        let mergedBooks: [BookBackupDTO]
        if scope.booksAndProgress {
            mergedBooks = books
        } else if scope.localBooks && !books.isEmpty {
            let localByID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
            var combined = remote.books.map { localByID[$0.id] ?? $0 }
            let existingIDs = Set(combined.map(\.id))
            for item in books where !existingIDs.contains(item.id) {
                combined.append(item)
            }
            mergedBooks = combined
        } else {
            mergedBooks = remote.books
        }

        let mergedExtended: ExtendedUserBackupDTO?
        if let localExt = extendedData, let remoteExt = remote.extendedData {
            mergedExtended = ExtendedUserBackupDTO(
                readerSettings: scope.readerPreferences ? localExt.readerSettings : remoteExt.readerSettings,
                contextualTypesetting: scope.readerPreferences ? localExt.contextualTypesetting : remoteExt.contextualTypesetting,
                webNovelSmartFormat: scope.readerPreferences ? localExt.webNovelSmartFormat : remoteExt.webNovelSmartFormat,
                highlightRules: scope.sourcesAndRules ? localExt.highlightRules : remoteExt.highlightRules,
                bookDetailTemplates: scope.customTemplates ? localExt.bookDetailTemplates : remoteExt.bookDetailTemplates,
                monthlyReportTemplates: scope.customTemplates ? localExt.monthlyReportTemplates : remoteExt.monthlyReportTemplates,
                monthlyReportPreferences: scope.customTemplates ? localExt.monthlyReportPreferences : remoteExt.monthlyReportPreferences,
                sourceSubscriptions: scope.sourcesAndRules ? localExt.sourceSubscriptions : remoteExt.sourceSubscriptions,
                tasteProfile: scope.sourcesAndRules ? localExt.tasteProfile : remoteExt.tasteProfile,
                bookCollections: scope.booksAndProgress ? localExt.bookCollections : remoteExt.bookCollections,
                crossMediaLinks: scope.booksAndProgress ? localExt.crossMediaLinks : remoteExt.crossMediaLinks,
                privateBookIDs: scope.booksAndProgress ? localExt.privateBookIDs : remoteExt.privateBookIDs,
                vocabularyEntries: scope.notesAndStudy ? localExt.vocabularyEntries : remoteExt.vocabularyEntries,
                characterEntries: scope.notesAndStudy ? localExt.characterEntries : remoteExt.characterEntries,
                foreshadowingClues: scope.notesAndStudy ? localExt.foreshadowingClues : remoteExt.foreshadowingClues,
                worldbuildingEntries: scope.notesAndStudy ? localExt.worldbuildingEntries : remoteExt.worldbuildingEntries,
                chapterStudyNotesData: scope.notesAndStudy ? localExt.chapterStudyNotesData : remoteExt.chapterStudyNotesData,
                chapterDwellHeatData: scope.notesAndStudy ? localExt.chapterDwellHeatData : remoteExt.chapterDwellHeatData,
                bookReviewMeta: scope.notesAndStudy ? localExt.bookReviewMeta : remoteExt.bookReviewMeta,
                sceneAutomation: scope.readerPreferences ? localExt.sceneAutomation : remoteExt.sceneAutomation,
                themeAutoRulesEnabled: scope.readerPreferences ? localExt.themeAutoRulesEnabled : remoteExt.themeAutoRulesEnabled,
                themeAutoRules: scope.readerPreferences ? localExt.themeAutoRules : remoteExt.themeAutoRules,
                aiCompanionMemories: scope.notesAndStudy ? localExt.aiCompanionMemories : remoteExt.aiCompanionMemories,
                characterAvatarsBase64: scope.notesAndStudy ? localExt.characterAvatarsBase64 : remoteExt.characterAvatarsBase64,
                characterAvatarGlobalStyleRaw: scope.notesAndStudy ? localExt.characterAvatarGlobalStyleRaw : remoteExt.characterAvatarGlobalStyleRaw,
                characterAvatarBookStyles: scope.notesAndStudy ? localExt.characterAvatarBookStyles : remoteExt.characterAvatarBookStyles,
                aiMascotBackup: scope.readerPreferences ? localExt.aiMascotBackup : remoteExt.aiMascotBackup,
                ttsExtended: scope.readerPreferences ? localExt.ttsExtended : remoteExt.ttsExtended,
                themeStoreSources: scope.themes ? localExt.themeStoreSources : remoteExt.themeStoreSources
            )
        } else {
            mergedExtended = extendedData ?? remote.extendedData
        }

        return NovelReaderBackupPayload(
            schemaVersion: max(schemaVersion, remote.schemaVersion),
            exportedAt: exportedAt,
            books: mergedBooks,
            bookSources: scope.sourcesAndRules ? bookSources : remote.bookSources,
            replaceRules: scope.sourcesAndRules ? replaceRules : remote.replaceRules,
            themes: scope.themes ? themes : remote.themes,
            notes: scope.notesAndStudy ? notes : remote.notes,
            readingSessions: scope.notesAndStudy ? readingSessions : remote.readingSessions,
            pendingTXTRecoveries: scope.booksAndProgress ? pendingTXTRecoveries : remote.pendingTXTRecoveries,
            preferences: scope.readerPreferences ? preferences : remote.preferences,
            extendedData: mergedExtended
        )
    }
}

struct ReaderNoteBackupDTO: Codable, Sendable, Equatable {
    let id: UUID
    let bookID: UUID
    let chapterIndex: Int
    let paragraphIndex: Int
    let paragraphExcerpt: String
    let content: String
    let highlightColorHex: String
    let bookTitle: String
    let chapterTitle: String
    let createdAt: Date
}

struct ReadingSessionBackupDTO: Codable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let dayKey: String
    let durationSeconds: Int
    let recordedAt: Date
    var activityKindRaw: String? = nil
    var startedAt: Date? = nil
}

struct ThemeBackupDTO: Codable, Sendable {
    let customPacks: [ThemePack]
    let activePackID: String?
    var readerPackID: String? = nil
    let bookThemeBindings: [String: String]?
    /// Referenced custom wallpaper & icon files encoded as base64 (capped for fast JSON sync).
    let assetsBase64: [String: String]?
}

struct EyeCareBackupDTO: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var scopeRaw: String
    var colorTemperature: Double
    var tintIntensity: Double
    var eInkEnabled: Bool
    var eInkContrast: Double
    var eInkHighContrastPaper: Bool
    var eInkAutoFlashTransition: Bool
}

struct AnimationBindingsBackupDTO: Codable, Sendable, Equatable {
    var launchEnabled: Bool
    var launchActiveID: String
    var launchThemeBindings: [String: String]
    var loadingActiveID: String
    var loadingIndicatorSizeRaw: String
    var loadingCustomText: String
    var loadingThemeBindings: [String: String]
}

struct AppPreferencesBackupDTO: Codable, Sendable, Equatable {
    var chapterPreloadCount: Int?
    var tabBarFourPlusOneEnabled: Bool?
    var hiddenOptionalTabs: [String]? = nil
    var eyeCare: EyeCareBackupDTO?
    var animationBindings: AnimationBindingsBackupDTO?
    var journalBoardEntries: [JournalBoardEntry]?
    var customJournalWidgets: [JournalWidgetDefinition]?
}

struct BookBackupDTO: Codable, Sendable {
    let id: UUID
    let title: String
    let author: String
    let intro: String
    let sourceTypeRaw: String
    let sourceIdentifier: String
    let bookURL: String
    let tocURL: String
    let coverRemoteURL: String?
    let currentChapterIndex: Int
    let currentCharOffset: Int
    var audioResumeSeconds: Int? = nil
    var audioProgressVersion: Int? = nil
    let totalChapters: Int
    var isPinned: Bool
    var shelfGroup: String
    let lastReadAt: Date
    var bookmarks: [BookmarkBackupDTO]
    var txtChapterConfiguration: TXTChapterConfiguration? = nil
    var txtDirectoryIdentity: TXTDirectoryIdentity? = nil
    var coverLocalPath: String? = nil
    var localChapters: [ChapterBackupDTO]? = nil
    var readingStatusRaw: String? = nil
    var fattenTargetChapters: Int? = nil

    var restoredAudioResumeSeconds: Int {
        if let audioResumeSeconds { return audioResumeSeconds }
        guard audioProgressVersion == nil,
              BookSourceType(rawValue: sourceTypeRaw)?.isAudio == true else { return 0 }
        return max(0, currentCharOffset)
    }
}

struct BookmarkBackupDTO: Codable, Sendable, Equatable {
    var id: UUID? = nil
    let chapterIndex: Int
    let chapterTitle: String
    let charOffset: Int
    let excerpt: String
    let note: String
    let createdAt: Date
    var positionKindRaw: String? = nil
}

struct ChapterBackupDTO: Codable, Sendable, Equatable {
    let index: Int
    let title: String
    let url: String
    let byteOffset: Int64
    let byteLength: Int
}

struct BookSourceBackupDTO: Codable, Sendable {
    let sourceURL: String
    let name: String
    let groupName: String
    let enabled: Bool
    let rawJSON: String
}

struct ReplaceRuleBackupDTO: Codable, Sendable, Equatable {
    let name: String
    let pattern: String
    let replacement: String
    let isRegex: Bool
    let isEnabled: Bool
    let scope: String
}

struct WebDAVRestoreSummary: Sendable {
    let booksUpdated: Int
    let booksAdded: Int
    let bookmarksAdded: Int
    let sourcesMerged: Int
    let sourcesSkipped: Int
    let rulesMerged: Int
    let themesMerged: Int
    let notesAdded: Int
    let sessionsAdded: Int
    let localBooksRequiringImport: [String]
    let pendingTXTRecoveries: Int
    var localBooksRestored: Int = 0
}

/// The remote version this device has actually uploaded or restored, not merely observed.
enum WebDAVRemoteVersion: Codable, Equatable, Sendable {
    case etag(String)
    case lastModified(String)

    static func from(_ response: HTTPURLResponse) -> Self? {
        if let tag = response.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespaces),
           tag.hasPrefix("\""), tag.hasSuffix("\""), tag.count >= 2,
           !tag.dropFirst().dropLast().contains("\"") {
            return .etag(tag)
        }
        // HTTP date validators are usable only when the response establishes that they
        // are old enough to be strong (RFC 9110 §8.8.2.2). Fail closed otherwise.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let modified = response.value(forHTTPHeaderField: "Last-Modified"),
           let date = response.value(forHTTPHeaderField: "Date"),
           let modifiedDate = formatter.date(from: modified), let responseDate = formatter.date(from: date),
           responseDate.timeIntervalSince(modifiedDate) >= 60 {
            return .lastModified(modified)
        }
        return nil
    }

    func apply(to request: inout URLRequest) {
        switch self {
        case .etag(let value): request.setValue(value, forHTTPHeaderField: "If-Match")
        case .lastModified(let value): request.setValue(value, forHTTPHeaderField: "If-Unmodified-Since")
        }
    }
}

actor WebDAVVersionStore {
    static let shared = WebDAVVersionStore()
    private let defaults: UserDefaults

    init(suiteName: String? = nil) {
        self.defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func version(for scope: String) -> WebDAVRemoteVersion? {
        guard let data = defaults.data(forKey: key(scope)) else { return nil }
        return try? JSONDecoder().decode(WebDAVRemoteVersion.self, from: data)
    }

    /// A late completion may not roll back a newer locally accepted remote version.
    func replace(_ value: WebDAVRemoteVersion?, for scope: String, expected: WebDAVRemoteVersion?) {
        guard version(for: scope) == expected else { return }
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key(scope))
        } else {
            defaults.removeObject(forKey: key(scope))
        }
    }

    func snapshotHash(for scope: String) -> String? {
        defaults.string(forKey: snapshotHashKey(scope))
    }

    func setSnapshotHash(_ hash: String?, for scope: String) {
        if let hash {
            defaults.set(hash, forKey: snapshotHashKey(scope))
        } else {
            defaults.removeObject(forKey: snapshotHashKey(scope))
        }
    }

    func fileFingerprints(bucket: String, for scope: String) -> [String: String] {
        defaults.dictionary(forKey: fingerprintsKey(bucket: bucket, scope: scope)) as? [String: String] ?? [:]
    }

    func setFileFingerprint(_ fingerprint: String, for itemName: String, bucket: String, scope: String) {
        var map = fileFingerprints(bucket: bucket, for: scope)
        map[itemName] = fingerprint
        defaults.set(map, forKey: fingerprintsKey(bucket: bucket, scope: scope))
    }

    private func key(_ scope: String) -> String {
        "webdav.remoteBase." + Data(scope.utf8).base64EncodedString()
    }

    private func snapshotHashKey(_ scope: String) -> String {
        "webdav.snapshotHash." + Data(scope.utf8).base64EncodedString()
    }

    private func fingerprintsKey(bucket: String, scope: String) -> String {
        "webdav.fingerprints.\(bucket)." + Data(scope.utf8).base64EncodedString()
    }
}

// MARK: - Serial Operation Ownership

/// 同一端点 + 账号的上传与恢复共用一把可等待的串行锁，
/// 保证快照一定在恢复结果之后生成，且不会有两方同时改写版本基线。
actor WebDAVOperationGate {
    static let shared = WebDAVOperationGate()

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var active: Set<String> = []
    private var pending: [String: [Waiter]] = [:]

    func acquire(_ key: String) async throws {
        try Task.checkCancellation()
        if !active.contains(key) {
            active.insert(key)
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                if !active.contains(key) {
                    active.insert(key)
                    cont.resume()
                    return
                }
                pending[key, default: []].append(Waiter(id: waiterID, continuation: cont))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID, for: key) }
        }
    }

    private func cancelWaiter(id: UUID, for key: String) {
        guard var queue = pending[key],
              let idx = queue.firstIndex(where: { $0.id == id }) else {
            return
        }
        let removed = queue.remove(at: idx)
        pending[key] = queue.isEmpty ? nil : queue
        removed.continuation.resume(throwing: CancellationError())
    }

    func release(_ key: String) {
        guard var queue = pending[key], !queue.isEmpty else {
            active.remove(key)
            return
        }
        let next = queue.removeFirst()
        pending[key] = queue.isEmpty ? nil : queue
        next.continuation.resume()
    }
}
