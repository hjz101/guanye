import CryptoKit
import Foundation
import Observation
import SwiftData
import UIKit
import ZIPFoundation

// MARK: - Local Backup Snapshot Service

@Observable
@MainActor
final class LocalBackupSnapshotService {
    static let shared = LocalBackupSnapshotService()
    nonisolated static let fileExtension = "guanyebackup"
    nonisolated static let maxRollingSnapshots = 5
    nonisolated static let defaultExternalFolderRetentionCount = 12
    nonisolated static let maxExternalFolderRetentionCount = 50
    private static let lastAutoBackupDayKey = "backup.lastDailyAutoSnapshotDay.v1"
    private static let authorizedFolderBookmarkKey = "backup.authorizedFolderBookmark.v1"
    private static let authorizedFolderNameKey = "backup.authorizedFolderName.v1"
    private static let authorizedFolderAutoMirrorKey = "backup.authorizedFolderAutoMirror.v1"
    private static let authorizedFolderLastSyncAtKey = "backup.authorizedFolderLastSyncAt.v1"
    private static let authorizedFolderRetentionCountKey = "backup.authorizedFolderRetentionCount.v1"

    private(set) var snapshots: [LocalBackupFileInfo] = []
    var lastStatusMessage: String?

    private(set) var authorizedFolderDisplayName: String = ""
    private(set) var hasAuthorizedFolder: Bool = false
    private(set) var lastExternalSyncAt: Date? = nil
    var autoMirrorToAuthorizedFolder: Bool = true {
        didSet {
            UserDefaults.standard.set(autoMirrorToAuthorizedFolder, forKey: Self.authorizedFolderAutoMirrorKey)
        }
    }
    var authorizedFolderRetentionCount: Int = defaultExternalFolderRetentionCount {
        didSet {
            let clamped = min(max(authorizedFolderRetentionCount, 1), Self.maxExternalFolderRetentionCount)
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
        authorizedFolderRetentionCount = storedKeep > 0
            ? min(max(storedKeep, 1), Self.maxExternalFolderRetentionCount)
            : Self.defaultExternalFolderRetentionCount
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
            let head = Self.readHeaderBytes(from: url, maxCount: LocalBackupCrypto.magicHeader.count + 20)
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

    nonisolated static func readHeaderBytes(from url: URL, maxCount: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxCount)) ?? Data()
    }

    private struct CapturedSnapshotInputs: Sendable {
        let label: String
        let trimmedPassword: String
        let deviceName: String
        let fullPayloadData: Data?
        let bookSourcesCount: Int
        let notesCount: Int
        let sessionsCount: Int
        let customThemesCount: Int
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

        let fullPayload = try? WebDAVSyncService.buildPayload(
            from: modelContext,
            themeManager: themeManager,
            defaults: defaults,
            includeInlineThemeAssets: true,
            scope: .all
        )
        let fullPayloadData = fullPayload.flatMap { try? encoder.encode($0) }

        return CapturedSnapshotInputs(
            label: label,
            trimmedPassword: password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            deviceName: UIDevice.current.name,
            fullPayloadData: fullPayloadData,
            bookSourcesCount: fullPayload?.bookSources.count ?? 0,
            notesCount: fullPayload?.notes.count ?? 0,
            sessionsCount: fullPayload?.readingSessions.count ?? 0,
            customThemesCount: fullPayload?.themes?.customPacks.count ?? 0,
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
        if let fullPayloadData = inputs.fullPayloadData {
            moduleFiles["full_payload.json"] = fullPayloadData
        }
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
                "themes": inputs.fullPayloadData != nil ? inputs.customThemesCount : inputs.themeIndex.count,
                "bookSources": inputs.bookSourcesCount,
                "notes": inputs.notesCount,
                "readingSessions": inputs.sessionsCount
            ],
            sha256Checksums: checksums,
            includedScope: .all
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

        if !inputs.trimmedPassword.isEmpty {
            let rawZipData = try Data(contentsOf: tempZipURL)
            let outputData = try LocalBackupCrypto.encrypt(rawZipData, password: inputs.trimmedPassword)
            try outputData.write(to: finalURL, options: .atomic)
        } else {
            if fileManager.fileExists(atPath: finalURL.path) {
                try fileManager.removeItem(at: finalURL)
            }
            try fileManager.moveItem(at: tempZipURL, to: finalURL)
        }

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

    /// Packs all reader state (including full v2 sources, notes, sessions, and custom themes) into a
    /// standard ZIP `.guanyebackup` (optionally AES-GCM encrypted) and enforces rolling retention.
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
        let captured = captureSnapshotInputs(
            label: label,
            password: password,
            modelContext: modelContext,
            settings: settings,
            themeManager: themeManager
        )
        let finalURL = try Self.writeSnapshotArchive(
            from: captured,
            backupsDirectory: dir,
            excludingFromPrune: excludingFromPrune,
            fileManager: fileManager
        )
        refreshSnapshots(in: dir, fileManager: fileManager)
        lastStatusMessage = "已创建时光机快照 \(finalURL.lastPathComponent)"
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
        let head = Self.readHeaderBytes(from: sourceURL, maxCount: 32)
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

        let finalByteCount: Int64
        if !inputs.trimmedPassword.isEmpty {
            let rawZipData = try Data(contentsOf: tempZipURL)
            let outputData = try LocalBackupCrypto.encrypt(rawZipData, password: inputs.trimmedPassword)
            try outputData.write(to: finalURL, options: .atomic)
            finalByteCount = Int64(outputData.count)
        } else {
            if fm.fileExists(atPath: finalURL.path) {
                try fm.removeItem(at: finalURL)
            }
            try fm.moveItem(at: tempZipURL, to: finalURL)
            let size = (try? finalURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            finalByteCount = Int64(size)
        }

        Self.pruneOldSnapshots(
            in: dir,
            keepLast: Self.maxRollingSnapshots,
            excludingURL: finalURL,
            fileManager: fm
        )
        return FullLocalBackupResult(
            fileURL: finalURL,
            fileSizeBytes: finalByteCount,
            includedLocalBooksCount: localBookZipFiles.count,
            skippedOversizedLocalBookTitles: skippedTitles
        )
    }
}
