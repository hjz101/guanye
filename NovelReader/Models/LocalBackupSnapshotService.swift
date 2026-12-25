import CryptoKit
import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit
import ZIPFoundation

// MARK: - Snapshot Models

struct BackupSnapshotManifest: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let deviceName: String
    let createdAt: Date
    let label: String
    let isEncrypted: Bool
    let moduleCounts: [String: Int]
    let sha256Checksums: [String: String]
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

    var summaryText: String {
        "将恢复 \(booksToRestore) 本书进度、\(bookmarksToRestore) 条书签、\(templatesToRestore) 个模板、\(replaceRulesToRestore) 条净化规则"
    }
}

struct BackupRestoreSummary: Sendable, Equatable {
    let safetyPointURL: URL
    let restoredBooksCount: Int
    let restoredBookmarksCount: Int
    let restoredReplaceRulesCount: Int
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

    private(set) var snapshots: [LocalBackupFileInfo] = []
    private(set) var lastStatusMessage: String?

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
            let savedName = await Task.detached(priority: .utility) { () -> String? in
                guard let url = try? Self.writeSnapshotArchive(from: captured, backupsDirectory: dir, excludingFromPrune: nil) else {
                    return nil
                }
                return url.lastPathComponent
            }.value
            if let savedName {
                defaults.set(todayKey, forKey: Self.lastAutoBackupDayKey)
                self.refreshSnapshots(in: dir)
                self.lastStatusMessage = "已创建时光机快照 \(savedName)"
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

    /// Copies an externally shared `.guanyebackup` file into `Documents/Backups/` after validating safety.
    func importExternalBackupFile(
        from sourceURL: URL,
        backupsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let dir = backupsDirectory ?? Self.defaultBackupsDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let cleanName = sourceURL.lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        let destName = cleanName.lowercased().hasSuffix(".\(Self.fileExtension)")
            ? cleanName
            : "\(cleanName).\(Self.fileExtension)"
        let destination = dir.appendingPathComponent(destName)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: sourceURL, to: destination)
        refreshSnapshots(in: dir, fileManager: fileManager)
        return destination
    }

    // MARK: - Preview & Verified Restore

    /// Decrypts (if needed), runs path-traversal preflight, validates all SHA-256 checksums,
    /// and returns a pre-restore diff preview without mutating any app state.
    func previewRestore(
        from backupURL: URL,
        password: String? = nil,
        fileManager: FileManager = .default
    ) throws -> BackupRestoreDiffPreview {
        let extracted = try extractAndVerify(from: backupURL, password: password, fileManager: fileManager)
        return BackupRestoreDiffPreview(
            fileURL: backupURL,
            manifest: extracted.manifest,
            booksToRestore: extracted.manifest.moduleCounts["books"] ?? extracted.booksPayload.books.count,
            bookmarksToRestore: extracted.manifest.moduleCounts["bookmarks"] ?? extracted.booksPayload.bookmarks.count,
            templatesToRestore: extracted.manifest.moduleCounts["templates"] ?? 0,
            replaceRulesToRestore: extracted.manifest.moduleCounts["replaceRules"] ?? extracted.replaceRules.count,
            highlightRulesToRestore: extracted.manifest.moduleCounts["highlightRules"] ?? 0
        )
    }

