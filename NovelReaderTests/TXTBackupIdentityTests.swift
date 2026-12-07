import XCTest
import SwiftData
@testable import NovelReader

@MainActor final class TXTBackupIdentityTests: XCTestCase {
    private func container() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, PendingTXTRecovery.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    func testV4MatchingDirectoryRestoresConfigurationAndAllExplicitTypesWithoutDuplicates() throws {
        let source = try container()
        let book = Book(title: "同目录😀", sourceType: .localTXT, currentChapterIndex: 1, currentCharOffset: 11, totalChapters: 2, lastReadAt: .distantFuture)
        source.mainContext.insert(book)
        let data = Data("Part A\n甲😀\nPart B\n乙😀".utf8)
        let configuration = TXTChapterConfiguration(rule: .custom("^Part [AB]$"), revision: UUID())
        book.txtChapterConfigurationData = try JSONEncoder().encode(configuration)
        let chapters = try TXTChapterScanner.scan(String(decoding: data, as: UTF8.self), rule: configuration.rule)
        for meta in chapters { source.mainContext.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book)) }
        let mark = Bookmark(chapterIndex: 1, chapterTitle: "Part B", charOffset: 1, excerpt: "朗读标记", createdAt: Date(timeIntervalSince1970: 1234), book: book, positionKind: .ttsParagraph)
        source.mainContext.insert(mark)
        source.mainContext.insert(Bookmark(chapterIndex: 0, chapterTitle: "Part A", charOffset: 9, excerpt: "正文书签", book: book, positionKind: .textUTF16))
        let session = ReadingSession(bookID: book.id, bookTitle: book.title, dayKey: "2024-02-29", durationSeconds: 31, activityKind: .listening)
        source.mainContext.insert(session)
        let note = LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 0, content: "保留墨色", highlightColorHex: "#B83D2B")
        source.mainContext.insert(note)
        _ = try LocalFileStorage.bookDirectory(for: book.id)
        let file = LocalFileStorage.normalizedTXTURL(for: book.id)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try source.mainContext.save()
        let payload = try JSONDecoder().decode(NovelReaderBackupPayload.self, from: JSONEncoder().encode(WebDAVSyncService.buildPayload(from: source.mainContext)))
        XCTAssertEqual(payload.books.first?.txtChapterConfiguration, configuration)
        XCTAssertEqual(payload.readingSessions.first?.activityKindRaw, "listening")
        let target = try container()
        let local = Book(id: book.id, title: book.title, sourceType: .localTXT, totalChapters: 2, lastReadAt: .distantPast)
        local.txtChapterConfigurationData = try JSONEncoder().encode(TXTChapterConfiguration(rule: configuration.rule, revision: UUID()))
        target.mainContext.insert(local)
        for meta in chapters { target.mainContext.insert(Chapter(index: meta.index, title: meta.title, byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: local)) }
        let oldMark = Bookmark(id: mark.id, chapterIndex: 1, chapterTitle: "Part B", charOffset: 1, excerpt: mark.excerpt, createdAt: mark.createdAt, book: local)
        target.mainContext.insert(oldMark)
        let oldSession = ReadingSession(id: session.id, bookID: local.id, bookTitle: local.title, dayKey: session.dayKey, durationSeconds: 31)
        target.mainContext.insert(oldSession)
        try target.mainContext.save()
        _ = try WebDAVSyncService.mergeRestore(payload, into: target.mainContext)
        _ = try WebDAVSyncService.mergeRestore(payload, into: target.mainContext)
        XCTAssertEqual(local.currentChapterIndex, 1)
        XCTAssertEqual(local.currentCharOffset, 11)
        XCTAssertEqual(local.txtChapterConfiguration, configuration)
        XCTAssertEqual(local.bookmarks.count, 2)
        XCTAssertEqual(oldMark.positionKind, .ttsParagraph)
        XCTAssertEqual(oldMark.createdAt, mark.createdAt)
        XCTAssertEqual(oldSession.activityKind, .listening)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<ReadingSession>()), 1)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 0)
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<LocalReaderNote>()).first?.id, note.id)
    }

    func testSnapshotMergeRetainsExplicitActivityWhenLongerLegacyCopyHasNoType() throws {
        let id = UUID(), bookID = UUID()
        let typed = ReadingSessionBackupDTO(id: id, bookID: bookID, bookTitle: "同书", dayKey: "2024-02-29", durationSeconds: 30, recordedAt: .now, activityKindRaw: "reading", startedAt: Date(timeIntervalSince1970: 1234))
        let legacy = ReadingSessionBackupDTO(id: id, bookID: bookID, bookTitle: "同书", dayKey: "2024-02-29", durationSeconds: 31, recordedAt: .now)
        let local = NovelReaderBackupPayload(schemaVersion: 4, exportedAt: .now, books: [], bookSources: [], replaceRules: [], readingSessions: [typed])
        let remote = NovelReaderBackupPayload(schemaVersion: 3, exportedAt: .now, books: [], bookSources: [], replaceRules: [], readingSessions: [legacy])
        let merged = try WebDAVSyncService.mergeSnapshots(local: local, remote: remote)
        XCTAssertEqual(merged.readingSessions.count, 1)
        XCTAssertEqual(merged.readingSessions.first?.durationSeconds, 31)
        XCTAssertEqual(merged.readingSessions.first?.activityKindRaw, "reading")
        XCTAssertEqual(merged.readingSessions.first?.startedAt, typed.startedAt)
    }

    func testReimportWithNewBookIDUsesUniqueExactDirectoryIdentityAndMapsAllRecords() throws {
        let source = try container(), target = try container()
        let original = Book(title: "重新导入", sourceType: .localTXT, currentCharOffset: 4, totalChapters: 1, lastReadAt: .distantFuture)
        let imported = Book(title: original.title, sourceType: .localTXT, totalChapters: 1, lastReadAt: .distantPast)
        let data = Data("第一章\n正文😀".utf8)
        for (context, book) in [(source.mainContext, original), (target.mainContext, imported)] {
            context.insert(book)
            context.insert(Chapter(index: 0, title: "第一章", byteLength: data.count, book: book))
            _ = try LocalFileStorage.bookDirectory(for: book.id)
            try data.write(to: LocalFileStorage.normalizedTXTURL(for: book.id))
        }
        defer {
            for book in [original, imported] { try? FileManager.default.removeItem(at: LocalFileStorage.normalizedTXTURL(for: book.id).deletingLastPathComponent()) }
        }
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "第一章", charOffset: 4, excerpt: "保留书签", book: original, positionKind: .textUTF16)
        source.mainContext.insert(mark)
        source.mainContext.insert(LocalReaderNote(bookID: original.id, chapterIndex: 0, paragraphIndex: 0, content: "保留批注"))
        source.mainContext.insert(ReadingSession(bookID: original.id, bookTitle: original.title, durationSeconds: 30, activityKind: .reading))
        try source.mainContext.save(); try target.mainContext.save()
        let backup = try WebDAVSyncService.buildPayload(from: source.mainContext)
        _ = try WebDAVSyncService.mergeRestore(backup, into: target.mainContext)
        _ = try WebDAVSyncService.mergeRestore(backup, into: target.mainContext)
        XCTAssertEqual(imported.currentCharOffset, 4)
        XCTAssertEqual(imported.bookmarks.map(\.id), [mark.id])
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<LocalReaderNote>()).first?.bookID, imported.id)
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<ReadingSession>()).first?.bookID, imported.id)
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 0)
    }

    func testDifferentDirectoryQuarantinesPositionsButRestoresUnrelatedHistoryIdempotently() throws {
        let source = try container()
        let book = Book(title: "同一原文", sourceType: .localTXT, currentChapterIndex: 1, currentCharOffset: 7, totalChapters: 2)
        source.mainContext.insert(book)
        source.mainContext.insert(Chapter(index: 0, title: "A", byteLength: 8, book: book))
        source.mainContext.insert(Chapter(index: 1, title: "B", byteOffset: 8, byteLength: 8, book: book))
        source.mainContext.insert(Bookmark(chapterIndex: 1, chapterTitle: "B", charOffset: 1, excerpt: "位置必须保护", book: book, positionKind: .ttsParagraph))
        source.mainContext.insert(LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 0, content: "不能丢失", highlightColorHex: "#B83D2B"))
        source.mainContext.insert(ReadingSession(bookID: book.id, bookTitle: book.title, dayKey: "2024-02-29", durationSeconds: 61))
        let url = LocalFileStorage.normalizedTXTURL(for: book.id)
        _ = try LocalFileStorage.bookDirectory(for: book.id)
        try Data("原文😀原文😀".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext)
        XCTAssertEqual(payload.schemaVersion, 4)
        XCTAssertNotNil(payload.books.first?.txtDirectoryIdentity)
        let target = try container()
        let local = Book(id: book.id, title: book.title, sourceType: .localTXT, totalChapters: 1)
        target.mainContext.insert(local)
        target.mainContext.insert(Chapter(index: 0, title: "原文", byteLength: 20, book: local))
        try target.mainContext.save()
        let first = try WebDAVSyncService.mergeRestore(payload, into: target.mainContext)
        _ = try WebDAVSyncService.mergeRestore(payload, into: target.mainContext)
        XCTAssertEqual(local.currentChapterIndex, 0)
        XCTAssertEqual(local.currentCharOffset, 0)
        XCTAssertTrue(local.bookmarks.isEmpty)
        XCTAssertEqual(first.pendingTXTRecoveries, 1)
        let pending = try target.mainContext.fetch(FetchDescriptor<PendingTXTRecovery>())
        XCTAssertEqual(pending.count, 1)
        let retained = try JSONDecoder().decode(PendingTXTRecoveryPayload.self, from: XCTUnwrap(pending.first).payloadData)
        XCTAssertEqual(retained.book.bookmarks.first?.excerpt, "位置必须保护")
        XCTAssertEqual(retained.notes.first?.content, "不能丢失")
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<LocalReaderNote>()), 0)
        XCTAssertEqual(try target.mainContext.fetch(FetchDescriptor<ReadingSession>()).first?.durationSeconds, 61)
        XCTAssertEqual(try WebDAVSyncService.buildPayload(from: target.mainContext).pendingTXTRecoveries.count, 1)
    }

    func testLegacyTXTWithoutIdentityIsRetainedAsPendingWithUnknownBookmarkType() throws {
        let target = try container()
        let book = Book(title: "旧书", sourceType: .localTXT)
        target.mainContext.insert(book)
        try target.mainContext.save()
        for version in 1...4 {
            let payload = NovelReaderBackupPayload(schemaVersion: version, exportedAt: .now, books: [BookBackupDTO(id: book.id, title: book.title, author: book.author, intro: "", sourceTypeRaw: "localTXT", sourceIdentifier: "", bookURL: "", tocURL: "", coverRemoteURL: nil, currentChapterIndex: 18, currentCharOffset: 99, totalChapters: 20, isPinned: false, shelfGroup: "", lastReadAt: .distantFuture, bookmarks: [BookmarkBackupDTO(chapterIndex: 18, chapterTitle: "旧章", charOffset: 2, excerpt: "旧记录", note: "内容", createdAt: Date(timeIntervalSince1970: 1234))])], bookSources: [], replaceRules: [])
            let decoded = try JSONDecoder().decode(NovelReaderBackupPayload.self, from: JSONEncoder().encode(payload))
            _ = try WebDAVSyncService.mergeRestore(decoded, into: target.mainContext)
        }
        XCTAssertEqual(book.currentChapterIndex, 0)
        XCTAssertTrue(book.bookmarks.isEmpty)
        let pending = try target.mainContext.fetch(FetchDescriptor<PendingTXTRecovery>())
        XCTAssertEqual(pending.count, 1)
        let retained = try JSONDecoder().decode(PendingTXTRecoveryPayload.self, from: XCTUnwrap(pending.first).payloadData)
        XCTAssertNil(retained.book.bookmarks.first?.positionKindRaw)
    }
}
