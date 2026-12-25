import CryptoKit
import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

extension UTType {
    static let guanyeBackup = UTType(exportedAs: "com.novelreader.guanyebackup", conformingTo: .archive)
}

/// Streams an existing `.guanyebackup` archive on disk directly to iOS Files app via `.fileExporter`
/// without loading multi-megabyte archives into RAM.
struct LocalBackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.guanyeBackup, .zip, .data] }

    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    init(configuration: ReadConfiguration) throws {
        throw LocalBackupError.invalidArchive("仅支持导出备份文件")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: fileURL, options: .immediate)
    }
}

// MARK: - Snapshot Models

struct BackupSnapshotManifest: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 2

    let schemaVersion: Int
    let deviceName: String
    let createdAt: Date
    let label: String
    let isEncrypted: Bool
    let moduleCounts: [String: Int]
    let sha256Checksums: [String: String]
    var includedScope: WebDAVBackupScope? = nil
}

struct BackupBookProgressRecord: Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let author: String
    let currentChapterIndex: Int
    let currentCharOffset: Int
    let audioResumeSeconds: Int
    let readingStatusRaw: String
    let shelfGroup: String
    let isPinned: Bool
    let fattenTargetChapters: Int?
    let lastReadAt: Date
}

struct BackupBookmarkRecord: Codable, Sendable, Equatable {
    let id: UUID
    let bookID: UUID
    let chapterIndex: Int
    let chapterTitle: String
    let charOffset: Int
    let excerpt: String
    let note: String
    let createdAt: Date
}

struct BackupReplaceRuleRecord: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let pattern: String
    let replacement: String
    let isRegex: Bool
    let isEnabled: Bool
    let scope: String
}

struct BackupBooksProgressPayload: Codable, Sendable, Equatable {
    let books: [BackupBookProgressRecord]
    let bookmarks: [BackupBookmarkRecord]
    let reviewMeta: [String: BookReviewMeta]
}

struct BackupReaderSettingsPayload: Codable, Sendable, Equatable {
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let verticalWritingEnabled: Bool
    let verticalWritingStandardTapDirection: Bool
    let chapterPreloadCount: Int
    let shelfLayoutModeRaw: String
}

struct BackupThemeIndexEntry: Codable, Sendable, Equatable {
    let id: String
    let name: String
    let baseSkinRaw: String
}

struct LocalBackupFileInfo: Identifiable, Sendable, Equatable {
    let id: String
    let url: URL
    let fileName: String
    let fileSizeBytes: Int64
    let createdAt: Date
    let isEncrypted: Bool
}

struct BackupRestoreDiffPreview: Sendable, Equatable {
    let fileURL: URL
    let manifest: BackupSnapshotManifest
    let booksToRestore: Int
    let bookmarksToRestore: Int
    let templatesToRestore: Int
    let replaceRulesToRestore: Int
    let highlightRulesToRestore: Int
    var bookSourcesToRestore: Int = 0
    var notesToRestore: Int = 0
    var readingSessionsToRestore: Int = 0
    var themesToRestore: Int = 0
    var localBooksToRestore: Int = 0
    var hasFullPayload: Bool = false

    var summaryText: String {
        var parts: [String] = []
        if booksToRestore > 0 || !hasFullPayload { parts.append("\(booksToRestore) 本书进度") }
        if bookmarksToRestore > 0 { parts.append("\(bookmarksToRestore) 条书签") }
        if bookSourcesToRestore > 0 { parts.append("\(bookSourcesToRestore) 条书源") }
        if replaceRulesToRestore > 0 { parts.append("\(replaceRulesToRestore) 条净化规则") }
        if notesToRestore > 0 { parts.append("\(notesToRestore) 条批注笔记") }
        if readingSessionsToRestore > 0 { parts.append("\(readingSessionsToRestore) 条阅读记录") }
        if themesToRestore > 0 { parts.append("\(themesToRestore) 套自定义主题") }
        if templatesToRestore > 0 { parts.append("\(templatesToRestore) 个模板") }
        if localBooksToRestore > 0 { parts.append("\(localBooksToRestore) 本本地书原文件") }
        if parts.isEmpty { return "将恢复应用偏好与扩展配置" }
        return "将恢复 " + parts.joined(separator: "、")
    }
}

struct BackupRestoreSummary: Sendable, Equatable {
    let safetyPointURL: URL
    let restoredBooksCount: Int
    let restoredBookmarksCount: Int
    let restoredReplaceRulesCount: Int
    var restoredBookSourcesCount: Int = 0
    var restoredNotesCount: Int = 0
    var restoredSessionsCount: Int = 0
    var restoredThemesCount: Int = 0
    var restoredLocalBooksCount: Int = 0
    var localBooksRequiringImport: [String] = []

    var formattedMessage: String {
        var parts: [String] = []
        if restoredBooksCount > 0 { parts.append("\(restoredBooksCount) 本书进度") }
        if restoredLocalBooksCount > 0 { parts.append("\(restoredLocalBooksCount) 本本地书原文件") }
        if restoredBookmarksCount > 0 { parts.append("\(restoredBookmarksCount) 条书签") }
        if restoredBookSourcesCount > 0 { parts.append("\(restoredBookSourcesCount) 条书源") }
        if restoredReplaceRulesCount > 0 { parts.append("\(restoredReplaceRulesCount) 条净化规则") }
        if restoredNotesCount > 0 { parts.append("\(restoredNotesCount) 条批注") }
        if restoredSessionsCount > 0 { parts.append("\(restoredSessionsCount) 条阅读记录") }
        if restoredThemesCount > 0 { parts.append("\(restoredThemesCount) 套自定义主题") }
        var msg = parts.isEmpty
            ? "恢复完成：已同步配置与扩展档案，并自动保存了安全点快照。"
            : "恢复完成：已同步 \(parts.joined(separator: "、"))，并自动保存了安全点快照。"
        if !localBooksRequiringImport.isEmpty {
            msg += " 以下本地书未附带原文件，需手动导入：\(localBooksRequiringImport.joined(separator: "、"))。"
        }
        return msg
    }
}

struct FullLocalBackupResult: Sendable, Equatable {
    let fileURL: URL
    let fileSizeBytes: Int64
    let includedLocalBooksCount: Int
    let skippedOversizedLocalBookTitles: [String]
    var mirroredToAuthorizedFolder: Bool = false
    var mirrorErrorMessage: String? = nil
}

enum LocalBackupError: LocalizedError {
    case invalidArchive(String)
    case checksumMismatch(String)
    case passwordRequired
    case wrongPasswordOrCorrupted
    case encryptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "备份文件格式无效：\(detail)"
        case .checksumMismatch(let file): return "备份校验失败：\(file) SHA-256 不匹配"
        case .passwordRequired: return "该时光机快照已加密，请输入备份口令"
        case .wrongPasswordOrCorrupted: return "口令错误或加密备份已损坏"
        case .encryptionFailed: return "备份加密失败"
        }
    }
}

// MARK: - AES-GCM Envelope Helper (CryptoKit)

