import Foundation
import SwiftData
import Testing
import ZIPFoundation
@testable import NovelReader

@Suite("M8 书单扩展状态、断更预警与本地时光机快照")
struct LocalBackupAndReviewMetaTests {

    @Test("BookReadingStatus 包含封神与弃坑状态")
    func extendedReadingStatuses() {
        #expect(BookReadingStatus.allCases.contains(.masterpiece))
        #expect(BookReadingStatus.allCases.contains(.dropped))
        #expect(BookReadingStatus.masterpiece.displayName == "封神")
        #expect(BookReadingStatus.dropped.displayName == "弃坑")
    }

    @Test("BookReviewMetaStore 评分短评持久化与 30 天断更预警")
    @MainActor
    func reviewMetaAndHiatusDetection() {
        let suiteName = "BookReviewMetaTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BookReviewMetaStore(defaults: defaults)
        let book = Book(
            title: "长夜余火",
            author: "爱潜水的乌贼",
            sourceType: .legadoSource
        )
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Rating clamping & short review
        store.update(bookID: book.id, starRating: 9, shortReview: "  设定严谨，伏笔回收精彩  ")
        #expect(store.meta(for: book.id).starRating == 5)
        #expect(store.meta(for: book.id).shortReview == "设定严谨，伏笔回收精彩")

        // 20 days ago -> not hiatus
        book.lastChapterDiscoveredAt = now.addingTimeInterval(-20 * 86_400)
        #expect(!store.isHiatus(book: book, now: now))

        // 35 days ago -> triggers hiatus (> 30 days)
        book.lastChapterDiscoveredAt = now.addingTimeInterval(-35 * 86_400)
        #expect(store.isHiatus(book: book, now: now))
        #expect(store.hiatusBadgeText(for: book, now: now) == "断更预警")

        // Finished or dropped books never trigger hiatus
        book.readingStatus = .finished
        #expect(!store.isHiatus(book: book, now: now))
        book.readingStatus = .dropped
        #expect(!store.isHiatus(book: book, now: now))
    }

