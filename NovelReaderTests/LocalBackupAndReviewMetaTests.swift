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
}