    /// Restores a verified snapshot, automatically taking a pre-restore safety-point snapshot first.
    func restoreSnapshot(
        from backupURL: URL,
        password: String? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        themeManager: ThemeManager,
        backupsDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> BackupRestoreSummary {
        let extracted = try extractAndVerify(from: backupURL, password: password, fileManager: fileManager)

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

        // 1. Restore matching book progress & status
        let existingBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let booksByID = Dictionary(uniqueKeysWithValues: existingBooks.map { ($0.id, $0) })
        var restoredBooks = 0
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

        // 2. Restore bookmarks for existing books (deduped by ID)
        let existingBookmarks = (try? modelContext.fetch(FetchDescriptor<Bookmark>())) ?? []
        let existingBookmarkIDs = Set(existingBookmarks.map(\.id))
        var restoredBookmarks = 0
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

        // 3. Restore replace rules (deduped by ID)
        let existingRules = (try? modelContext.fetch(FetchDescriptor<ReplaceRule>())) ?? []
        let existingRuleIDs = Set(existingRules.map(\.id))
        var restoredRules = 0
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

        // 4. Restore review side-table, reader settings & auxiliary JSON stores (syncing live singletons)
        BookReviewMetaStore.shared.replaceAll(extracted.booksPayload.reviewMeta)
        let defaults = UserDefaults.standard
        if let codexData = extracted.codexData {
            defaults.set(codexData, forKey: "worldbuilding.codex.entries.v1")
            WorldbuildingCodexStore.shared.reloadFromDefaults()
        }
        if let highlightData = extracted.highlightData {
            defaults.set(highlightData, forKey: "reader.highlightRules.v1")
            HighlightRuleStore.shared.reloadFromDefaults()
        }
        if let templatesData = extracted.templatesData {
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
        if let privateData = extracted.privateShelfData,
           let idStrings = try? JSONDecoder().decode([String].self, from: privateData) {
            for raw in idStrings {
                if let uuid = UUID(uuidString: raw) {
                    PrivateBookshelfStore.shared.hide(uuid)
                }
            }
        }
        if let dwellData = extracted.chapterDwellData {
            ChapterDwellHeatStore.shared.restoreFromBackupData(dwellData)
        }
        if let studyNotesData = extracted.studyNotesBundleData {
            ChapterStudyNotesStore.shared.restoreFromBackupBundleData(studyNotesData)
        }
        if let featurePrefsData = extracted.featurePrefsData {
            Self.restoreFeaturePrefsData(featurePrefsData, defaults: defaults)
        }
        if let aiBundleData = extracted.aiCompanionBundleData {
            Self.restoreAICompanionBundleData(aiBundleData)
        }
        if let s = extracted.readerSettings {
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

        lastStatusMessage = "已恢复快照（已自动留存安全点）"
        return BackupRestoreSummary(
            safetyPointURL: safetyURL,
            restoredBooksCount: restoredBooks,
            restoredBookmarksCount: restoredBookmarks,
            restoredReplaceRulesCount: restoredRules
        )
    }

    private struct ExtractedSnapshot {
        let manifest: BackupSnapshotManifest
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
            let fileData = try? Data(contentsOf: targetURL) else {
                throw LocalBackupError.invalidArchive("校验清单路径无效：\(relPath)")
            }
            let actualHex = LocalBackupCrypto.sha256Hex(of: fileData)
            guard actualHex == expectedHex else {
                throw LocalBackupError.checksumMismatch(relPath)
            }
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

        return ExtractedSnapshot(
            manifest: manifest,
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
            aiCompanionBundleData: aiCompanionBundleData
        )
    }
}

// MARK: - Standalone Local Time Machine View

struct LocalBackupTimeMachineView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var service = LocalBackupSnapshotService.shared
    @State private var backupPassword = ""
    @State private var restorePassword = ""
    @State private var pendingPreview: BackupRestoreDiffPreview?
    @State private var passwordPromptTarget: LocalBackupFileInfo?
    @State private var alertMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                createSnapshotCard
                snapshotListCard
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("本地时光机快照")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            service.refreshSnapshots()
        }
        .alert("时光机提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .alert("输入解密口令", isPresented: Binding(
            get: { passwordPromptTarget != nil },
            set: { if !$0 { passwordPromptTarget = nil; restorePassword = "" } }
        )) {
            SecureField("请输入备份口令", text: $restorePassword)
            Button("取消", role: .cancel) {
                passwordPromptTarget = nil
                restorePassword = ""
            }
            Button("验证并预览") {
                if let item = passwordPromptTarget {
                    previewBackup(item, password: restorePassword)
                }
                passwordPromptTarget = nil
            }
        } message: {
            Text("该 `.guanyebackup` 快照使用 AES-GCM 加密，请输入口令查看差异预览。")
        }
        .confirmationDialog(
            "确认恢复时光机快照？",
            isPresented: Binding(
                get: { pendingPreview != nil },
                set: { if !$0 { pendingPreview = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let preview = pendingPreview {
                Button("创建安全点并立即恢复") {
                    do {
                        let summary = try service.restoreSnapshot(
                            from: preview.fileURL,
                            password: restorePassword.isEmpty ? nil : restorePassword,
                            modelContext: modelContext,
                            settings: settings,
                            themeManager: themeManager
                        )
                        restorePassword = ""
                        pendingPreview = nil
                        alertMessage = "恢复完成：已同步 \(summary.restoredBooksCount) 本书进度、\(summary.restoredBookmarksCount) 条书签、\(summary.restoredReplaceRulesCount) 条净化规则，并自动保存了安全点快照。"
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
            }
            Button("取消", role: .cancel) {
                pendingPreview = nil
                restorePassword = ""
            }
        } message: {
            if let preview = pendingPreview {
                Text("\(preview.summaryText)\n恢复前将自动为当前状态创建安全点快照。")
            }
        }
    }

    private var createSnapshotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("创建全量快照（.guanyebackup）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
            }

            Text("打包书架进度、书签、评分短评、净化规则、高亮规则、详情页模板与排版设置，自动滚动保留最近 5 份。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            SecureField("可选：设置 AES-GCM 加密口令（留空不加密）", text: $backupPassword)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                do {
                    let url = try service.createSnapshot(
                        label: "manual",
                        password: backupPassword.isEmpty ? nil : backupPassword,
                        modelContext: modelContext,
                        settings: settings,
                        themeManager: themeManager
                    )
                    backupPassword = ""
                    alertMessage = "已生成快照：\(url.lastPathComponent)"
                } catch {
                    alertMessage = error.localizedDescription
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "externaldrive.badge.plus")
                    Text("立即创建快照")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var snapshotListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("本地快照列表（最多保留 5 份）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(service.snapshots.count) 份")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            if service.snapshots.isEmpty {
                Text("暂无本地快照，点击上方按钮即可创建第一份时光机存档。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(.vertical, 8)
            } else {
                ForEach(service.snapshots) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.isEncrypted ? "lock.doc.fill" : "doc.zipper")
                            .font(.subheadline)
                            .foregroundStyle(palette.accent)
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.fileName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text("\(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: item.fileSizeBytes, countStyle: .file))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkSecondary)
                        }

                        Spacer(minLength: 8)

                        Button("预览恢复") {
                            if item.isEncrypted {
                                passwordPromptTarget = item
                            } else {
                                previewBackup(item, password: nil)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(minWidth: 64, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                    }
                    if item.id != service.snapshots.last?.id {
                        Divider().opacity(0.25)
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func previewBackup(_ item: LocalBackupFileInfo, password: String?) {
        do {
            pendingPreview = try service.previewRestore(from: item.url, password: password)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}