    @Test("本地时光机快照创建、SHA-256 校验、AES-GCM 加密与滚动保留最近 5 份")
    @MainActor
    func snapshotCreateEncryptPreviewAndRollingRetention() throws {
        let fm = FileManager.default
        let backupsDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeBackupsTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: backupsDir) }

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Book.self, Chapter.self, Bookmark.self, ReplaceRule.self,
            configurations: config
        )
        let ctx = container.mainContext

        let book = Book(title: "雪中悍刀行", author: "烽火戏诸侯", sourceType: .localTXT, currentChapterIndex: 12, currentCharOffset: 420)
        book.readingStatus = .masterpiece
        ctx.insert(book)
        ctx.insert(Bookmark(chapterIndex: 12, chapterTitle: "第十二章", charOffset: 420, excerpt: "天不生我李淳罡", note: "名场面", book: book))
        ctx.insert(ReplaceRule(name: "去广告", pattern: "求月票", replacement: ""))
        try ctx.save()

        let service = LocalBackupSnapshotService()
        let settings = ReaderSettingsStore()
        let themeManager = ThemeManager.shared

        // 1. Plain snapshot + preview verification
        let plainURL = try service.createSnapshot(
            label: "unit_plain",
            password: nil,
            modelContext: ctx,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDir
        )
        #expect(plainURL.pathExtension == "guanyebackup")

        let preview = try service.previewRestore(from: plainURL)
        #expect(preview.booksToRestore == 1)
        #expect(preview.bookmarksToRestore == 1)
        #expect(preview.replaceRulesToRestore == 1)
        #expect(!preview.manifest.isEncrypted)

        // 2. AES-GCM encrypted snapshot: wrong password fails, right password succeeds
        let encURL = try service.createSnapshot(
            label: "unit_enc",
            password: "my-secret-passphrase",
            modelContext: ctx,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDir
        )
        #expect(throws: LocalBackupError.self) {
            _ = try service.previewRestore(from: encURL, password: "wrong-password")
        }
        let encPreview = try service.previewRestore(from: encURL, password: "my-secret-passphrase")
        #expect(encPreview.manifest.isEncrypted)
        #expect(encPreview.booksToRestore == 1)

        // 3. Rolling retention keeps at most 5 snapshots
        for i in 0..<5 {
            _ = try service.createSnapshot(
                label: "roll_\(i)",
                password: nil,
                modelContext: ctx,
                settings: settings,
                themeManager: themeManager,
                backupsDirectory: backupsDir
            )
        }
        let remaining = LocalBackupSnapshotService.listSnapshots(in: backupsDir)
        #expect(remaining.count == LocalBackupSnapshotService.maxRollingSnapshots)
    }

    @Test("含路径穿越条目的恶意 .guanyebackup 压缩包被安全拦截")
    @MainActor
    func maliciousTraversalBackupIsRejected() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeBadBackup_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let badBackupURL = tempDir.appendingPathComponent("evil.guanyebackup")
        let archive = try Archive(url: badBackupURL, accessMode: .create)
        let payload = Data("evil".utf8)
        try archive.addEntry(
            with: "../escape.json",
            type: .file,
            uncompressedSize: Int64(payload.count),
            compressionMethod: .none
        ) { position, size in
            let start = Int(position)
            return payload.subdata(in: start..<min(start + size, payload.count))
        }

        let service = LocalBackupSnapshotService()
        #expect(throws: Error.self) {
            _ = try service.previewRestore(from: badBackupURL)
        }
    }

    @Test("全量本地备份（含书源、笔记、本地书原文件、去敏 TTS）加密导出、校验恢复与删除")
    @MainActor
    func fullLocalBackupRoundTripWithLocalBookFilesAndDelete() async throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeFullLocalBackupTest_\(UUID().uuidString)", isDirectory: true)
        let backupsDir = rootDir.appendingPathComponent("Backups", isDirectory: true)
        let srcBooksRoot = rootDir.appendingPathComponent("SrcBooks", isDirectory: true)
        let dstBooksRoot = rootDir.appendingPathComponent("DstBooks", isDirectory: true)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: srcBooksRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstBooksRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        let suiteName = "FullLocalBackupTTS.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var ttsProfile = CustomHTTPTTSConfig(name: "测试语音源", urlTemplate: "https://example.com/tts")
        ttsProfile.headersJSON = #"{"Authorization":"Bearer super-secret-key"}"#
        defaults.set(try JSONEncoder().encode([ttsProfile]), forKey: "tts.engine.customHTTP.profiles")
        defaults.set("edgeTTS", forKey: "tts.engine.active")

        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        let srcContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let srcCtx = srcContainer.mainContext

        let book = Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .localTXT, currentChapterIndex: 5, currentCharOffset: 120)
        srcCtx.insert(book)
        srcCtx.insert(BookSourceRecord(
            sourceURL: "https://source.example.com",
            name: "测试书源",
            groupName: "玄幻",
            rawJSON: #"{"bookSourceUrl":"https://source.example.com","bookSourceName":"测试书源"}"#
        ))
        srcCtx.insert(LocalReaderNote(
            bookID: book.id,
            chapterIndex: 5,
            paragraphIndex: 2,
            paragraphExcerpt: "赞美愚者",
            content: "重要伏笔",
            bookTitle: book.title,
            chapterTitle: "第五章"
        ))
        srcCtx.insert(ReplaceRule(name: "净化水印", pattern: "盗版网", replacement: ""))
        try srcCtx.save()

        // Create a real local book file under srcBooksRoot/<bookID>/novel.txt
        let bookDir = srcBooksRoot.appendingPathComponent(book.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: bookDir, withIntermediateDirectories: true)
        let originalContent = Data("第一章 绯红\n痛！好痛！\n".utf8)
        try originalContent.write(to: bookDir.appendingPathComponent("novel.txt"))

        let service = LocalBackupSnapshotService()
        let settings = ReaderSettingsStore()
        let themeManager = ThemeManager.shared

        let result = try await service.createFullBackupAsync(
            scope: .all,
            label: "full_test",
            password: "local-backup-pass",
            modelContext: srcCtx,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDir,
            localBooksRoot: srcBooksRoot,
            defaults: defaults
        )
        #expect(result.includedLocalBooksCount == 1)
        #expect(result.fileSizeBytes > 0)

        // Verify FileDocument streams from disk cleanly
        let doc = LocalBackupFileDocument(fileURL: result.fileURL)
        #expect(doc.fileURL == result.fileURL)

        // Preview with right password
        let preview = try service.previewRestore(from: result.fileURL, password: "local-backup-pass")
        #expect(preview.hasFullPayload)
        #expect(preview.booksToRestore == 1)
        #expect(preview.bookSourcesToRestore == 1)
        #expect(preview.notesToRestore == 1)
        #expect(preview.localBooksToRestore == 1)

        // Restore into a completely fresh ModelContainer + empty local books root
        let dstContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let dstCtx = dstContainer.mainContext

        let dstSuiteName = "FullLocalBackupTTSRestore.\(UUID().uuidString)"
        let dstDefaults = UserDefaults(suiteName: dstSuiteName)!
        defer { dstDefaults.removePersistentDomain(forName: dstSuiteName) }

        let summary = try service.restoreSnapshot(
            from: result.fileURL,
            password: "local-backup-pass",
            modelContext: dstCtx,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDir,
            localBooksRoot: dstBooksRoot,
            defaults: dstDefaults
        )
        #expect(summary.restoredBooksCount >= 1)
        #expect(summary.restoredBookSourcesCount == 1)
        #expect(summary.restoredNotesCount == 1)
        #expect(summary.restoredLocalBooksCount == 1)

        // Verify non-secret TTS profile restored and secret Authorization header was stripped
        #expect(dstDefaults.string(forKey: "tts.engine.active") == "edgeTTS")
        let restoredProfilesData = try #require(dstDefaults.data(forKey: "tts.engine.customHTTP.profiles"))
        let restoredProfiles = try JSONDecoder().decode([CustomHTTPTTSConfig].self, from: restoredProfilesData)
        #expect(restoredProfiles.count == 1)
        #expect(restoredProfiles.first?.name == "测试语音源")
        #expect(restoredProfiles.first?.headersJSON == "")

        let restoredNovelURL = dstBooksRoot
            .appendingPathComponent(book.id.uuidString, isDirectory: true)
            .appendingPathComponent("novel.txt")
        #expect((try? Data(contentsOf: restoredNovelURL)) == originalContent)

        let restoredSources = try dstCtx.fetch(FetchDescriptor<BookSourceRecord>())
        #expect(restoredSources.count == 1)
        #expect(restoredSources.first?.name == "测试书源")

        // Verify single snapshot deletion works cleanly
        if let snapInfo = service.snapshots.first(where: { $0.fileName == result.fileURL.lastPathComponent }) {
            try service.deleteSnapshot(snapInfo, backupsDirectory: backupsDir)
            #expect(!fm.fileExists(atPath: result.fileURL.path))
        } else {
            Issue.record("Expected created backup snapshot to be listed")
        }
    }

    @Test("授权本地备份目录书签持久化、自动镜像写入与滚动保留")
    @MainActor
    func authorizedFolderBookmarkMirrorAndRetention() async throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeAuthFolderTest_\(UUID().uuidString)", isDirectory: true)
        let extDir = rootDir.appendingPathComponent("MyBackupFolder", isDirectory: true)
        let srcDir = rootDir.appendingPathComponent("Src", isDirectory: true)
        try fm.createDirectory(at: extDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        let suiteName = "AuthFolderTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = LocalBackupSnapshotService(defaults: defaults)
        #expect(!service.hasAuthorizedFolder)

        try service.authorizeExternalBackupFolder(extDir, defaults: defaults)
        #expect(service.hasAuthorizedFolder)
        #expect(service.authorizedFolderDisplayName == "MyBackupFolder")
        service.authorizedFolderRetentionCount = 2

        // Mirror 3 snapshots into external directory and ensure only newest 2 are retained
        for idx in 1...3 {
            let srcFile = srcDir.appendingPathComponent("guanye_test_\(idx).guanyebackup")
            try Data("PK\u{03}\u{04}dummy_\(idx)".utf8).write(to: srcFile)
            _ = try await service.syncFileToAuthorizedFolderAsync(srcFile, defaults: defaults)
            try await Task.sleep(for: .milliseconds(30))
        }

        let mirrored = LocalBackupSnapshotService.listSnapshots(in: extDir)
        #expect(mirrored.count == 2)
        #expect(service.lastExternalSyncAt != nil)

        service.clearAuthorizedBackupFolder(defaults: defaults)
        #expect(!service.hasAuthorizedFolder)
        #expect(service.authorizedFolderDisplayName.isEmpty)
    }

    @Test("拒绝未知高版本 manifest.schemaVersion == 999，且 LocalBackupCrypto.encryptFile 与 decrypt 字节级完全互通")
    @MainActor
    func rejectsUnsupportedManifestSchemaVersionAndStreamsFileEncryption() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeSchemaAndCryptoTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Build a syntactically valid archive with manifest.schemaVersion == 999
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let booksData = try encoder.encode(BackupBooksProgressPayload(books: [], bookmarks: [], reviewMeta: [:]))
        let futureManifest = BackupSnapshotManifest(
            schemaVersion: 999,
            deviceName: "FuturePhone",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            label: "future_v999",
            isEncrypted: false,
            moduleCounts: ["books": 0],
            sha256Checksums: [
                "books_progress.json": LocalBackupCrypto.sha256Hex(of: booksData)
            ]
        )
        let manifestData = try encoder.encode(futureManifest)
        let futureArchiveURL = tempDir.appendingPathComponent("future_999.guanyebackup")
        let archive = try Archive(url: futureArchiveURL, accessMode: .create)
        for (path, payload) in [("manifest.json", manifestData), ("books_progress.json", booksData)] {
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(payload.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                return payload.subdata(in: start..<min(start + size, payload.count))
            }
        }

        let service = LocalBackupSnapshotService()
        #expect(throws: LocalBackupError.self) {
            _ = try service.previewRestore(from: futureArchiveURL)
        }

        let container = try ModelContainer(
            for: Book.self, Chapter.self, Bookmark.self, ReplaceRule.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        #expect(throws: LocalBackupError.self) {
            _ = try service.restoreSnapshot(
                from: futureArchiveURL,
                modelContext: container.mainContext,
                settings: ReaderSettingsStore(),
                themeManager: ThemeManager.shared,
                backupsDirectory: tempDir,
                createSafetyPoint: false
            )
        }

        // 2. Verify LocalBackupCrypto.encryptFile streams GYBKENC1 envelope and round-trips with LocalBackupCrypto.decrypt & decryptFile
        let plainBytes = Data((0..<65_537).map { UInt8($0 & 0xFF) })
        let plainURL = tempDir.appendingPathComponent("raw_payload.zip")
        let encURL = tempDir.appendingPathComponent("encrypted.guanyebackup")
        let decURL = tempDir.appendingPathComponent("decrypted.zip")
        try plainBytes.write(to: plainURL)

        let writtenBytes = try LocalBackupCrypto.encryptFile(at: plainURL, to: encURL, password: "stream-roundtrip-pass")
        let envelopeOnDisk = try Data(contentsOf: encURL, options: [.mappedIfSafe])
        #expect(writtenBytes == Int64(envelopeOnDisk.count))
        #expect(LocalBackupCrypto.isEncryptedEnvelope(envelopeOnDisk))
        // 8-byte magic + 16-byte salt + 12-byte nonce + ciphertext + 16-byte tag
        #expect(envelopeOnDisk.count == plainBytes.count + 52)

        let decryptedFromMemory = try LocalBackupCrypto.decrypt(envelopeOnDisk, password: "stream-roundtrip-pass")
        #expect(decryptedFromMemory == plainBytes)

        try LocalBackupCrypto.decryptFile(at: encURL, to: decURL, password: "stream-roundtrip-pass")
        #expect((try Data(contentsOf: decURL)) == plainBytes)

        // Also verify in-memory LocalBackupCrypto.encrypt output decrypts identically via slice-based decrypt
        let inMemoryEnvelope = try LocalBackupCrypto.encrypt(plainBytes, password: "stream-roundtrip-pass")
        #expect(try LocalBackupCrypto.decrypt(inMemoryEnvelope, password: "stream-roundtrip-pass") == plainBytes)
    }
}
