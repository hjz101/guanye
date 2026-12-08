import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewTXTRecoveryBoundaryTests: XCTestCase {
    func testFilenameMatchDoesNotHideTheUniqueExactTXTDirectory() throws {
        let fixture = try Fixture()
        fixture.original.bookURL = "original.txt"
        fixture.wrong.bookURL = "original.txt"
        fixture.correct.bookURL = "reimported.txt"
        let dto = try XCTUnwrap(WebDAVSyncService.buildPayload(from: fixture.source.mainContext).books.first)
        XCTAssertEqual(WebDAVSyncService.matchingRestoreBook(dto, in: [fixture.wrong, fixture.correct])?.id, fixture.correct.id)
    }

    func testAmbiguousExactTXTDirectoriesStayPendingDespiteAFilenameMatch() throws {
        let fixture = try Fixture()
        let other = try fixture.addMatchingBook(filename: "other.txt")
        fixture.original.bookURL = "original.txt"
        fixture.correct.bookURL = "original.txt"
        let dto = try XCTUnwrap(WebDAVSyncService.buildPayload(from: fixture.source.mainContext).books.first)
        XCTAssertNil(WebDAVSyncService.matchingRestoreBook(dto, in: [fixture.wrong, fixture.correct, other]),
            "文件名不能替代重导入文件的唯一完整目录身份")
    }

    func testMatchingOriginalUUIDStillWinsOverASecondExactTXTDirectory() throws {
        let fixture = try Fixture()
        let dto = try XCTUnwrap(WebDAVSyncService.buildPayload(from: fixture.source.mainContext).books.first)
        XCTAssertEqual(WebDAVSyncService.matchingRestoreBook(dto, in: [fixture.correct, fixture.original])?.id, fixture.original.id)
    }

    func testMismatchedOriginalUUIDDoesNotRestoreIntoAnyOtherAmbiguousCandidate() throws {
        let fixture = try Fixture()
        fixture.wrong.id = fixture.original.id
        let other = try fixture.addMatchingBook(filename: "other.txt")
        let dto = try XCTUnwrap(WebDAVSyncService.buildPayload(from: fixture.source.mainContext).books.first)
        XCTAssertNil(WebDAVSyncService.matchingRestoreBook(dto, in: [fixture.wrong, fixture.correct, other]))
        let backup = try WebDAVSyncService.buildPayload(from: fixture.source.mainContext)
        _ = try WebDAVSyncService.mergeRestore(backup, into: fixture.target.mainContext)
        XCTAssertEqual(fixture.correct.currentCharOffset, 0)
        XCTAssertEqual(other.currentCharOffset, 0)
        XCTAssertEqual(try fixture.target.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 1)
    }

    func testMismatchedOriginalUUIDPreservesShelfMetadataWhileQuarantiningPositions() throws {
        let fixture = try Fixture()
        fixture.target.mainContext.delete(fixture.correct)
        fixture.wrong.id = fixture.original.id
        fixture.original.isPinned = true
        fixture.original.shelfGroup = "待整理"
        fixture.source.mainContext.insert(Bookmark(chapterIndex: 1, chapterTitle: "第二章 再会", charOffset: 4,
            excerpt: "不应写入错误目录", book: fixture.original, positionKind: .textUTF16))
        fixture.source.mainContext.insert(LocalReaderNote(bookID: fixture.original.id, chapterIndex: 1,
            paragraphIndex: 0, content: "待核对的批注"))
        try fixture.source.mainContext.save()
        try fixture.target.mainContext.save()
        let backup = try WebDAVSyncService.buildPayload(from: fixture.source.mainContext)
        let dto = try XCTUnwrap(backup.books.first)

        XCTAssertNil(WebDAVSyncService.matchingRestoreBook(dto, in: [fixture.wrong]))
        _ = try WebDAVSyncService.mergeRestore(backup, into: fixture.target.mainContext)

        XCTAssertTrue(fixture.wrong.isPinned, "书架元数据不依赖 TXT 章节位置")
        XCTAssertEqual(fixture.wrong.shelfGroup, "待整理")
        XCTAssertEqual(fixture.wrong.currentChapterIndex, 0)
        XCTAssertEqual(fixture.wrong.currentCharOffset, 0)
        XCTAssertEqual(fixture.wrong.lastReadAt, .distantPast)
        XCTAssertTrue(fixture.wrong.bookmarks.isEmpty)
        XCTAssertEqual(try fixture.target.mainContext.fetchCount(FetchDescriptor<LocalReaderNote>()), 0)
        XCTAssertEqual(try fixture.target.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 1)
    }

    @MainActor
    private final class Fixture {
        let source: ModelContainer
        let target: ModelContainer
        let original: Book
        let wrong: Book
        let correct: Book
        private var localIDs: [UUID] = []
        private let data = Data("第一章 初见\n甲的正文。\n第二章 再会\n乙的正文。".utf8)

        init() throws {
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, PendingTXTRecovery.self])
            source = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            target = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            original = Book(title: "TXT 恢复身份边界", sourceType: .localTXT, currentChapterIndex: 1, currentCharOffset: 4, lastReadAt: .distantFuture)
            wrong = Book(title: original.title, sourceType: .localTXT, lastReadAt: .distantPast)
            correct = Book(title: original.title, sourceType: .localTXT, lastReadAt: .distantPast)
            try populate(original, in: source.mainContext, rule: .automatic)
            try populate(wrong, in: target.mainContext, rule: .custom("^第一章"))
            try populate(correct, in: target.mainContext, rule: .automatic)
        }

        func addMatchingBook(filename: String) throws -> Book {
            let book = Book(title: original.title, sourceType: .localTXT, bookURL: filename, lastReadAt: .distantPast)
            try populate(book, in: target.mainContext, rule: .automatic)
            return book
        }

        private func populate(_ book: Book, in context: ModelContext, rule: TXTChapterRule) throws {
            context.insert(book)
            let metas = try TXTChapterScanner.scan(String(decoding: data, as: UTF8.self), rule: rule)
            if rule != .automatic {
                book.txtChapterConfigurationData = try JSONEncoder().encode(TXTChapterConfiguration(rule: rule, revision: UUID()))
            }
            book.totalChapters = metas.count
            for meta in metas {
                context.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book))
            }
            _ = try LocalFileStorage.bookDirectory(for: book.id)
            try data.write(to: LocalFileStorage.normalizedTXTURL(for: book.id))
            localIDs.append(book.id)
            try context.save()
        }

        deinit {
            for id in localIDs {
                let directory = LocalFileStorage.normalizedTXTURL(for: id).deletingLastPathComponent()
                try? FileManager.default.removeItem(at: directory)
            }
        }
    }
}
