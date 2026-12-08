import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewTXTRecoveryRegressionTests: XCTestCase {
    func testReimportedExactDirectoryCanRecoverEvenIfOldUUIDHasAnotherDirectory() throws {
        let source = try container()
        let target = try container()
        let text = "第一章 初见\n甲的正文。\n第二章 再会\n乙的正文。"
        let data = Data(text.utf8)
        let correctChapters = try TXTChapterScanner.scan(text, rule: .automatic)
        XCTAssertGreaterThan(correctChapters.count, 1, "前置：原书确有两个章节")
        let original = Book(title: "恢复原目录", sourceType: .localTXT, currentChapterIndex: 1,
            currentCharOffset: 4, totalChapters: correctChapters.count, lastReadAt: .distantFuture)
        source.mainContext.insert(original)
        for meta in correctChapters {
            source.mainContext.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: original))
        }
        _ = try LocalFileStorage.bookDirectory(for: original.id)
        let originalURL = LocalFileStorage.normalizedTXTURL(for: original.id)
        try data.write(to: originalURL)
        defer { try? FileManager.default.removeItem(at: originalURL.deletingLastPathComponent()) }
        try source.mainContext.save()
        let suite = "review2.txt.restore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let themeDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let themes = ThemeManager(defaults: defaults, storageDirectory: themeDirectory)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: themeDirectory)
        }
        let backup = try WebDAVSyncService.buildPayload(from: source.mainContext, themeManager: themes)
        let dto = try XCTUnwrap(backup.books.first)
        XCTAssertNotNil(dto.txtDirectoryIdentity)
        // The original UUID still exists, but its catalog has since been rebuilt with another rule.
        let changed = Book(id: original.id, title: original.title, sourceType: .localTXT, totalChapters: 1, lastReadAt: .distantPast)
        changed.txtChapterConfigurationData = try JSONEncoder().encode(TXTChapterConfiguration(rule: .custom("^第一章"), revision: UUID()))
        target.mainContext.insert(changed)
        let changedChapters = try TXTChapterScanner.scan(text, rule: .custom("^第一章"))
        XCTAssertEqual(changedChapters.count, 1, "Control: a valid custom rule creates the rebuilt directory")
        for meta in changedChapters {
            target.mainContext.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: changed))
        }
        // User follows the pending recovery instruction and imports the original file again.
        let reimported = Book(title: original.title, sourceType: .localTXT, totalChapters: correctChapters.count, lastReadAt: .distantPast)
        target.mainContext.insert(reimported)
        for meta in correctChapters {
            target.mainContext.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: reimported))
        }
        _ = try LocalFileStorage.bookDirectory(for: reimported.id)
        let reimportedURL = LocalFileStorage.normalizedTXTURL(for: reimported.id)
        try data.write(to: reimportedURL)
        defer { try? FileManager.default.removeItem(at: reimportedURL.deletingLastPathComponent()) }
        try target.mainContext.save()
        XCTAssertNotEqual(TXTDirectoryIdentity.current(for: changed), dto.txtDirectoryIdentity)
        XCTAssertEqual(TXTDirectoryIdentity.current(for: reimported), dto.txtDirectoryIdentity, "前置：新导入书籍具有完全一致的原文/目录/规则身份")
        XCTAssertEqual(WebDAVSyncService.matchingRestoreBook(dto, in: [changed, reimported])?.id, reimported.id,
            "旧UUID若目录不符，不能阻止恢复到唯一身份完全一致的新导入书")
        _ = try WebDAVSyncService.mergeRestore(backup, into: target.mainContext, themeManager: themes)
        XCTAssertEqual(reimported.currentChapterIndex, 1)
        XCTAssertEqual(reimported.currentCharOffset, 4)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 0,
            "已经有唯一正确原文件，不应继续留在无法恢复的隔离队列中")
    }

    private func container() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, PendingTXTRecovery.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }
}
