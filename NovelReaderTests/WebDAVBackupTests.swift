import Foundation
import SwiftData
import XCTest
@testable import NovelReader

final class WebDAVBackupTests: XCTestCase {
    @MainActor
    private func container(url: URL? = nil, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self])
        let config: ModelConfiguration
        if let url {
            config = ModelConfiguration(schema: schema, url: url, allowsSave: allowsSave, cloudKitDatabase: .none)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [config])
    }

    @MainActor
    func testBackupRestoresNotesHighlightsAndSessionsIdempotently() throws {
        let source = try container()
        let context = source.mainContext
        let book = Book(title: "恢复测试", sourceType: .customAPI, bookURL: "https://example.test/books/1")
        context.insert(book)
        context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 2, paragraphIndex: 3, paragraphExcerpt: "原文", content: "我的批注", highlightColorHex: HighlightInkColor.cinnabar.hex, bookTitle: book.title, chapterTitle: "第三章"))
        context.insert(ReadingSession(bookID: book.id, bookTitle: book.title, dayKey: "2026-12-06", durationSeconds: 120))
        try context.save()

        let payload = try WebDAVSyncService.buildPayload(from: context)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(NovelReaderBackupPayload.self, from: encoder.encode(payload))
        let destination = try container()
        _ = try WebDAVSyncService.mergeRestore(decoded, into: destination.mainContext)
        _ = try WebDAVSyncService.mergeRestore(decoded, into: destination.mainContext)

        let notes = try destination.mainContext.fetch(FetchDescriptor<LocalReaderNote>())
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.content, "我的批注")
        XCTAssertEqual(notes.first?.highlightColorHex, "#B83D2B")
        XCTAssertEqual(notes.first?.bookID, book.id)
        let sessions = try destination.mainContext.fetch(FetchDescriptor<ReadingSession>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.durationSeconds, 120)
    }

    @MainActor
    func testRestoreKeepsDistinctNearbyBookmarks() throws {
        let source = try container()
        let book = Book(title: "书签测试", sourceType: .customAPI)
        source.mainContext.insert(book)
        source.mainContext.insert(Bookmark(chapterIndex: 0, chapterTitle: "第一章", charOffset: 100, excerpt: "第一句", note: "批注一", book: book))
        source.mainContext.insert(Bookmark(chapterIndex: 0, chapterTitle: "第一章", charOffset: 105, excerpt: "第二句", note: "批注二", book: book))
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext)
        let destination = try container()
        _ = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<Bookmark>()), 2)
    }

    @MainActor
    func testLocalBookRestoreReportsMissingFileAndKeepsItsNotes() throws {
        let source = try container()
        let book = Book(title: "本地藏书", sourceType: .localTXT, bookURL: "local.txt")
        source.mainContext.insert(book)
        source.mainContext.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, content: "保留批注", bookTitle: book.title))
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext)
        let destination = try container()
        let summary = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext)
        XCTAssertEqual(summary.localBooksRequiringImport, ["本地藏书"])
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<Book>()), 0)
        XCTAssertEqual(try destination.mainContext.fetch(FetchDescriptor<LocalReaderNote>()).first?.content, "保留批注")
    }

    func testLegacyBackupWithoutNewCollectionsStillDecodes() throws {
        let data = Data(#"{"schemaVersion":1,"exportedAt":"2026-12-06T00:00:00Z","books":[],"bookSources":[],"replaceRules":[]}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(NovelReaderBackupPayload.self, from: data)
        XCTAssertTrue(payload.notes.isEmpty)
        XCTAssertTrue(payload.readingSessions.isEmpty)
    }

    @MainActor
    func testRestoreRejectsFutureSchemaBeforeWriting() throws {
        let destination = try container()
        let payload = NovelReaderBackupPayload(schemaVersion: 999, exportedAt: .now, books: [], bookSources: [], replaceRules: [])
        XCTAssertThrowsError(try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext))
    }

    @MainActor
    func testRestorePropagatesSaveFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("readonly.store")
        let writer = try container(url: url)
        try writer.mainContext.save()
        let reader = try container(url: url, allowsSave: false)
        let source = try container()
        source.mainContext.insert(Book(title: "不应报告成功", sourceType: .customAPI))
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext)
        XCTAssertThrowsError(try WebDAVSyncService.mergeRestore(payload, into: reader.mainContext))
    }

    func testBackupPayloadRoundTripAndBasicAuthHeader() throws {
        let auth = WebDAVSyncService.buildBasicAuthHeader(username: "alice@example.com", password: "secret")
        XCTAssertEqual(auth, "Basic YWxpY2VAZXhhbXBsZS5jb206c2VjcmV0")

        let bookID = UUID()
        let payload = NovelReaderBackupPayload(
            schemaVersion: 1,
            exportedAt: Date(timeIntervalSince1970: 1_760_000_000),
            books: [
                BookBackupDTO(
                    id: bookID,
                    title: "长安夜行录",
                    author: "沈砚",
                    intro: "示例",
                    sourceTypeRaw: BookSourceType.localTXT.rawValue,
                    sourceIdentifier: bookID.uuidString,
                    bookURL: "changan.txt",
                    tocURL: "",
                    coverRemoteURL: nil,
                    currentChapterIndex: 4,
                    currentCharOffset: 320,
                    totalChapters: 20,
                    isPinned: true,
                    shelfGroup: "古风",
                    lastReadAt: Date(timeIntervalSince1970: 1_760_000_000),
                    bookmarks: [
                        BookmarkBackupDTO(
                            chapterIndex: 4,
                            chapterTitle: "第五章",
                            charOffset: 100,
                            excerpt: "暮鼓三百声刚落",
                            note: "",
                            createdAt: Date(timeIntervalSince1970: 1_760_000_000)
                        )
                    ]
                )
            ],
            bookSources: [
                BookSourceBackupDTO(sourceURL: "https://s.demo", name: "测试源", groupName: "默认", enabled: true, rawJSON: "{}")
            ],
            replaceRules: [
                ReplaceRuleBackupDTO(name: "去广告", pattern: "广告", replacement: "", isRegex: false, isEnabled: true, scope: "")
            ]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(NovelReaderBackupPayload.self, from: data)

        XCTAssertEqual(decoded.books.count, 1)
        XCTAssertEqual(decoded.books[0].shelfGroup, "古风")
        XCTAssertEqual(decoded.books[0].bookmarks.count, 1)
        XCTAssertEqual(decoded.bookSources.count, 1)
        XCTAssertEqual(decoded.replaceRules.count, 1)

        let cfg = WebDAVConfigSnapshot(serverURL: "https://dav.jianguoyun.com/dav", username: "u", password: "p", remoteFolder: "NovelReader")
        let service = WebDAVSyncService(config: cfg)
        let targetURL = try service.backupFileURL()
        XCTAssertEqual(targetURL.absoluteString, "https://dav.jianguoyun.com/dav/NovelReader/novelreader_backup.json")
    }
}
