import Foundation
import SwiftData
import XCTest
@testable import NovelReader

final class WebDAVBackupTests: XCTestCase {
    func testUploadMergesNewerRemoteProgressAndUsesConditionalWrite() async throws {
        let bookID = UUID()
        let remote = payload(bookID: bookID, chapter: 8, date: Date(timeIntervalSince1970: 200))
        let local = payload(bookID: bookID, chapter: 2, date: Date(timeIntervalSince1970: 100))
        let server = BackupTestServer(payload: remote)
        let service = service(server: server)
        try await service.uploadBackup(local)
        let uploaded = try server.decodedPayload()
        XCTAssertEqual(uploaded.books.first?.currentChapterIndex, 8)
        XCTAssertEqual(server.lastCondition, "\"version-1\"")
        XCTAssertEqual(server.historyCount, 1)
    }

    func testConcurrentUploadRetriesWithoutDroppingOtherDeviceBook() async throws {
        let server = BackupTestServer(payload: payload(bookID: UUID(), chapter: 0, date: .now))
        server.injectConflict = true
        try await service(server: server).uploadBackup(payload(bookID: UUID(), chapter: 1, date: .now))
        XCTAssertEqual(try server.decodedPayload().books.count, 3)
        XCTAssertEqual(server.primaryPutCount, 2)
    }

    func testMissingRemoteBackupUsesCreateOnlyWrite() async throws {
        let server = BackupTestServer(payload: nil)
        try await service(server: server).uploadBackup(payload(bookID: UUID(), chapter: 1, date: .now))
        XCTAssertEqual(server.lastCondition, "*")
        XCTAssertEqual(try server.decodedPayload().books.count, 1)
    }

    func testExistingBackupWithoutStrongETagIsNeverOverwritten() async throws {
        let server = BackupTestServer(payload: payload(bookID: UUID(), chapter: 9, date: .now))
        server.etagEnabled = false
        do {
            try await service(server: server).uploadBackup(payload(bookID: UUID(), chapter: 0, date: .now))
            XCTFail("A server without strong ETags must not accept an unguarded overwrite")
        } catch {
            XCTAssertEqual(server.primaryPutCount, 0)
            XCTAssertEqual(try server.decodedPayload().books.first?.currentChapterIndex, 9)
        }
    }

    func testRepeatedConflictsStopAfterThreeAttempts() async throws {
        let server = BackupTestServer(payload: payload(bookID: UUID(), chapter: 9, date: .now))
        server.alwaysConflict = true
        do {
            try await service(server: server).uploadBackup(payload(bookID: UUID(), chapter: 0, date: .now))
            XCTFail("Persistent conflicts must be reported")
        } catch {
            XCTAssertEqual(server.primaryPutCount, 3)
            XCTAssertEqual(try server.decodedPayload().books.count, 1)
        }
    }

    func testHistoryWriteFailurePreservesPrimaryBackup() async throws {
        let server = BackupTestServer(payload: payload(bookID: UUID(), chapter: 9, date: .now))
        server.historyFails = true
        do {
            try await service(server: server).uploadBackup(payload(bookID: UUID(), chapter: 0, date: .now))
            XCTFail("History failures must not permit overwriting the primary backup")
        } catch {
            XCTAssertEqual(server.primaryPutCount, 0)
            XCTAssertEqual(try server.decodedPayload().books.first?.currentChapterIndex, 9)
        }
    }

    private func payload(bookID: UUID, chapter: Int, date: Date) -> NovelReaderBackupPayload {
        NovelReaderBackupPayload(schemaVersion: 3, exportedAt: date, books: [BookBackupDTO(id: bookID, title: bookID.uuidString, author: "作者", intro: "", sourceTypeRaw: "customAPI", sourceIdentifier: bookID.uuidString, bookURL: "https://example.test/\(bookID)", tocURL: "", coverRemoteURL: nil, currentChapterIndex: chapter, currentCharOffset: 10, totalChapters: 20, isPinned: false, shelfGroup: "", lastReadAt: date, bookmarks: [])], bookSources: [], replaceRules: [])
    }