enum LocalBackupCrypto {
    /// 8-byte magic header distinguishing AES-GCM encrypted `.guanyebackup` files from plain ZIPs.
    static let magicHeader = Data("GYBKENC1".utf8)
    private static let saltLength = 16

    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        data.count > magicHeader.count + saltLength && data.prefix(magicHeader.count) == magicHeader
    }

    static func encrypt(_ plaintext: Data, password: String) throws -> Data {
        var saltBytes = [UInt8](repeating: 0, count: saltLength)
        for i in 0..<saltLength {
            saltBytes[i] = UInt8.random(in: 0...255)
        }
        let salt = Data(saltBytes)
        let key = deriveKey(password: password, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw LocalBackupError.encryptionFailed
        }
        var output = Data()
        output.reserveCapacity(magicHeader.count + salt.count + combined.count)
        output.append(magicHeader)
        output.append(salt)
        output.append(combined)
        return output
    }

    static func decrypt(_ envelope: Data, password: String) throws -> Data {
        guard isEncryptedEnvelope(envelope) else {
            return envelope
        }
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalBackupError.passwordRequired
        }
        let saltStart = magicHeader.count
        let saltEnd = saltStart + saltLength
        let salt = envelope[saltStart..<saltEnd]
        let combined = envelope[saltEnd...]
        let key = deriveKey(password: trimmed, salt: Data(salt))
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw LocalBackupError.wrongPasswordOrCorrupted
        }
    }

    private static func deriveKey(password: String, salt: Data) -> SymmetricKey {
        // Multi-round SHA-256 stretching (lightweight & deterministic on all Apple platforms).
        var material = Data(password.utf8)
        material.append(salt)
        var digest = Data(SHA256.hash(data: material))
        for _ in 0..<10_000 {
            var next = Data()
            next.reserveCapacity(digest.count + salt.count)
            next.append(digest)
            next.append(salt)
            digest = Data(SHA256.hash(data: next))
        }
        return SymmetricKey(data: digest)
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Local Backup Snapshot Service

@Observable
@MainActor
final class LocalBackupSnapshotService {
    static let shared = LocalBackupSnapshotService()
    nonisolated static let fileExtension = "guanyebackup"
    nonisolated static let maxRollingSnapshots = 5
    private static let lastAutoBackupDayKey = "backup.lastDailyAutoSnapshotDay.v1"
    private static let authorizedFolderBookmarkKey = "backup.authorizedFolderBookmark.v1"
    private static let authorizedFolderNameKey = "backup.authorizedFolderName.v1"
    private static let authorizedFolderAutoMirrorKey = "backup.authorizedFolderAutoMirror.v1"
    private static let authorizedFolderLastSyncAtKey = "backup.authorizedFolderLastSyncAt.v1"
    private static let authorizedFolderRetentionCountKey = "backup.authorizedFolderRetentionCount.v1"

    private(set) var snapshots: [LocalBackupFileInfo] = []
    private(set) var lastStatusMessage: String?

    private(set) var authorizedFolderDisplayName: String = ""
    private(set) var hasAuthorizedFolder: Bool = false
    private(set) var lastExternalSyncAt: Date? = nil
    var autoMirrorToAuthorizedFolder: Bool = true {
        didSet {
            UserDefaults.standard.set(autoMirrorToAuthorizedFolder, forKey: Self.authorizedFolderAutoMirrorKey)
        }
    }
    var authorizedFolderRetentionCount: Int = 5 {
        didSet {
            let clamped = min(max(authorizedFolderRetentionCount, 1), 20)
            if clamped != authorizedFolderRetentionCount {
                authorizedFolderRetentionCount = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.authorizedFolderRetentionCountKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        loadAuthorizedFolderState(defaults: defaults)
    }

    func loadAuthorizedFolderState(defaults: UserDefaults = .standard) {
        let bookmark = defaults.data(forKey: Self.authorizedFolderBookmarkKey)
        hasAuthorizedFolder = (bookmark?.isEmpty == false)
        authorizedFolderDisplayName = defaults.string(forKey: Self.authorizedFolderNameKey) ?? ""
        if defaults.object(forKey: Self.authorizedFolderAutoMirrorKey) != nil {
            autoMirrorToAuthorizedFolder = defaults.bool(forKey: Self.authorizedFolderAutoMirrorKey)
        } else {
            autoMirrorToAuthorizedFolder = true
        }
        let storedKeep = defaults.integer(forKey: Self.authorizedFolderRetentionCountKey)
        authorizedFolderRetentionCount = storedKeep > 0 ? min(max(storedKeep, 1), 20) : Self.maxRollingSnapshots
        lastExternalSyncAt = defaults.object(forKey: Self.authorizedFolderLastSyncAtKey) as? Date
    }

    /// Saves a persistent iOS Security-Scoped Bookmark for a user-picked local/iCloud folder
    /// so daily and manual `.guanyebackup` archives mirror outside the app sandbox automatically.
    func authorizeExternalBackupFolder(
        _ folderURL: URL,
        defaults: UserDefaults = .standard
    ) throws {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw LocalBackupError.invalidArchive("请选择有效的本地文件夹")
        }
        let bookmark = try folderURL.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let displayName = folderURL.lastPathComponent.isEmpty ? "本地备份目录" : folderURL.lastPathComponent
        defaults.set(bookmark, forKey: Self.authorizedFolderBookmarkKey)
        defaults.set(displayName, forKey: Self.authorizedFolderNameKey)
        defaults.set(true, forKey: Self.authorizedFolderAutoMirrorKey)
        hasAuthorizedFolder = true
        authorizedFolderDisplayName = displayName
        autoMirrorToAuthorizedFolder = true
        lastStatusMessage = "已授权自动备份目录：\(displayName)"
    }

    func clearAuthorizedBackupFolder(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: Self.authorizedFolderBookmarkKey)
        defaults.removeObject(forKey: Self.authorizedFolderNameKey)
        defaults.removeObject(forKey: Self.authorizedFolderLastSyncAtKey)
        hasAuthorizedFolder = false
        authorizedFolderDisplayName = ""
        lastExternalSyncAt = nil
    }

    nonisolated static func mirrorBackupFile(
        _ sourceURL: URL,
        toAuthorizedBookmark bookmarkData: Data,
        keepLast: Int = maxRollingSnapshots,
        fileManager: FileManager = .default
    ) throws -> (fileName: String, refreshedBookmark: Data?) {
        var isStale = false
        let folderURL = try URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let destURL = folderURL.appendingPathComponent(sourceURL.lastPathComponent)
        if destURL.standardizedFileURL.path != sourceURL.standardizedFileURL.path {
            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.copyItem(at: sourceURL, to: destURL)
        }
        pruneOldSnapshots(
            in: folderURL,
            keepLast: max(1, keepLast),
            excludingURL: destURL,
            fileManager: fileManager
        )
        let refreshed: Data?
        if isStale {
            refreshed = try? folderURL.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } else {
            refreshed = nil
        }
        return (destURL.lastPathComponent, refreshed)
    }

    /// Mirrors a given backup file (or the latest local snapshot) into the authorized external folder off-main.
    func syncFileToAuthorizedFolderAsync(
        _ sourceURL: URL,
        defaults: UserDefaults = .standard
    ) async throws -> String {
        guard let bookmark = defaults.data(forKey: Self.authorizedFolderBookmarkKey) else {
            throw LocalBackupError.invalidArchive("尚未授权本地自动备份目录")
        }
        let keepLast = authorizedFolderRetentionCount
        let outcome = try await Task.detached(priority: .userInitiated) {
            try Self.mirrorBackupFile(sourceURL, toAuthorizedBookmark: bookmark, keepLast: keepLast)
        }.value
        if let refreshed = outcome.refreshedBookmark {
            defaults.set(refreshed, forKey: Self.authorizedFolderBookmarkKey)
        }
        let now = Date()
        defaults.set(now, forKey: Self.authorizedFolderLastSyncAtKey)
        lastExternalSyncAt = now
        lastStatusMessage = "已同步到「\(authorizedFolderDisplayName)」：\(outcome.fileName)"
        return outcome.fileName
    }

    nonisolated static func defaultBackupsDirectory(fileManager: FileManager = .default) -> URL {
        // Store automated/safety snapshots under Application Support so UIFileSharingEnabled never exposes them in cleartext.
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport
            .appendingPathComponent("NovelReader", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    func refreshSnapshots(in directory: URL? = nil, fileManager: FileManager = .default) {
        let dir = directory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        snapshots = Self.listSnapshots(in: dir, fileManager: fileManager)
    }

    nonisolated static func listSnapshots(
        in directory: URL,
        fileManager: FileManager = .default
    ) -> [LocalBackupFileInfo] {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let items: [LocalBackupFileInfo] = entries.compactMap { url in
            guard url.pathExtension.lowercased() == fileExtension else { return nil }
            let rv = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey])
            guard rv?.isRegularFile == true else { return nil }
            let size = Int64(rv?.fileSize ?? 0)
            let created = rv?.contentModificationDate ?? rv?.creationDate ?? Date.distantPast
            let head = (try? FileHandle(forReadingFrom: url))?.readData(ofLength: LocalBackupCrypto.magicHeader.count + 20) ?? Data()
            return LocalBackupFileInfo(
                id: url.lastPathComponent,
                url: url,
                fileName: url.lastPathComponent,
                fileSizeBytes: size,
                createdAt: created,
                isEncrypted: LocalBackupCrypto.isEncryptedEnvelope(head)
            )
        }
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    @ObservationIgnored private var dailyAutoSnapshotTask: Task<Void, Never>?

    /// Schedules a non-blocking daily rolling snapshot off `@MainActor` after a short grace delay
    /// so cold launch and foreground resume animations stay 100% stall-free.
    func scheduleDailyAutoSnapshotIfNeeded(
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        defaults: UserDefaults = .standard
    ) {
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        guard defaults.string(forKey: Self.lastAutoBackupDayKey) != todayKey else { return }
        guard dailyAutoSnapshotTask == nil else { return }
        dailyAutoSnapshotTask = Task { @MainActor [weak self] in
            defer { self?.dailyAutoSnapshotTask = nil }
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            guard defaults.string(forKey: Self.lastAutoBackupDayKey) != todayKey else { return }
            let captured = self.captureSnapshotInputs(
                label: "daily_auto",
                password: nil,
                modelContext: modelContext,
                settings: settings,
                themeManager: themeManager
            )
            let dir = Self.defaultBackupsDirectory()
            let externalBookmark = self.autoMirrorToAuthorizedFolder
                ? defaults.data(forKey: Self.authorizedFolderBookmarkKey)
                : nil
            let externalKeep = self.authorizedFolderRetentionCount
            let outcome = await Task.detached(priority: .utility) { () -> (savedName: String, mirrored: Bool, refreshedBookmark: Data?)? in
                guard let url = try? Self.writeSnapshotArchive(from: captured, backupsDirectory: dir, excludingFromPrune: nil) else {
                    return nil
                }
                var mirrored = false
                var refreshed: Data? = nil
                if let bookmark = externalBookmark,
                   let mirror = try? Self.mirrorBackupFile(url, toAuthorizedBookmark: bookmark, keepLast: externalKeep) {
                    mirrored = true
                    refreshed = mirror.refreshedBookmark
                }
                return (url.lastPathComponent, mirrored, refreshed)
            }.value
            if let outcome {
                defaults.set(todayKey, forKey: Self.lastAutoBackupDayKey)
                if let refreshed = outcome.refreshedBookmark {
                    defaults.set(refreshed, forKey: Self.authorizedFolderBookmarkKey)
                }
                if outcome.mirrored {
                    let now = Date()
                    defaults.set(now, forKey: Self.authorizedFolderLastSyncAtKey)
                    self.lastExternalSyncAt = now
                }
                self.refreshSnapshots(in: dir)
                self.lastStatusMessage = outcome.mirrored
                    ? "已自动备份并同步到「\(self.authorizedFolderDisplayName)」"
                    : "已创建时光机快照 \(outcome.savedName)"
            }
        }
    }

    private struct CapturedSnapshotInputs: Sendable {
        let label: String
        let trimmedPassword: String
        let deviceName: String
        let booksPayload: BackupBooksProgressPayload
        let replaceRecords: [BackupReplaceRuleRecord]
        let settingsPayload: BackupReaderSettingsPayload
        let themeIndex: [BackupThemeIndexEntry]
        let rawBlobs: [String: Data]
        let templatesData: Data
        let privateIDs: [String]
    }

    private func captureSnapshotInputs(
        label: String,
        password: String?,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager
    ) -> CapturedSnapshotInputs {
        let allBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let allBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
        let allReplaceRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRule>())) ?? []

        let bookRecords = allBooks.filter(\.isInBookshelf).map { book in
            BackupBookProgressRecord(
                id: book.id,
                title: book.title,
                author: book.author,
                currentChapterIndex: book.currentChapterIndex,
                currentCharOffset: book.currentCharOffset,
                audioResumeSeconds: book.audioResumeSeconds,
                readingStatusRaw: book.readingStatus.rawValue,
                shelfGroup: book.shelfGroup,
                isPinned: book.isPinned,
                fattenTargetChapters: book.fattenTargetChapters,
                lastReadAt: book.lastReadAt
            )
        }
        let bookmarkRecords = allBookmarks.compactMap { bm -> BackupBookmarkRecord? in
            guard let bookID = bm.book?.id else { return nil }
            return BackupBookmarkRecord(
                id: bm.id,
                bookID: bookID,
                chapterIndex: bm.chapterIndex,
                chapterTitle: bm.chapterTitle,
                charOffset: bm.charOffset,
                excerpt: bm.excerpt,
                note: bm.note,
                createdAt: bm.createdAt
            )
        }
        let replaceRecords = allReplaceRules.map { rule in
            BackupReplaceRuleRecord(
                id: rule.id,
                name: rule.name,
                pattern: rule.pattern,
                replacement: rule.replacement,
                isRegex: rule.isRegex,
                isEnabled: rule.isEnabled,
                scope: rule.scope
            )
        }

        let booksPayload = BackupBooksProgressPayload(
            books: bookRecords,
            bookmarks: bookmarkRecords,
            reviewMeta: BookReviewMetaStore.shared.entries
        )
        let settingsPayload = BackupReaderSettingsPayload(
            fontSize: settings.fontSize,
            lineSpacing: settings.lineSpacing,
            paragraphSpacing: settings.paragraphSpacing,
            verticalWritingEnabled: settings.verticalWritingEnabled,
            verticalWritingStandardTapDirection: settings.verticalWritingStandardTapDirection,
            chapterPreloadCount: settings.chapterPreloadCount,
            shelfLayoutModeRaw: settings.shelfLayoutMode.rawValue
        )
        let themeIndex = themeManager.allPacks.map {
            BackupThemeIndexEntry(id: $0.id, name: $0.name, baseSkinRaw: $0.baseSkin.rawValue)
        }

        let defaults = UserDefaults.standard
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let templatesData = (try? encoder.encode(BookDetailTemplateStore.shared.userTemplates)) ?? Data("[]".utf8)
        let privateIDs = defaults.stringArray(forKey: "bookshelf.privateBookIDs.v1") ?? []

        let rawBlobs: [String: Data] = [
            "worldbuilding_codex.json": defaults.data(forKey: "worldbuilding.codex.entries.v1") ?? Data("[]".utf8),
            "highlight_rules.json": defaults.data(forKey: "reader.highlightRules.v1") ?? Data("[]".utf8),
            "chapter_dwell.json": ChapterDwellHeatStore.shared.exportJSONData(),
            "study_notes_bundle.json": ChapterStudyNotesStore.shared.exportAllBooksBundleData(),
            "feature_prefs.json": Self.exportFeaturePrefsData(defaults: defaults),
            "ai_companion_bundle.json": Self.exportAICompanionBundleData(),
        ]

        return CapturedSnapshotInputs(
            label: label,
            trimmedPassword: password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            deviceName: UIDevice.current.name,
            booksPayload: booksPayload,
            replaceRecords: replaceRecords,
            settingsPayload: settingsPayload,
            themeIndex: themeIndex,
            rawBlobs: rawBlobs,
            templatesData: templatesData,
            privateIDs: privateIDs
        )
    }

    private nonisolated static func writeSnapshotArchive(
        from inputs: CapturedSnapshotInputs,
        backupsDirectory dir: URL,
        excludingFromPrune: URL?,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var moduleFiles = inputs.rawBlobs
        moduleFiles["books_progress.json"] = try encoder.encode(inputs.booksPayload)
        moduleFiles["replace_rules.json"] = try encoder.encode(inputs.replaceRecords)
        moduleFiles["reader_settings.json"] = try encoder.encode(inputs.settingsPayload)
        moduleFiles["themes/index.json"] = try encoder.encode(inputs.themeIndex)
        moduleFiles["book_detail_templates.json"] = inputs.templatesData
        moduleFiles["private_bookshelf.json"] = (try? encoder.encode(inputs.privateIDs)) ?? Data("[]".utf8)

        var checksums: [String: String] = [:]
        for (path, data) in moduleFiles {
            checksums[path] = LocalBackupCrypto.sha256Hex(of: data)
        }

        let highlightData = moduleFiles["highlight_rules.json"] ?? Data("[]".utf8)
        let templateCount = (try? JSONSerialization.jsonObject(with: inputs.templatesData) as? [Any])?.count ?? 0
        let highlightCount = (try? JSONSerialization.jsonObject(with: highlightData) as? [Any])?.count ?? 0

        let manifest = BackupSnapshotManifest(
            schemaVersion: BackupSnapshotManifest.currentSchemaVersion,
            deviceName: inputs.deviceName,
            createdAt: Date(),
            label: inputs.label,
            isEncrypted: !inputs.trimmedPassword.isEmpty,
            moduleCounts: [
                "books": inputs.booksPayload.books.count,
                "bookmarks": inputs.booksPayload.bookmarks.count,
                "replaceRules": inputs.replaceRecords.count,
                "templates": templateCount,
                "highlightRules": highlightCount,
                "themes": inputs.themeIndex.count
            ],
            sha256Checksums: checksums
        )
        moduleFiles["manifest.json"] = try encoder.encode(manifest)

        let tempZipURL = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_snap_\(UUID().uuidString).zip")
        defer { try? fileManager.removeItem(at: tempZipURL) }

        let archive = try Archive(url: tempZipURL, accessMode: .create)
        for path in moduleFiles.keys.sorted() {
            guard let payload = moduleFiles[path] else { continue }
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(payload.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                let end = min(start + size, payload.count)
                return payload.subdata(in: start..<end)
            }
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: manifest.createdAt)
        let safeLabel = inputs.label.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        let finalFileName = "guanye_\(safeLabel)_\(stamp)_\(UUID().uuidString.prefix(4)).\(Self.fileExtension)"
        let finalURL = dir.appendingPathComponent(finalFileName)

        let rawZipData = try Data(contentsOf: tempZipURL)
        let outputData: Data
        if !inputs.trimmedPassword.isEmpty {
            outputData = try LocalBackupCrypto.encrypt(rawZipData, password: inputs.trimmedPassword)
        } else {
            outputData = rawZipData
        }
        try outputData.write(to: finalURL, options: .atomic)

        Self.pruneOldSnapshots(
            in: dir,
            keepLast: Self.maxRollingSnapshots,
            excludingURL: excludingFromPrune,
            fileManager: fileManager
        )
        return finalURL
    }

    /// Creates a daily rolling snapshot at most once per calendar day.
    func createDailyAutoSnapshotIfNeeded(
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        defaults: UserDefaults = .standard
    ) {
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        guard defaults.string(forKey: Self.lastAutoBackupDayKey) != todayKey else { return }
        if (try? createSnapshot(
            label: "daily_auto",
            password: nil,
            modelContext: modelContext,
            settings: settings,
            themeManager: themeManager
        )) != nil {
            defaults.set(todayKey, forKey: Self.lastAutoBackupDayKey)
        }
    }

    /// Packs all reader state into a standard ZIP `.guanyebackup` (optionally AES-GCM encrypted)
    /// and enforces rolling retention of the newest `maxRollingSnapshots` (5) files.
    @discardableResult
    func createSnapshot(
        label: String = "manual",
        password: String? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        backupsDirectory: URL? = nil,
        excludingFromPrune: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let dir = backupsDirectory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        // 1. Collect module payloads
        let allBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let allBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
        let allReplaceRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRule>())) ?? []

        let bookRecords = allBooks.filter(\.isInBookshelf).map { book in
            BackupBookProgressRecord(
                id: book.id,
                title: book.title,
                author: book.author,
                currentChapterIndex: book.currentChapterIndex,
                currentCharOffset: book.currentCharOffset,
                audioResumeSeconds: book.audioResumeSeconds,
                readingStatusRaw: book.readingStatus.rawValue,
                shelfGroup: book.shelfGroup,
                isPinned: book.isPinned,
                fattenTargetChapters: book.fattenTargetChapters,
                lastReadAt: book.lastReadAt
            )
        }
        let bookmarkRecords = allBookmarks.compactMap { bm -> BackupBookmarkRecord? in
            guard let bookID = bm.book?.id else { return nil }
            return BackupBookmarkRecord(
                id: bm.id,
                bookID: bookID,
                chapterIndex: bm.chapterIndex,
                chapterTitle: bm.chapterTitle,
                charOffset: bm.charOffset,
                excerpt: bm.excerpt,
                note: bm.note,
                createdAt: bm.createdAt
            )
        }
        let replaceRecords = allReplaceRules.map { rule in
            BackupReplaceRuleRecord(
                id: rule.id,
                name: rule.name,
                pattern: rule.pattern,
                replacement: rule.replacement,
                isRegex: rule.isRegex,
                isEnabled: rule.isEnabled,
                scope: rule.scope
            )
        }

        let booksPayload = BackupBooksProgressPayload(
            books: bookRecords,
            bookmarks: bookmarkRecords,
            reviewMeta: BookReviewMetaStore.shared.entries
        )
        let settingsPayload = BackupReaderSettingsPayload(
            fontSize: settings.fontSize,
            lineSpacing: settings.lineSpacing,
            paragraphSpacing: settings.paragraphSpacing,
            verticalWritingEnabled: settings.verticalWritingEnabled,
            verticalWritingStandardTapDirection: settings.verticalWritingStandardTapDirection,
            chapterPreloadCount: settings.chapterPreloadCount,
            shelfLayoutModeRaw: settings.shelfLayoutMode.rawValue
        )
        let themeIndex = themeManager.allPacks.map {
            BackupThemeIndexEntry(id: $0.id, name: $0.name, baseSkinRaw: $0.baseSkin.rawValue)
        }

        var moduleFiles: [String: Data] = [:]
        moduleFiles["books_progress.json"] = try encoder.encode(booksPayload)
        moduleFiles["replace_rules.json"] = try encoder.encode(replaceRecords)
        moduleFiles["reader_settings.json"] = try encoder.encode(settingsPayload)
        moduleFiles["themes/index.json"] = try encoder.encode(themeIndex)

        // Include real persisted blobs for codex, highlight rules, book detail templates, and private bookshelf.
        let defaults = UserDefaults.standard
        let codexData = defaults.data(forKey: "worldbuilding.codex.entries.v1") ?? Data("[]".utf8)
        let highlightData = defaults.data(forKey: "reader.highlightRules.v1") ?? Data("[]".utf8)
        let templatesData = (try? encoder.encode(BookDetailTemplateStore.shared.userTemplates)) ?? Data("[]".utf8)
        let privateIDs = defaults.stringArray(forKey: "bookshelf.privateBookIDs.v1") ?? []
        let privateShelfData = (try? encoder.encode(privateIDs)) ?? Data("[]".utf8)

        moduleFiles["worldbuilding_codex.json"] = codexData
        moduleFiles["highlight_rules.json"] = highlightData
        moduleFiles["book_detail_templates.json"] = templatesData
        moduleFiles["private_bookshelf.json"] = privateShelfData
        moduleFiles["chapter_dwell.json"] = ChapterDwellHeatStore.shared.exportJSONData()
        moduleFiles["study_notes_bundle.json"] = ChapterStudyNotesStore.shared.exportAllBooksBundleData()
        moduleFiles["feature_prefs.json"] = Self.exportFeaturePrefsData(defaults: defaults)
        moduleFiles["ai_companion_bundle.json"] = Self.exportAICompanionBundleData()

        var checksums: [String: String] = [:]
        for (path, data) in moduleFiles {
            checksums[path] = LocalBackupCrypto.sha256Hex(of: data)
        }

        let templateCount = (try? JSONSerialization.jsonObject(with: templatesData) as? [Any])?.count ?? 0
        let highlightCount = (try? JSONSerialization.jsonObject(with: highlightData) as? [Any])?.count ?? 0

        let trimmedPassword = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let manifest = BackupSnapshotManifest(
            schemaVersion: BackupSnapshotManifest.currentSchemaVersion,
            deviceName: UIDevice.current.name,
            createdAt: Date(),
            label: label,
            isEncrypted: !trimmedPassword.isEmpty,
            moduleCounts: [
                "books": bookRecords.count,
                "bookmarks": bookmarkRecords.count,
                "replaceRules": replaceRecords.count,
                "templates": templateCount,
                "highlightRules": highlightCount,
                "themes": themeIndex.count
            ],
            sha256Checksums: checksums
        )
        moduleFiles["manifest.json"] = try encoder.encode(manifest)

        // 2. Write ZIP archive in temporary directory
        let tempZipURL = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_snap_\(UUID().uuidString).zip")
        defer { try? fileManager.removeItem(at: tempZipURL) }

        let archive = try Archive(url: tempZipURL, accessMode: .create)
        for path in moduleFiles.keys.sorted() {
            guard let payload = moduleFiles[path] else { continue }
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(payload.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                let end = min(start + size, payload.count)
                return payload.subdata(in: start..<end)
            }
        }

        // 3. Finalize (optionally AES-GCM encrypted)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: manifest.createdAt)
        let safeLabel = label.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        let finalFileName = "guanye_\(safeLabel)_\(stamp)_\(UUID().uuidString.prefix(4)).\(Self.fileExtension)"
        let finalURL = dir.appendingPathComponent(finalFileName)

        let rawZipData = try Data(contentsOf: tempZipURL)
        let outputData: Data
        if !trimmedPassword.isEmpty {
            outputData = try LocalBackupCrypto.encrypt(rawZipData, password: trimmedPassword)
        } else {
            outputData = rawZipData
        }
        try outputData.write(to: finalURL, options: .atomic)

        // 4. Rolling retention: keep newest 5 snapshots (never pruning an active restore source)
        Self.pruneOldSnapshots(
            in: dir,
            keepLast: Self.maxRollingSnapshots,
            excludingURL: excludingFromPrune,
            fileManager: fileManager
        )
        refreshSnapshots(in: dir, fileManager: fileManager)
        lastStatusMessage = "已创建时光机快照 \(finalFileName)"
        return finalURL
    }

    nonisolated static func pruneOldSnapshots(
        in directory: URL,
        keepLast: Int = maxRollingSnapshots,
        excludingURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let protectedPath = excludingURL?.standardizedFileURL.path
        let all = listSnapshots(in: directory, fileManager: fileManager)
        guard all.count > max(1, keepLast) else { return }
        for obsolete in all.dropFirst(max(1, keepLast)) {
            if let protectedPath, obsolete.url.standardizedFileURL.path == protectedPath {
                continue
            }
            try? fileManager.removeItem(at: obsolete.url)
        }
    }

    /// Copies an externally shared or Files-picked `.guanyebackup` file into the local backups folder
    /// after validating security-scoped access and archive header integrity.
    func importExternalBackupFile(
        from sourceURL: URL,
        backupsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        // Validate non-empty file with either encrypted envelope header or ZIP magic ("PK").
        let head = (try? FileHandle(forReadingFrom: sourceURL))?.readData(ofLength: 32) ?? Data()
        let isEncrypted = LocalBackupCrypto.isEncryptedEnvelope(head)
        let isZip = head.count >= 2 && head[0] == 0x50 && head[1] == 0x4B
        guard isEncrypted || isZip else {
            throw LocalBackupError.invalidArchive("所选文件不是有效的 .guanyebackup 备份包")
        }

        let dir = backupsDirectory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let cleanName = sourceURL.lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        let destName = cleanName.lowercased().hasSuffix(".\(Self.fileExtension)")
            ? cleanName
            : "\(cleanName).\(Self.fileExtension)"
        let destination = dir.appendingPathComponent(destName)
        if destination.standardizedFileURL.path != sourceURL.standardizedFileURL.path {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: sourceURL, to: destination)
        }
        refreshSnapshots(in: dir, fileManager: fileManager)
        return destination
    }

    /// Deletes a single local backup snapshot safely inside the backups directory.
    func deleteSnapshot(
        _ info: LocalBackupFileInfo,
        backupsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        let dir = backupsDirectory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        guard let validated = ShareInboxPathSafety.validatedFileURL(
            baseDirectory: dir,
            relativePath: info.fileName
        ) else {
            throw LocalBackupError.invalidArchive("无效的快照路径")
        }
        if fileManager.fileExists(atPath: validated.path) {
            try fileManager.removeItem(at: validated)
        }
        refreshSnapshots(in: dir, fileManager: fileManager)
    }

    // MARK: - Full Scoped Local Backup (Off-Main Archive & Optional Local Book Files)

    private struct LocalBookCandidate: Sendable {
        let id: UUID
        let title: String
        let dirURL: URL
        let sizeBytes: Int64
    }

    private struct FullBackupCapturedInputs: Sendable {
        let label: String
        let trimmedPassword: String
        let deviceName: String
        let scope: WebDAVBackupScope
        let fullPayloadData: Data
        let booksPayload: BackupBooksProgressPayload
        let replaceRecords: [BackupReplaceRuleRecord]
        let settingsPayload: BackupReaderSettingsPayload
        let themeIndex: [BackupThemeIndexEntry]
        let rawBlobs: [String: Data]
        let templatesData: Data
        let privateIDs: [String]
        let bookSourcesCount: Int
        let notesCount: Int
        let sessionsCount: Int
        let customThemesCount: Int
        let localBookCandidates: [LocalBookCandidate]
        let skippedOversizedTitles: [String]
    }

    /// Cap single & cumulative local book archives below `LocalArchiveSafety` (64 MB / 256 MB)
    /// so every exported `.guanyebackup` passes strict safety preflight on restore.
    nonisolated static let maxSingleLocalBookArchiveBytes: Int64 = 55 * 1024 * 1024
    nonisolated static let maxTotalLocalBooksArchiveBytes: Int64 = 200 * 1024 * 1024

    /// Builds a full scoped `.guanyebackup` archive asynchronously off `@MainActor`.
    /// Reuses `WebDAVSyncService.buildPayload` (books, sources, notes, sessions, themes, settings,
    /// templates, extended AI/TTS/cast/pronunciation) plus AI companion bundle, non-secret TTS configs,
    /// and optional sandboxed local book archives (`TXT/EPUB/PDF/CBZ/Audio`).
    func createFullBackupAsync(
        scope: WebDAVBackupScope = .all,
        label: String = "local_full",
        password: String? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        backupsDirectory: URL? = nil,
        localBooksRoot: URL? = nil,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) async throws -> FullLocalBackupResult {
        guard !scope.isEmpty else {
            throw LocalBackupError.invalidArchive("请至少勾选一项备份内容")
        }

        let dir = backupsDirectory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let payload = try WebDAVSyncService.buildPayload(
            from: modelContext,
            themeManager: themeManager,
            defaults: defaults,
            includeInlineThemeAssets: scope.themes,
            scope: scope
        )
        let fullPayloadData = try encoder.encode(payload)

        // Also include legacy lightweight JSON modules for cross-version inspection & AI companion bundle.
        let lightweight = captureSnapshotInputs(
            label: label,
            password: password,
            modelContext: modelContext,
            settings: settings,
            themeManager: themeManager
        )
        var scopedRawBlobs: [String: Data] = [:]
        if scope.notesAndStudy {
            scopedRawBlobs["worldbuilding_codex.json"] = lightweight.rawBlobs["worldbuilding_codex.json"]
            scopedRawBlobs["chapter_dwell.json"] = lightweight.rawBlobs["chapter_dwell.json"]
            scopedRawBlobs["study_notes_bundle.json"] = lightweight.rawBlobs["study_notes_bundle.json"]
            scopedRawBlobs["ai_companion_bundle.json"] = lightweight.rawBlobs["ai_companion_bundle.json"]
        }
        if scope.sourcesAndRules {
            scopedRawBlobs["highlight_rules.json"] = lightweight.rawBlobs["highlight_rules.json"]
        }
        if scope.readerPreferences {
            scopedRawBlobs["feature_prefs.json"] = lightweight.rawBlobs["feature_prefs.json"]
            scopedRawBlobs["tts_config.json"] = Self.exportNonSecretTTSConfigData(defaults: defaults)
        }

        var candidates: [LocalBookCandidate] = []
        var skippedOversized: [String] = []
        if scope.localBooks {
            let shelfBooks = (try? modelContext.fetch(FetchDescriptor<Book>()))?.filter(\.isInBookshelf) ?? []
            var runningBytes: Int64 = 0
            for book in shelfBooks where WebDAVSyncService.isLocalBookSourceType(book.sourceTypeRaw) {
                let bookDir = WebDAVSyncService.localBookDirectory(for: book.id, root: localBooksRoot)
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: bookDir.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                let size = WebDAVSyncService.directorySizeBytes(at: bookDir)
                guard size > 0 else { continue }
                if size > Self.maxSingleLocalBookArchiveBytes || runningBytes + size > Self.maxTotalLocalBooksArchiveBytes {
                    skippedOversized.append(book.title)
                    continue
                }
                candidates.append(LocalBookCandidate(id: book.id, title: book.title, dirURL: bookDir, sizeBytes: size))
                runningBytes += size
            }
        }

        let captured = FullBackupCapturedInputs(
            label: label,
            trimmedPassword: password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            deviceName: UIDevice.current.name,
            scope: scope,
            fullPayloadData: fullPayloadData,
            booksPayload: scope.booksAndProgress
                ? lightweight.booksPayload
                : BackupBooksProgressPayload(books: [], bookmarks: [], reviewMeta: [:]),
            replaceRecords: scope.sourcesAndRules ? lightweight.replaceRecords : [],
            settingsPayload: lightweight.settingsPayload,
            themeIndex: scope.themes ? lightweight.themeIndex : [],
            rawBlobs: scopedRawBlobs,
            templatesData: scope.customTemplates ? lightweight.templatesData : Data("[]".utf8),
            privateIDs: scope.booksAndProgress ? lightweight.privateIDs : [],
            bookSourcesCount: payload.bookSources.count,
            notesCount: payload.notes.count,
            sessionsCount: payload.readingSessions.count,
            customThemesCount: payload.themes?.customPacks.count ?? 0,
            localBookCandidates: candidates,
            skippedOversizedTitles: skippedOversized
        )

        var result = try await Task.detached(priority: .userInitiated) {
            try Self.writeFullBackupArchive(from: captured, backupsDirectory: dir)
        }.value

        if autoMirrorToAuthorizedFolder,
           let bookmark = defaults.data(forKey: Self.authorizedFolderBookmarkKey) {
            let keepLast = authorizedFolderRetentionCount
            let sourceURL = result.fileURL
            let mirrorOutcome = await Task.detached(priority: .userInitiated) { () -> (mirrored: Bool, refreshedBookmark: Data?, errorMessage: String?) in
                do {
                    let mirrored = try Self.mirrorBackupFile(sourceURL, toAuthorizedBookmark: bookmark, keepLast: keepLast)
                    return (true, mirrored.refreshedBookmark, nil)
                } catch {
                    return (false, nil, error.localizedDescription)
                }
            }.value
            if mirrorOutcome.mirrored {
                result.mirroredToAuthorizedFolder = true
                if let refreshed = mirrorOutcome.refreshedBookmark {
                    defaults.set(refreshed, forKey: Self.authorizedFolderBookmarkKey)
                }
                let now = Date()
                defaults.set(now, forKey: Self.authorizedFolderLastSyncAtKey)
                lastExternalSyncAt = now
            } else {
                result.mirrorErrorMessage = mirrorOutcome.errorMessage
            }
        }

        refreshSnapshots(in: dir, fileManager: fileManager)
        lastStatusMessage = result.mirroredToAuthorizedFolder
            ? "已创建本地备份并同步到「\(authorizedFolderDisplayName)」"
            : "已创建本地备份 \(result.fileURL.lastPathComponent)"
        return result
    }

    private nonisolated static func writeFullBackupArchive(
        from inputs: FullBackupCapturedInputs,
        backupsDirectory dir: URL
    ) throws -> FullLocalBackupResult {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var moduleFiles = inputs.rawBlobs
        moduleFiles["full_payload.json"] = inputs.fullPayloadData
        moduleFiles["books_progress.json"] = try encoder.encode(inputs.booksPayload)
        moduleFiles["replace_rules.json"] = try encoder.encode(inputs.replaceRecords)
        moduleFiles["reader_settings.json"] = try encoder.encode(inputs.settingsPayload)
        moduleFiles["themes/index.json"] = try encoder.encode(inputs.themeIndex)
        moduleFiles["book_detail_templates.json"] = inputs.templatesData
        moduleFiles["private_bookshelf.json"] = (try? encoder.encode(inputs.privateIDs)) ?? Data("[]".utf8)

        // Package eligible local book directories as stored `.zip` entries under `local_books/<uuid>.zip`.
        let tempStageDir = fm.temporaryDirectory
            .appendingPathComponent("guanye_full_bk_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempStageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempStageDir) }

        var localBookZipFiles: [(archivePath: String, fileURL: URL, sizeBytes: Int64)] = []
        var skippedTitles = inputs.skippedOversizedTitles
        var checksums: [String: String] = [:]

        for (path, data) in moduleFiles {
            checksums[path] = LocalBackupCrypto.sha256Hex(of: data)
        }

        var archivedLocalBytes: Int64 = 0
        for candidate in inputs.localBookCandidates {
            let bookZipURL = tempStageDir.appendingPathComponent("\(candidate.id.uuidString).zip")
            do {
                try fm.zipItem(at: candidate.dirURL, to: bookZipURL, shouldKeepParent: false)
                let zipData = try Data(contentsOf: bookZipURL, options: [.mappedIfSafe])
                let zipSize = Int64(zipData.count)
                if zipSize > Self.maxSingleLocalBookArchiveBytes || archivedLocalBytes + zipSize > Self.maxTotalLocalBooksArchiveBytes {
                    skippedTitles.append(candidate.title)
                    try? fm.removeItem(at: bookZipURL)
                    continue
                }
                let archivePath = "local_books/\(candidate.id.uuidString).zip"
                checksums[archivePath] = LocalBackupCrypto.sha256Hex(of: zipData)
                localBookZipFiles.append((archivePath, bookZipURL, zipSize))
                archivedLocalBytes += zipSize
            } catch {
                skippedTitles.append(candidate.title)
            }
        }

        let highlightData = moduleFiles["highlight_rules.json"] ?? Data("[]".utf8)
        let templateCount = (try? JSONSerialization.jsonObject(with: inputs.templatesData) as? [Any])?.count ?? 0
        let highlightCount = (try? JSONSerialization.jsonObject(with: highlightData) as? [Any])?.count ?? 0

        let manifest = BackupSnapshotManifest(
            schemaVersion: BackupSnapshotManifest.currentSchemaVersion,
            deviceName: inputs.deviceName,
            createdAt: Date(),
            label: inputs.label,
            isEncrypted: !inputs.trimmedPassword.isEmpty,
            moduleCounts: [
                "books": inputs.booksPayload.books.count,
                "bookmarks": inputs.booksPayload.bookmarks.count,
                "replaceRules": inputs.replaceRecords.count,
                "templates": templateCount,
                "highlightRules": highlightCount,
                "themes": inputs.customThemesCount,
                "bookSources": inputs.bookSourcesCount,
                "notes": inputs.notesCount,
                "readingSessions": inputs.sessionsCount,
                "localBooks": localBookZipFiles.count
            ],
            sha256Checksums: checksums,
            includedScope: inputs.scope
        )
        moduleFiles["manifest.json"] = try encoder.encode(manifest)

        let tempZipURL = tempStageDir.appendingPathComponent("outer.zip")
        let archive = try Archive(url: tempZipURL, accessMode: .create)

        for path in moduleFiles.keys.sorted() {
            guard let payload = moduleFiles[path] else { continue }
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(payload.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                let end = min(start + size, payload.count)
                return payload.subdata(in: start..<end)
            }
        }

        for entry in localBookZipFiles {
            let handle = try FileHandle(forReadingFrom: entry.fileURL)
            defer { try? handle.close() }
            try archive.addEntry(
                with: entry.archivePath,
                type: .file,
                uncompressedSize: entry.sizeBytes,
                compressionMethod: .none
            ) { position, size in
                try? handle.seek(toOffset: UInt64(position))
                return (try? handle.read(upToCount: size)) ?? Data()
            }
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: manifest.createdAt)
        let safeLabel = inputs.label.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        let finalFileName = "guanye_\(safeLabel)_\(stamp)_\(UUID().uuidString.prefix(4)).\(Self.fileExtension)"
        let finalURL = dir.appendingPathComponent(finalFileName)

        let rawZipData = try Data(contentsOf: tempZipURL)
        let outputData: Data
        if !inputs.trimmedPassword.isEmpty {
            outputData = try LocalBackupCrypto.encrypt(rawZipData, password: inputs.trimmedPassword)
        } else {
            outputData = rawZipData
        }
        try outputData.write(to: finalURL, options: .atomic)

        Self.pruneOldSnapshots(
            in: dir,
            keepLast: Self.maxRollingSnapshots,
            excludingURL: finalURL,
            fileManager: fm
        )
        return FullLocalBackupResult(
            fileURL: finalURL,
            fileSizeBytes: Int64(outputData.count),
            includedLocalBooksCount: localBookZipFiles.count,
            skippedOversizedLocalBookTitles: skippedTitles
        )
    }

    // MARK: - Preview & Verified Restore

    /// Decrypts (if needed), runs path-traversal preflight, validates all SHA-256 checksums,
    /// and returns a pre-restore diff preview without mutating any app state.
    func previewRestore(
        from backupURL: URL,
        password: String? = nil,
        fileManager: FileManager = .default
    ) throws -> BackupRestoreDiffPreview {
        let extracted = try extractAndVerify(
            from: backupURL,
            password: password,
            localBookStagingDir: nil,
            fileManager: fileManager
        )
        let full = extracted.fullPayload
        return BackupRestoreDiffPreview(
            fileURL: backupURL,
            manifest: extracted.manifest,
            booksToRestore: extracted.manifest.moduleCounts["books"] ?? full?.books.count ?? extracted.booksPayload.books.count,
            bookmarksToRestore: extracted.manifest.moduleCounts["bookmarks"] ?? extracted.booksPayload.bookmarks.count,
            templatesToRestore: extracted.manifest.moduleCounts["templates"] ?? 0,
            replaceRulesToRestore: extracted.manifest.moduleCounts["replaceRules"] ?? full?.replaceRules.count ?? extracted.replaceRules.count,
            highlightRulesToRestore: extracted.manifest.moduleCounts["highlightRules"] ?? 0,
            bookSourcesToRestore: extracted.manifest.moduleCounts["bookSources"] ?? full?.bookSources.count ?? 0,
            notesToRestore: extracted.manifest.moduleCounts["notes"] ?? full?.notes.count ?? 0,
            readingSessionsToRestore: extracted.manifest.moduleCounts["readingSessions"] ?? full?.readingSessions.count ?? 0,
            themesToRestore: extracted.manifest.moduleCounts["themes"] ?? full?.themes?.customPacks.count ?? 0,
            localBooksToRestore: extracted.manifest.moduleCounts["localBooks"] ?? extracted.localBookIDs.count,
            hasFullPayload: full != nil
        )
    }

    /// Restores a verified snapshot (both v1 lightweight and v2 full scoped backups),
    /// automatically taking a pre-restore safety-point snapshot first.
    func restoreSnapshot(
        from backupURL: URL,
        password: String? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        backupsDirectory: URL? = nil,
        localBooksRoot: URL? = nil,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) throws -> BackupRestoreSummary {
        let localBookStagingDir = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_restore_books_\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: localBookStagingDir) }

        let extracted = try extractAndVerify(
            from: backupURL,
            password: password,
            localBookStagingDir: localBookStagingDir,
            fileManager: fileManager
        )

        // Mandatory safety-point snapshot before mutating current state (preserve encryption password & protect restore target from rolling prune)
        let safetyURL = try createSnapshot(
            label: "safety_point",
            password: password,
            modelContext: modelContext,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDirectory,
            excludingFromPrune: backupURL,
            fileManager: fileManager
        )

        let effectiveScope = extracted.manifest.includedScope ?? .all
        var restoredBooks = 0
        var restoredBookmarks = 0
        var restoredRules = 0
        var restoredBookSources = 0
        var restoredNotes = 0
        var restoredSessions = 0
        var restoredThemes = 0
        var restoredLocalBooks = 0
        var localBooksRequiringImport: [String] = []

        // 0. Restore sandboxed local book archives first so WebDAVSyncService.mergeRestore sees them on disk.
        var restoredLocalBookIDs = Set<UUID>()
        if effectiveScope.localBooks, !extracted.stagedLocalBookZips.isEmpty {
            for (bookID, zipURL) in extracted.stagedLocalBookZips {
                let destDir: URL
                if let localBooksRoot {
                    destDir = WebDAVSyncService.localBookDirectory(for: bookID, root: localBooksRoot)
                    try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)
                } else {
                    destDir = try LocalFileStorage.bookDirectory(for: bookID)
                }
                guard WebDAVSyncService.directorySizeBytes(at: destDir) == 0 else { continue }
                let bookArchive = try Archive(url: zipURL, accessMode: .read)
                try LocalArchiveSafety.preflight(bookArchive, destination: destDir)
                try LocalArchiveSafety.extract(bookArchive, to: destDir)
                restoredLocalBookIDs.insert(bookID)
            }
            restoredLocalBooks = restoredLocalBookIDs.count
        }

        if let fullPayload = extracted.fullPayload {
            let webdavSummary = try WebDAVSyncService.mergeRestore(
                fullPayload,
                into: modelContext,
                themeManager: themeManager,
                defaults: defaults,
                restoredLocalBookIDs: restoredLocalBookIDs,
                scope: effectiveScope
            )
            restoredBooks = webdavSummary.booksUpdated + webdavSummary.booksAdded
            restoredBookmarks = webdavSummary.bookmarksAdded
            restoredRules = webdavSummary.rulesMerged
            restoredBookSources = webdavSummary.sourcesMerged
            restoredNotes = webdavSummary.notesAdded
            restoredSessions = webdavSummary.sessionsAdded
            restoredThemes = webdavSummary.themesMerged
            restoredLocalBooks = max(restoredLocalBooks, webdavSummary.localBooksRestored)
            localBooksRequiringImport = webdavSummary.localBooksRequiringImport
        } else {
            // Legacy v1 restore path
            let existingBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
            let booksByID = Dictionary(uniqueKeysWithValues: existingBooks.map { ($0.id, $0) })
            for rec in extracted.booksPayload.books {
                if let book = booksByID[rec.id] {
                    book.currentChapterIndex = rec.currentChapterIndex
                    book.currentCharOffset = rec.currentCharOffset
                    book.audioResumeSeconds = rec.audioResumeSeconds
                    book.readingStatusRaw = rec.readingStatusRaw
                    book.shelfGroup = rec.shelfGroup
                    book.isPinned = rec.isPinned
                    book.fattenTargetChapters = rec.fattenTargetChapters
                    book.lastReadAt = rec.lastReadAt
                    restoredBooks += 1
                }
            }

            let existingBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
            let existingBookmarkIDs = Set(existingBookmarks.map(\.id))
            for bm in extracted.booksPayload.bookmarks where !existingBookmarkIDs.contains(bm.id) {
                if let book = booksByID[bm.bookID] {
                    modelContext.insert(Bookmark(
                        id: bm.id,
                        chapterIndex: bm.chapterIndex,
                        chapterTitle: bm.chapterTitle,
                        charOffset: bm.charOffset,
                        excerpt: bm.excerpt,
                        note: bm.note,
                        createdAt: bm.createdAt,
                        book: book
                    ))
                    restoredBookmarks += 1
                }
            }

            let existingRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRule>())) ?? []
            let existingRuleIDs = Set(existingRules.map(\.id))
            for rule in extracted.replaceRules where !existingRuleIDs.contains(rule.id) {
                modelContext.insert(ReplaceRule(
                    id: rule.id,
                    name: rule.name,
                    pattern: rule.pattern,
                    replacement: rule.replacement,
                    isRegex: rule.isRegex,
                    isEnabled: rule.isEnabled,
                    scope: rule.scope
                ))
                restoredRules += 1
            }

            try modelContext.save()
        }

        // Restore review side-table, reader settings & auxiliary JSON stores (syncing live singletons)
        if effectiveScope.booksAndProgress, !extracted.booksPayload.reviewMeta.isEmpty {
            BookReviewMetaStore.shared.replaceAll(extracted.booksPayload.reviewMeta)
        }
        if effectiveScope.notesAndStudy, let codexData = extracted.codexData {
            defaults.set(codexData, forKey: "worldbuilding.codex.entries.v1")
            WorldbuildingCodexStore.shared.reloadFromDefaults()
        }
        if effectiveScope.sourcesAndRules, let highlightData = extracted.highlightData {
            defaults.set(highlightData, forKey: "reader.highlightRules.v1")
            HighlightRuleStore.shared.reloadFromDefaults()
        }
        if effectiveScope.customTemplates, let templatesData = extracted.templatesData {
            let tplDecoder = JSONDecoder()
            tplDecoder.dateDecodingStrategy = .iso8601
            if let templates = try? tplDecoder.decode([BookDetailTemplate].self, from: templatesData),
               !templates.isEmpty {
                let existingIDs = Set(BookDetailTemplateStore.shared.userTemplates.map(\.id))
                for tpl in templates where !existingIDs.contains(tpl.id) {
                    BookDetailTemplateStore.shared.importRestoredTemplate(tpl)
                }
            }
        }
        if effectiveScope.booksAndProgress,
           let privateData = extracted.privateShelfData,
           let idStrings = try? JSONDecoder().decode([String].self, from: privateData) {
            for raw in idStrings {
                if let uuid = UUID(uuidString: raw) {
                    PrivateBookshelfStore.shared.hide(uuid)
                }
            }
        }
        if effectiveScope.notesAndStudy, let dwellData = extracted.chapterDwellData {
            ChapterDwellHeatStore.shared.restoreFromBackupData(dwellData)
        }
        if effectiveScope.notesAndStudy, let studyNotesData = extracted.studyNotesBundleData {
            ChapterStudyNotesStore.shared.restoreFromBackupBundleData(studyNotesData)
        }
        if effectiveScope.readerPreferences, let featurePrefsData = extracted.featurePrefsData {
            Self.restoreFeaturePrefsData(featurePrefsData, defaults: defaults)
        }
        if effectiveScope.notesAndStudy, let aiBundleData = extracted.aiCompanionBundleData {
            Self.restoreAICompanionBundleData(aiBundleData)
        }
        if effectiveScope.readerPreferences, let ttsConfigData = extracted.ttsConfigData {
            Self.restoreNonSecretTTSConfigData(ttsConfigData, defaults: defaults)
        }
        if effectiveScope.readerPreferences, let s = extracted.readerSettings {
            settings.fontSize = s.fontSize
            settings.lineSpacing = s.lineSpacing
            settings.paragraphSpacing = s.paragraphSpacing
            settings.verticalWritingEnabled = s.verticalWritingEnabled
            settings.verticalWritingStandardTapDirection = s.verticalWritingStandardTapDirection
            settings.chapterPreloadCount = s.chapterPreloadCount
            if let layout = BookshelfLayoutMode(rawValue: s.shelfLayoutModeRaw) {
                settings.shelfLayoutMode = layout
            }
        }

        lastStatusMessage = "已恢复本地备份（已自动留存安全点）"
        return BackupRestoreSummary(
            safetyPointURL: safetyURL,
            restoredBooksCount: restoredBooks,
            restoredBookmarksCount: restoredBookmarks,
            restoredReplaceRulesCount: restoredRules,
            restoredBookSourcesCount: restoredBookSources,
            restoredNotesCount: restoredNotes,
            restoredSessionsCount: restoredSessions,
            restoredThemesCount: restoredThemes,
            restoredLocalBooksCount: restoredLocalBooks,
            localBooksRequiringImport: localBooksRequiringImport
        )
    }

    private struct ExtractedSnapshot {
        let manifest: BackupSnapshotManifest
        let fullPayload: NovelReaderBackupPayload?
        let booksPayload: BackupBooksProgressPayload
        let replaceRules: [BackupReplaceRuleRecord]
        let readerSettings: BackupReaderSettingsPayload?
        let codexData: Data?
        let highlightData: Data?
        let templatesData: Data?
        let privateShelfData: Data?
        let chapterDwellData: Data?
        let studyNotesBundleData: Data?
        let featurePrefsData: Data?
        let aiCompanionBundleData: Data?
        let ttsConfigData: Data?
        let localBookIDs: [UUID]
        let stagedLocalBookZips: [UUID: URL]
    }

    private struct NonSecretTTSConfigBackup: Codable {
        var activeEngineRaw: String? = nil
        var edgeVoiceID: String? = nil
        var openAIBaseURL: String? = nil
        var openAIModel: String? = nil
        var openAIVoice: String? = nil
        var openAIResponseFormat: String? = nil
        var autoFallback: Bool? = nil
        var dualVoiceEnabled: Bool? = nil
        var systemDialogueVoiceID: String? = nil
        var edgeDialogueVoiceID: String? = nil
        var openAIDialogueVoice: String? = nil
        var dialogueRateScale: Double? = nil
        var selectedCustomHTTPProfileID: String? = nil
        var activeCustomHTTP: CustomHTTPTTSConfig? = nil
        var savedCustomHTTPProfiles: [CustomHTTPTTSConfig] = []
    }

    private static func exportNonSecretTTSConfigData(defaults: UserDefaults) -> Data {
        func sanitized(_ cfg: CustomHTTPTTSConfig) -> CustomHTTPTTSConfig {
            var copy = cfg
            copy.headersJSON = "" // Never write API keys / auth headers into backup files
            return copy
        }
        let activeCustom: CustomHTTPTTSConfig? = defaults.data(forKey: "tts.engine.customHTTP")
            .flatMap { try? JSONDecoder().decode(CustomHTTPTTSConfig.self, from: $0) }
            .map(sanitized)
        let savedProfiles: [CustomHTTPTTSConfig] = defaults.data(forKey: "tts.engine.customHTTP.profiles")
            .flatMap { try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: $0) }?
            .map(sanitized) ?? []

        let blob = NonSecretTTSConfigBackup(
            activeEngineRaw: defaults.string(forKey: "tts.engine.active"),
            edgeVoiceID: defaults.string(forKey: "tts.engine.edgeVoiceID"),
            openAIBaseURL: defaults.string(forKey: "tts.engine.openai.baseURL"),
            openAIModel: defaults.string(forKey: "tts.engine.openai.model"),
            openAIVoice: defaults.string(forKey: "tts.engine.openai.voice"),
            openAIResponseFormat: defaults.string(forKey: "tts.engine.openai.format"),
            autoFallback: defaults.object(forKey: "tts.engine.autoFallback") as? Bool,
            dualVoiceEnabled: defaults.object(forKey: "tts.engine.dualVoice.enabled") as? Bool,
            systemDialogueVoiceID: defaults.string(forKey: "tts.engine.dualVoice.systemVoiceID"),
            edgeDialogueVoiceID: defaults.string(forKey: "tts.engine.dualVoice.edgeVoiceID"),
            openAIDialogueVoice: defaults.string(forKey: "tts.engine.dualVoice.openAIVoice"),
            dialogueRateScale: defaults.object(forKey: "tts.engine.dualVoice.rateScale") as? Double,
            selectedCustomHTTPProfileID: defaults.string(forKey: "tts.engine.customHTTP.selectedID"),
            activeCustomHTTP: activeCustom,
            savedCustomHTTPProfiles: savedProfiles
        )
        return (try? JSONEncoder().encode(blob)) ?? Data("{}".utf8)
    }

    private static func restoreNonSecretTTSConfigData(_ data: Data, defaults: UserDefaults) {
        guard let blob = try? JSONDecoder().decode(NonSecretTTSConfigBackup.self, from: data) else { return }
        if let v = blob.activeEngineRaw { defaults.set(v, forKey: "tts.engine.active") }
        if let v = blob.edgeVoiceID { defaults.set(v, forKey: "tts.engine.edgeVoiceID") }
        if let v = blob.openAIBaseURL { defaults.set(v, forKey: "tts.engine.openai.baseURL") }
        if let v = blob.openAIModel { defaults.set(v, forKey: "tts.engine.openai.model") }
        if let v = blob.openAIVoice { defaults.set(v, forKey: "tts.engine.openai.voice") }
        if let v = blob.openAIResponseFormat { defaults.set(v, forKey: "tts.engine.openai.format") }
        if let v = blob.autoFallback { defaults.set(v, forKey: "tts.engine.autoFallback") }
        if let v = blob.dualVoiceEnabled { defaults.set(v, forKey: "tts.engine.dualVoice.enabled") }
        if let v = blob.systemDialogueVoiceID { defaults.set(v, forKey: "tts.engine.dualVoice.systemVoiceID") }
        if let v = blob.edgeDialogueVoiceID { defaults.set(v, forKey: "tts.engine.dualVoice.edgeVoiceID") }
        if let v = blob.openAIDialogueVoice { defaults.set(v, forKey: "tts.engine.dualVoice.openAIVoice") }
        if let v = blob.dialogueRateScale { defaults.set(v, forKey: "tts.engine.dualVoice.rateScale") }
        if let v = blob.selectedCustomHTTPProfileID { defaults.set(v, forKey: "tts.engine.customHTTP.selectedID") }
        if var active = blob.activeCustomHTTP {
            active.headersJSON = ""
            if let encoded = try? JSONEncoder().encode(active) {
                defaults.set(encoded, forKey: "tts.engine.customHTTP")
            }
        }
        if !blob.savedCustomHTTPProfiles.isEmpty {
            var existing: [CustomHTTPTTSConfig] = defaults.data(forKey: "tts.engine.customHTTP.profiles")
                .flatMap { try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: $0) } ?? []
            let existingIDs = Set(existing.map(\.id))
            for var profile in blob.savedCustomHTTPProfiles where !existingIDs.contains(profile.id) {
                profile.headersJSON = ""
                existing.append(profile)
            }
            if let encoded = try? JSONEncoder().encode(existing) {
                defaults.set(encoded, forKey: "tts.engine.customHTTP.profiles")
            }
        }
    }

    private struct AICompanionSnapshotBundle: Codable {
        var memories: [AICompanionBookMemory] = []
        var foreshadowingClues: [ForeshadowingClue] = []
        var characterAvatarsBase64: [String: String] = [:]
        var characterAvatarGlobalStyleRaw: String? = nil
        var characterAvatarBookStyles: [String: String] = [:]
        var mascot: AIMascotBackupDTO? = nil
    }

    private static func exportAICompanionBundleData() -> Data {
        let bundle = AICompanionSnapshotBundle(
            memories: AICompanionMemoryStore.shared.exportAllMemories(),
            foreshadowingClues: ForeshadowingStore.shared.clues,
            characterAvatarsBase64: CharacterAvatarStore.shared.exportAvatarsBase64(),
            characterAvatarGlobalStyleRaw: CharacterAvatarStore.shared.globalStyle.rawValue,
            characterAvatarBookStyles: CharacterAvatarStore.shared.bookStyleOverrides,
            mascot: AICompanionMascotStore.shared.exportBackupSnapshot()
        )
        return (try? JSONEncoder().encode(bundle)) ?? Data("{}".utf8)
    }

    private static func restoreAICompanionBundleData(_ data: Data) {
        guard let bundle = try? JSONDecoder().decode(AICompanionSnapshotBundle.self, from: data) else { return }
        AICompanionMemoryStore.shared.mergeFromBackup(bundle.memories)
        ForeshadowingStore.shared.mergeFromBackup(bundle.foreshadowingClues)
        CharacterAvatarStore.shared.mergeAvatarsFromBackup(
            bundle.characterAvatarsBase64,
            bookStyleOverrides: bundle.characterAvatarBookStyles,
            globalStyleRaw: bundle.characterAvatarGlobalStyleRaw
        )
        if let mascot = bundle.mascot {
            AICompanionMascotStore.shared.restoreFromBackup(mascot)
        }
    }

    private struct FeaturePrefsBackupBlob: Codable {
        var dataBlobsBase64: [String: String] = [:]
        var stringValues: [String: String] = [:]
        var boolValues: [String: Bool] = [:]
        var intValues: [String: Int] = [:]
        var doubleValues: [String: Double] = [:]
    }

    private static func exportFeaturePrefsData(defaults: UserDefaults) -> Data {
        var blob = FeaturePrefsBackupBlob()
        let dataKeys = [
            "discover.tasteProfile.config.v1",
            "theme.autoRules.v1"
        ]
        for key in dataKeys {
            if let raw = defaults.data(forKey: key) {
                blob.dataBlobsBase64[key] = raw.base64EncodedString()
            }
        }
        let stringKeys = [
            "tts.shadowing.mode.v1",
            "manga.enhancer.filterMode.v1"
        ]
        for key in stringKeys {
            if let val = defaults.string(forKey: key) {
                blob.stringValues[key] = val
            }
        }
        let boolKeys = [
            "reader.autoSilentSourceFailover",
            "audio.smartSpeed.enabled.v1",
            "manga.enhancer.preserveCoverSingle.v1",
            "theme.autoRules.enabled.v1",
            "reader.recap.enabled.v1"
        ]
        for key in boolKeys where defaults.object(forKey: key) != nil {
            blob.boolValues[key] = defaults.bool(forKey: key)
        }
        let intKeys = [
            "tts.shadowing.repeatCount.v1",
            "reader.recap.thresholdDays.v1",
            "bookshelf.dailyDigest.maxPerBook.v1"
        ]
        for key in intKeys where defaults.object(forKey: key) != nil {
            blob.intValues[key] = defaults.integer(forKey: key)
        }
        let doubleKeys = [
            "tts.shadowing.pauseFactor.v1"
        ]
        for key in doubleKeys where defaults.object(forKey: key) != nil {
            blob.doubleValues[key] = defaults.double(forKey: key)
        }
        return (try? JSONEncoder().encode(blob)) ?? Data("{}".utf8)
    }

    private static let allowedFeaturePrefDataKeys: Set<String> = [
        "discover.tasteProfile.config.v1",
        "theme.autoRules.v1"
    ]
    private static let allowedFeaturePrefStringKeys: Set<String> = [
        "tts.shadowing.mode.v1",
        "manga.enhancer.filterMode.v1"
    ]
    private static let allowedFeaturePrefBoolKeys: Set<String> = [
        "reader.autoSilentSourceFailover",
        "audio.smartSpeed.enabled.v1",
        "manga.enhancer.preserveCoverSingle.v1",
        "theme.autoRules.enabled.v1",
        "reader.recap.enabled.v1"
    ]
    private static let allowedFeaturePrefIntKeys: Set<String> = [
        "tts.shadowing.repeatCount.v1",
        "reader.recap.thresholdDays.v1",
        "bookshelf.dailyDigest.maxPerBook.v1"
    ]
    private static let allowedFeaturePrefDoubleKeys: Set<String> = [
        "tts.shadowing.pauseFactor.v1"
    ]

    private static func restoreFeaturePrefsData(_ data: Data, defaults: UserDefaults) {
        guard let blob = try? JSONDecoder().decode(FeaturePrefsBackupBlob.self, from: data) else { return }
        for (key, b64) in blob.dataBlobsBase64 where allowedFeaturePrefDataKeys.contains(key) {
            if let raw = Data(base64Encoded: b64) {
                defaults.set(raw, forKey: key)
            }
        }
        for (key, val) in blob.stringValues where allowedFeaturePrefStringKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.boolValues where allowedFeaturePrefBoolKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.intValues where allowedFeaturePrefIntKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
        for (key, val) in blob.doubleValues where allowedFeaturePrefDoubleKeys.contains(key) {
            defaults.set(val, forKey: key)
        }
    }

    private func extractAndVerify(
        from backupURL: URL,
        password: String?,
        localBookStagingDir: URL?,
        fileManager: FileManager
    ) throws -> ExtractedSnapshot {
        let rawData = try Data(contentsOf: backupURL)
        let zipData: Data
        if LocalBackupCrypto.isEncryptedEnvelope(rawData) {
            zipData = try LocalBackupCrypto.decrypt(rawData, password: password ?? "")
        } else {
            zipData = rawData
        }

        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("guanye_restore_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        let tempZip = tempDir.appendingPathComponent("payload.zip")
        try zipData.write(to: tempZip, options: .atomic)

        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)
        let archive: Archive
        do {
            archive = try Archive(url: tempZip, accessMode: .read)
        } catch {
            throw LocalBackupError.invalidArchive("无法读取 ZIP 归档")
        }

        // Strict path-traversal & zip-bomb preflight
        try LocalArchiveSafety.preflight(archive, destination: extractDir)
        try LocalArchiveSafety.extract(archive, to: extractDir)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let manifestURL = extractDir.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? decoder.decode(BackupSnapshotManifest.self, from: manifestData) else {
            throw LocalBackupError.invalidArchive("缺少或损坏的 manifest.json")
        }

        // Verify SHA-256 checksum for every file recorded in manifest
        for (relPath, expectedHex) in manifest.sha256Checksums {
            guard let targetURL = ShareInboxPathSafety.validatedFileURL(
                baseDirectory: extractDir,
                relativePath: relPath
            ),
            let fileData = try? Data(contentsOf: targetURL, options: [.mappedIfSafe]) else {
                throw LocalBackupError.invalidArchive("校验清单路径无效：\(relPath)")
            }
            let actualHex = LocalBackupCrypto.sha256Hex(of: fileData)
            guard actualHex == expectedHex else {
                throw LocalBackupError.checksumMismatch(relPath)
            }
        }

        let fullPayloadURL = extractDir.appendingPathComponent("full_payload.json")
        let fullPayload: NovelReaderBackupPayload?
        if fileManager.fileExists(atPath: fullPayloadURL.path) {
            let fullData = try Data(contentsOf: fullPayloadURL)
            fullPayload = try decoder.decode(NovelReaderBackupPayload.self, from: fullData)
        } else {
            fullPayload = nil
        }

        let booksURL = extractDir.appendingPathComponent("books_progress.json")
        let booksData = try Data(contentsOf: booksURL)
        let booksPayload = try decoder.decode(BackupBooksProgressPayload.self, from: booksData)

        let replaceURL = extractDir.appendingPathComponent("replace_rules.json")
        let replaceRules = (try? Data(contentsOf: replaceURL))
            .flatMap { try? decoder.decode([BackupReplaceRuleRecord].self, from: $0) } ?? []

        let settingsURL = extractDir.appendingPathComponent("reader_settings.json")
        let readerSettings = (try? Data(contentsOf: settingsURL))
            .flatMap { try? decoder.decode(BackupReaderSettingsPayload.self, from: $0) }

        let codexData = try? Data(contentsOf: extractDir.appendingPathComponent("worldbuilding_codex.json"))
        let highlightData = try? Data(contentsOf: extractDir.appendingPathComponent("highlight_rules.json"))
        let templatesData = try? Data(contentsOf: extractDir.appendingPathComponent("book_detail_templates.json"))
        let privateShelfData = try? Data(contentsOf: extractDir.appendingPathComponent("private_bookshelf.json"))
        let chapterDwellData = try? Data(contentsOf: extractDir.appendingPathComponent("chapter_dwell.json"))
        let studyNotesBundleData = try? Data(contentsOf: extractDir.appendingPathComponent("study_notes_bundle.json"))
        let featurePrefsData = try? Data(contentsOf: extractDir.appendingPathComponent("feature_prefs.json"))
        let aiCompanionBundleData = try? Data(contentsOf: extractDir.appendingPathComponent("ai_companion_bundle.json"))
        let ttsConfigData = try? Data(contentsOf: extractDir.appendingPathComponent("tts_config.json"))

        var localBookIDs: [UUID] = []
        var stagedLocalBookZips: [UUID: URL] = [:]
        let localBooksDir = extractDir.appendingPathComponent("local_books", isDirectory: true)
        if let entries = try? fileManager.contentsOfDirectory(at: localBooksDir, includingPropertiesForKeys: nil) {
            if let localBookStagingDir, !entries.isEmpty {
                try fileManager.createDirectory(at: localBookStagingDir, withIntermediateDirectories: true)
            }
            for url in entries where url.pathExtension.lowercased() == "zip" {
                let stem = url.deletingPathExtension().lastPathComponent
                guard let bookID = UUID(uuidString: stem) else { continue }
                localBookIDs.append(bookID)
                if let localBookStagingDir {
                    let staged = localBookStagingDir.appendingPathComponent(url.lastPathComponent)
                    try fileManager.copyItem(at: url, to: staged)
                    stagedLocalBookZips[bookID] = staged
                }
            }
        }

        return ExtractedSnapshot(
            manifest: manifest,
            fullPayload: fullPayload,
            booksPayload: booksPayload,
            replaceRules: replaceRules,
            readerSettings: readerSettings,
            codexData: codexData,
            highlightData: highlightData,
            templatesData: templatesData,
            privateShelfData: privateShelfData,
            chapterDwellData: chapterDwellData,
            studyNotesBundleData: studyNotesBundleData,
            featurePrefsData: featurePrefsData,
            aiCompanionBundleData: aiCompanionBundleData,
            ttsConfigData: ttsConfigData,
            localBookIDs: localBookIDs,
            stagedLocalBookZips: stagedLocalBookZips
        )
    }
}