    private func service(server: BackupTestServer) -> WebDAVSyncService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BackupTestURLProtocol.self]
        BackupTestURLProtocol.server = server
        return WebDAVSyncService(config: WebDAVConfigSnapshot(serverURL: "https://backup.test", username: "u", password: "p", remoteFolder: "Books"), session: URLSession(configuration: config))
    }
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
        let suite = "test.backup.reimport.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let themes = ThemeManager(defaults: defaults, storageDirectory: directory)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let book = Book(title: "本地藏书", sourceType: .localTXT, bookURL: "local.txt")
        source.mainContext.insert(book)
        source.mainContext.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, content: "保留批注", bookTitle: book.title))
        source.mainContext.insert(ReadingSession(bookID: book.id, bookTitle: book.title, dayKey: "2026-12-06", durationSeconds: 120))
        let pack = themes.duplicatePack(ThemePack.builtInPacks[0], name: "本地书主题")
        themes.bindTheme(pack.id, for: book.id)
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext, themeManager: themes)
        let destination = try container()
        let summary = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext, themeManager: themes)
        XCTAssertEqual(summary.localBooksRequiringImport, ["本地藏书"])
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<Book>()), 0)
        XCTAssertEqual(try destination.mainContext.fetch(FetchDescriptor<LocalReaderNote>()).first?.content, "保留批注")
        let reimported = Book(title: "本地藏书", sourceType: .localTXT, bookURL: "local.txt")
        destination.mainContext.insert(reimported)
        let note = try XCTUnwrap(destination.mainContext.fetch(FetchDescriptor<LocalReaderNote>()).first)
        note.content = "恢复后在本机编辑"
        let session = try XCTUnwrap(destination.mainContext.fetch(FetchDescriptor<ReadingSession>()).first)
        session.durationSeconds = 150
        try destination.mainContext.save()
        _ = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext, themeManager: themes)
        XCTAssertEqual(note.bookID, reimported.id)
        XCTAssertEqual(note.content, "恢复后在本机编辑")
        XCTAssertEqual(session.bookID, reimported.id)
        XCTAssertEqual(session.durationSeconds, 150)
        XCTAssertEqual(themes.boundThemePackID(for: reimported.id), pack.id)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<LocalReaderNote>()), 1)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<ReadingSession>()), 1)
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

private final class BackupTestServer: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var version = 1
    var injectConflict = false
    var etagEnabled = true
    var alwaysConflict = false
    var historyFails = false
    private(set) var lastCondition: String?
    private(set) var historyCount = 0
    private(set) var primaryPutCount = 0

    init(payload: NovelReaderBackupPayload?) {
        data = payload.flatMap { try? Self.encode($0) }
    }

    static func encode(_ payload: NovelReaderBackupPayload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    func decodedPayload() throws -> NovelReaderBackupPayload {
        lock.lock()
        defer { lock.unlock() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NovelReaderBackupPayload.self, from: data ?? Data())
    }

    func respond(_ request: URLRequest) throws -> (Int, [String: String], Data) {
        lock.lock()
        defer { lock.unlock() }
        let etag = "\"version-\(version)\""
        if request.httpMethod == "MKCOL" { return (405, [:], Data()) }
        if request.httpMethod == "GET" {
            return (data == nil ? 404 : 200, etagEnabled ? ["ETag": etag] : [:], data ?? Data())
        }
        if request.url?.lastPathComponent != WebDAVSyncService.backupFileName {
            historyCount += 1
            return (historyFails ? 500 : 201, [:], Data())
        }
        primaryPutCount += 1
        lastCondition = request.value(forHTTPHeaderField: "If-Match") ?? request.value(forHTTPHeaderField: "If-None-Match")
        if alwaysConflict { return (412, [:], Data()) }
        if injectConflict {
            injectConflict = false
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let old = try decoder.decode(NovelReaderBackupPayload.self, from: data!)
            var books = old.books
            let id = UUID()
            books.append(BookBackupDTO(id: id, title: "另一台设备刚加入的书", author: "", intro: "", sourceTypeRaw: "customAPI", sourceIdentifier: id.uuidString, bookURL: "https://example.test/\(id)", tocURL: "", coverRemoteURL: nil, currentChapterIndex: 0, currentCharOffset: 0, totalChapters: 1, isPinned: false, shelfGroup: "", lastReadAt: .now, bookmarks: []))
            data = try Self.encode(NovelReaderBackupPayload(schemaVersion: 3, exportedAt: .now, books: books, bookSources: [], replaceRules: []))
            version += 1
            return (412, [:], Data())
        }
        if let condition = request.value(forHTTPHeaderField: "If-Match"), condition != etag { return (412, [:], Data()) }
        if request.value(forHTTPHeaderField: "If-None-Match") == "*", data != nil { return (412, [:], Data()) }
        if let body = request.httpBody {
            data = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(contentsOf: buffer.prefix(count))
            }
            data = body
        }
        version += 1
        return (204, [:], Data())
    }
}

private final class BackupTestURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var server: BackupTestServer?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "backup.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, headers, data) = try Self.server!.respond(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}
