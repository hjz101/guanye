import Foundation
import SwiftData
import XCTest
@testable import NovelReader

final class WebDAVBackupTests: XCTestCase {
    func testExistingRemoteWithoutKnownBaseIsNotOverwritten() async throws {
        try await assertUploadRejected(status: 200, headers: ["ETag": "\"remote-v2\""])
    }

    func testFailedRemoteReadNeverIssuesPUT() async throws {
        for status in [401, 403, 500] {
            try await assertUploadRejected(status: status, headers: [:])
        }
    }

    func testUnversionedRemoteNeverIssuesPUT() async throws {
        try await assertUploadRejected(status: 200, headers: [:])
        try await assertUploadRejected(status: 200, headers: ["ETag": "W/\"weak\""])
    }

    func testNewRemoteUsesCreateOnlyCondition() async throws {
        let fixture = DAVFixture { request in
            if request.httpMethod == "GET" { return (404, [:], Data()) }
            return (201, ["ETag": "\"v1\""], Data())
        }
        let service = makeService(fixture)
        try await service.uploadBackup(emptyPayload)
        let put = try XCTUnwrap(fixture.requests.first { $0.httpMethod == "PUT" })
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertNil(put.value(forHTTPHeaderField: "If-Match"))
    }

    func testNewServiceRetainsBaseAndRejectsANewerRemote() async throws {
        let fixture = sequence([
            (404, [:], Data()), (201, ["ETag": "\"v1\""], Data()),
            (200, ["ETag": "\"v2\""], Data())
        ])
        let (store, suite) = makeVersionStore()
        let service = makeService(fixture, store: store)
        try await service.uploadBackup(emptyPayload)
        let restarted = WebDAVSyncService(config: service.config, session: service.session, versionStore: WebDAVVersionStore(suiteName: suite))
        do {
            try await restarted.uploadBackup(emptyPayload)
            XCTFail("A freshly fetched remote v2 must not authorize overwriting the known v1")
        } catch {}
        XCTAssertEqual(fixture.requests.map(\.httpMethod), ["GET", "PUT", "GET"])
    }

    func testSuccessfulConditionalWriteAdvancesPersistentBase() async throws {
        let fixture = sequence([
            (404, [:], Data()), (201, ["ETag": "\"v1\""], Data()),
            (200, ["ETag": "\"v1\""], Data()), (204, ["ETag": "\"v2\""], Data()),
            (200, ["ETag": "\"v2\""], Data()), (204, ["ETag": "\"v3\""], Data())
        ])
        let (store, suite) = makeVersionStore()
        let service = makeService(fixture, store: store)
        try await service.uploadBackup(emptyPayload)
        try await service.uploadBackup(emptyPayload)
        let restarted = WebDAVSyncService(config: service.config, session: service.session, versionStore: WebDAVVersionStore(suiteName: suite))
        try await restarted.uploadBackup(emptyPayload)
        XCTAssertEqual(fixture.requests.filter { $0.httpMethod == "PUT" }.map { $0.value(forHTTPHeaderField: "If-Match") }, [nil, "\"v1\"", "\"v2\""])
    }

    func testCreateAndUpdateRacesDoNotAdvanceBase() async throws {
        for create in [true, false] {
            var replies: [(Int, [String: String], Data)] = []
            if !create { replies += [(404, [:], Data()), (201, ["ETag": "\"v1\""], Data())] }
            replies += [(create ? 404 : 200, create ? [:] : ["ETag": "\"v1\""], Data()),
                        (412, ["ETag": "\"v2\""], Data()), (200, ["ETag": "\"v2\""], Data())]
            let fixture = sequence(replies)
            let service = makeService(fixture)
            if !create { try await service.uploadBackup(emptyPayload) }
            for _ in 0..<2 {
                do { try await service.uploadBackup(emptyPayload); XCTFail("Conflict must fail") } catch {}
            }
            XCTAssertEqual(fixture.requests.filter { $0.httpMethod == "PUT" }.count, create ? 1 : 2)
        }
    }

    func testDownloadAloneDoesNotAuthorizeUpload() async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(emptyPayload)
        let fixture = sequence([(200, ["ETag": "\"v1\""], body), (200, ["ETag": "\"v1\""], body)])
        let service = makeService(fixture)
        _ = try await service.downloadBackup()
        do { try await service.uploadBackup(emptyPayload); XCTFail("Unapplied download is not a base") } catch {}
        XCTAssertFalse(fixture.requests.contains { $0.httpMethod == "PUT" })
    }

    @MainActor
    func testSuccessfulRestoreAuthorizesItsVersionAndPreservesLocalSources() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let local = BookSourceRecord(sourceURL: "https://local.test", name: "edited", groupName: "mine", enabled: false, rawJSON: "local-edit")
        context.insert(local)
        try context.save()
        let payload = NovelReaderBackupPayload(schemaVersion: 2, exportedAt: .now, books: [], bookSources: [
            BookSourceBackupDTO(sourceURL: "https://local.test", name: "cloud", groupName: "cloud", enabled: true, rawJSON: "cloud-version"),
            BookSourceBackupDTO(sourceURL: "https://new.test", name: "new", groupName: "", enabled: true, rawJSON: "{}"),
            BookSourceBackupDTO(sourceURL: "https://new.test", name: "new", groupName: "", enabled: true, rawJSON: "{}")
        ], replaceRules: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(payload)
        let fixture = sequence([(200, ["ETag": "\"v1\""], body), (200, ["ETag": "\"v1\""], body), (204, ["ETag": "\"v2\""], Data())])
        let service = makeService(fixture)
        let summary = try await service.restoreBackup(into: context)
        XCTAssertEqual(summary.sourcesMerged, 1)
        XCTAssertEqual(summary.sourcesSkipped, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookSourceRecord>()), 2)
        XCTAssertEqual(local.rawJSON, "local-edit")
        XCTAssertEqual(local.name, "edited")
        XCTAssertFalse(local.enabled)
        try await service.uploadBackup(emptyPayload)
        XCTAssertEqual(fixture.requests.last?.value(forHTTPHeaderField: "If-Match"), "\"v1\"")
    }

    func testAccountAndEndpointDoNotShareBase() async throws {
        let fixture = sequence([(404, [:], Data()), (201, ["ETag": "\"v1\""], Data()),
                                (200, ["ETag": "\"v1\""], Data()), (200, ["ETag": "\"v1\""], Data())])
        let (store, _) = makeVersionStore()
        let service = makeService(fixture, store: store)
        try await service.uploadBackup(emptyPayload)
        let otherAccount = WebDAVSyncService(config: WebDAVConfigSnapshot(serverURL: service.config.serverURL, username: "bob", password: "secret", remoteFolder: ""), session: service.session, versionStore: store)
        do { try await otherAccount.uploadBackup(emptyPayload); XCTFail("Accounts must not share a base") } catch {}
        let otherEndpoint = makeService(fixture, store: store)
        do { try await otherEndpoint.uploadBackup(emptyPayload); XCTFail("Endpoints must not share a base") } catch {}
        XCTAssertEqual(fixture.requests.filter { $0.httpMethod == "PUT" }.count, 1)
    }

    func testSuccessfulPUTWithoutNewValidatorRequiresRestoreBeforeNextWrite() async throws {
        let fixture = sequence([(404, [:], Data()), (201, ["ETag": "\"v1\""], Data()),
                                (200, ["ETag": "\"v1\""], Data()), (204, [:], Data()), (200, ["ETag": "\"v2\""], Data())])
        let service = makeService(fixture)
        try await service.uploadBackup(emptyPayload)
        try await service.uploadBackup(emptyPayload)
        do { try await service.uploadBackup(emptyPayload); XCTFail("The next base is unknown") } catch {}
        XCTAssertEqual(fixture.requests.filter { $0.httpMethod == "PUT" }.count, 2)
    }

    func testWeakETagCannotBecomeAnUploadBase() async throws {
        let fixture = sequence([(404, [:], Data()), (201, ["ETag": "W/\"weak\""], Data()),
                                (200, ["ETag": "W/\"weak\""], Data())])
        let service = makeService(fixture)
        try await service.uploadBackup(emptyPayload)
        do { try await service.uploadBackup(emptyPayload); XCTFail("Weak validators cannot authorize If-Match") } catch {}
        XCTAssertEqual(fixture.requests.filter { $0.httpMethod == "PUT" }.count, 1)
    }

    func testEstablishedLastModifiedBaseUsesItsConditionalHeader() async throws {
        let headers = ["Last-Modified": "Sun, 06 Dec 2026 02:00:00 GMT", "Date": "Sun, 06 Dec 2026 02:02:00 GMT"]
        let fixture = sequence([(404, [:], Data()), (201, headers, Data()), (200, headers, Data()), (204, [:], Data())])
        let service = makeService(fixture)
        try await service.uploadBackup(emptyPayload)
        try await service.uploadBackup(emptyPayload)
        XCTAssertEqual(fixture.requests.last?.value(forHTTPHeaderField: "If-Unmodified-Since"), "Sun, 06 Dec 2026 02:00:00 GMT")
        XCTAssertNil(fixture.requests.last?.value(forHTTPHeaderField: "If-Match"))
    }

    private func sequence(_ replies: [(Int, [String: String], Data)]) -> DAVFixture {
        let sequence = DAVResponseSequence(replies)
        return DAVFixture { _ in sequence.next() }
    }

    private func makeVersionStore() -> (WebDAVVersionStore, String) {
        let suite = "test.webdav.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return (WebDAVVersionStore(suiteName: suite), suite)
    }

    private var emptyPayload: NovelReaderBackupPayload {
        NovelReaderBackupPayload(schemaVersion: 2, exportedAt: .now, books: [], bookSources: [], replaceRules: [])
    }

    private func assertUploadRejected(status: Int, headers: [String: String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let fixture = DAVFixture { request in
            request.httpMethod == "GET" ? (status, headers, Data()) : (201, [:], Data())
        }
        let service = makeService(fixture)
        do {
            try await service.uploadBackup(emptyPayload)
            XCTFail("Unsafe overwrite was accepted", file: file, line: line)
        } catch {}
        XCTAssertFalse(fixture.requests.contains { $0.httpMethod == "PUT" }, file: file, line: line)
    }

    private func makeService(_ fixture: DAVFixture, store: WebDAVVersionStore? = nil) -> WebDAVSyncService {
        let host = UUID().uuidString.lowercased() + ".dav.test"
        DAVProtocol.register(fixture, host: host)
        addTeardownBlock { DAVProtocol.remove(host: host) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DAVProtocol.self]
        let session = URLSession(configuration: configuration)
        addTeardownBlock { session.invalidateAndCancel() }
        return WebDAVSyncService(config: WebDAVConfigSnapshot(serverURL: "https://" + host, username: "alice", password: "secret", remoteFolder: ""), session: session, versionStore: store ?? makeVersionStore().0)
    }

    @MainActor
    func testMergeRestoreMergesNewerRemoteProgressAndCollections() throws {
        let target = try container()
        let bookID = UUID()
        let localDate = Date(timeIntervalSince1970: 100)
        let remoteDate = Date(timeIntervalSince1970: 200)
        let localBook = Book(
            id: bookID,
            title: "合并测试",
            author: "作者",
            sourceType: .customAPI,
            sourceIdentifier: "s",
            bookURL: "https://example.test/1",
            currentChapterIndex: 2,
            currentCharOffset: 10,
            totalChapters: 20,
            lastReadAt: localDate
        )
        localBook.isPinned = true
        localBook.shelfGroup = ""
        target.mainContext.insert(localBook)
        try target.mainContext.save()

        let remote = NovelReaderBackupPayload(
            schemaVersion: 3, exportedAt: remoteDate,
            books: [BookBackupDTO(id: bookID, title: "合并测试", author: "作者", intro: "", sourceTypeRaw: "customAPI", sourceIdentifier: "s", bookURL: "https://example.test/1", tocURL: "", coverRemoteURL: nil, currentChapterIndex: 8, currentCharOffset: 40, totalChapters: 20, isPinned: false, shelfGroup: "科幻", lastReadAt: remoteDate, bookmarks: [BookmarkBackupDTO(chapterIndex: 8, chapterTitle: "第八章", charOffset: 40, excerpt: "原文", note: "批注", createdAt: remoteDate)])],
            bookSources: [], replaceRules: []
        )
        _ = try WebDAVSyncService.mergeRestore(remote, into: target.mainContext)
        let books = try target.mainContext.fetch(FetchDescriptor<Book>())
        XCTAssertEqual(books.first?.currentChapterIndex, 8)
        XCTAssertEqual(books.first?.isPinned, true)
        XCTAssertEqual(books.first?.shelfGroup, "科幻")
        XCTAssertEqual(books.first?.bookmarks.count, 1)
    }

    @MainActor
    private func container(url: URL? = nil, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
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
    func testExtendedBackupRoundTripsTTSCastPronunciationThemeSourcesAndPreservesUnselectedCategories() throws {
        let srcContainer = try container()
        let dstContainer = try container()
        let srcSuite = "test.ext.src.\(UUID().uuidString)"
        let dstSuite = "test.ext.dst.\(UUID().uuidString)"
        let srcDefaults = try XCTUnwrap(UserDefaults(suiteName: srcSuite))
        let dstDefaults = try XCTUnwrap(UserDefaults(suiteName: dstSuite))
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let oldBookID = UUID()
        let newBookID = UUID()

        let srcCast = TTSMultiCharacterCastStore(defaults: srcDefaults)
        srcCast.isEnabled = true
        srcCast.isEmotionModulationEnabled = true
        srcCast.setVoice("zh-CN-YunxiNeural", forCharacter: "岳飞", bookID: oldBookID)

        let srcPron = TTSPronunciationStore(defaults: srcDefaults)
        srcPron.upsertRule(source: "单于", spoken: "蝉于", bookID: nil, note: "全局")
        srcPron.upsertRule(source: "赵玖", spoken: "赵九", bookID: oldBookID, note: "单书")

        let srcEnhance = ReadingEnhancementStore(defaults: srcDefaults)
        srcEnhance.sceneAmbienceAutoEnabled = true
        srcDefaults.set(true, forKey: "tts.skipAuthorNotes.v1")

        let srcThemeStore = ThemeStoreClient(defaults: srcDefaults)
        let customHub = srcThemeStore.addOrSelectSource(name: "私人广场", rawURL: "https://myhub.example.com/catalog.json")
        XCTAssertNotNil(customHub)

        let exported = ExtendedUserBackupCoordinator.export(
            from: srcContainer.mainContext,
            scope: .all,
            defaults: srcDefaults,
            ttsCastStore: srcCast,
            ttsPronunciationStore: srcPron,
            readingEnhancement: srcEnhance,
            themeStoreClient: srcThemeStore
        )

        // JSON round-trip check
        let encoded = try JSONEncoder().encode(exported)
        let decoded = try JSONDecoder().decode(ExtendedUserBackupDTO.self, from: encoded)

        let dstCast = TTSMultiCharacterCastStore(defaults: dstDefaults)
        let dstPron = TTSPronunciationStore(defaults: dstDefaults)
        let dstEnhance = ReadingEnhancementStore(defaults: dstDefaults)
        let dstThemeStore = ThemeStoreClient(defaults: dstDefaults)

        ExtendedUserBackupCoordinator.mergeRestore(
            decoded,
            into: dstContainer.mainContext,
            bookIDMapping: [oldBookID: newBookID],
            scope: .all,
            defaults: dstDefaults,
            ttsCastStore: dstCast,
            ttsPronunciationStore: dstPron,
            readingEnhancement: dstEnhance,
            themeStoreClient: dstThemeStore
        )

        XCTAssertTrue(dstCast.isEnabled)
        XCTAssertEqual(dstCast.bookCastMap[newBookID.uuidString]?["岳飞"], "zh-CN-YunxiNeural")
        XCTAssertTrue(dstDefaults.bool(forKey: "tts.skipAuthorNotes.v1"))
        XCTAssertTrue(dstEnhance.sceneAmbienceAutoEnabled)
        XCTAssertEqual(dstPron.apply(to: "单于与赵玖", bookID: newBookID), "蝉于与赵九")
        XCTAssertEqual(dstThemeStore.exportCustomSourcesForBackup().count, 1)
        XCTAssertEqual(dstThemeStore.activeSourceID, customHub?.id)

        // Narrowed scope (books only) must NOT erase remote ttsExtended or themeStoreSources
        let remotePayload = NovelReaderBackupPayload(
            schemaVersion: 3, exportedAt: .now, books: [], bookSources: [], replaceRules: [],
            extendedData: decoded
        )
        let narrowLocalPayload = NovelReaderBackupPayload(
            schemaVersion: 3, exportedAt: .now, books: [], bookSources: [], replaceRules: [],
            extendedData: ExtendedUserBackupDTO()
        )
        var booksOnlyScope = WebDAVBackupScope()
        booksOnlyScope.booksAndProgress = true
        booksOnlyScope.sourcesAndRules = false
        booksOnlyScope.notesAndStudy = false
        booksOnlyScope.readerPreferences = false
        booksOnlyScope.customTemplates = false
        booksOnlyScope.themes = false
        let preserved = narrowLocalPayload.preservingUnselectedCategories(from: remotePayload, scope: booksOnlyScope)
        XCTAssertNotNil(preserved.extendedData?.ttsExtended)
        XCTAssertNotNil(preserved.extendedData?.themeStoreSources)
    }

    @MainActor
    func testLocalBookWithoutDirectoryProofKeepsNotesPendingAcrossReimport() throws {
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
        let pack = try themes.duplicatePack(ThemePack.builtInPacks[0], name: "本地书主题")
        themes.bindTheme(pack.id, for: book.id)
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext, themeManager: themes)
        let destination = try container()
        let summary = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext, themeManager: themes)
        XCTAssertEqual(summary.localBooksRequiringImport, ["本地藏书"])
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<Book>()), 0)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<LocalReaderNote>()), 0)
        let retained = try XCTUnwrap(destination.mainContext.fetch(FetchDescriptor<PendingTXTRecovery>()).first)
        let recovery = try JSONDecoder().decode(PendingTXTRecoveryPayload.self, from: retained.payloadData)
        XCTAssertEqual(recovery.notes.first?.content, "保留批注")
        let reimported = Book(title: "本地藏书", sourceType: .localTXT, bookURL: "local.txt")
        destination.mainContext.insert(reimported)
        let session = try XCTUnwrap(destination.mainContext.fetch(FetchDescriptor<ReadingSession>()).first)
        session.durationSeconds = 150
        try destination.mainContext.save()
        _ = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext, themeManager: themes)
        XCTAssertEqual(session.bookID, reimported.id)
        XCTAssertEqual(session.durationSeconds, 150)
        XCTAssertEqual(themes.boundThemePackID(for: reimported.id), pack.id)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<LocalReaderNote>()), 0)
        XCTAssertEqual(try destination.mainContext.fetchCount(FetchDescriptor<PendingTXTRecovery>()), 1)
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
    func testMergeRestorePromotesMatchingPreviewOnlyBookToBookshelf() throws {
        let source = try container()
        let shelfBook = Book(
            title: "远航记",
            author: "作者甲",
            sourceType: .legadoSource,
            sourceIdentifier: "https://src.example",
            bookURL: "https://src.example/book/1"
        )
        shelfBook.currentChapterIndex = 5
        source.mainContext.insert(shelfBook)
        try source.mainContext.save()
        let payload = try WebDAVSyncService.buildPayload(from: source.mainContext)

        let destination = try container()
        let previewBook = Book(
            title: "远航记",
            author: "作者甲",
            sourceType: .legadoSource,
            sourceIdentifier: "https://src.example",
            bookURL: "https://src.example/book/1"
        )
        previewBook.isPreviewOnly = true
        previewBook.lastReadAt = Date(timeIntervalSince1970: 0)
        destination.mainContext.insert(previewBook)
        try destination.mainContext.save()

        _ = try WebDAVSyncService.mergeRestore(payload, into: destination.mainContext)
        XCTAssertTrue(previewBook.isInBookshelf)
        XCTAssertNil(previewBook.isPreviewOnly)
        XCTAssertEqual(previewBook.currentChapterIndex, 5)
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
                    audioResumeSeconds: 45,
                    audioProgressVersion: 1,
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
        XCTAssertEqual(decoded.books[0].audioResumeSeconds, 45)
        XCTAssertEqual(decoded.books[0].audioProgressVersion, 1)
        XCTAssertEqual(decoded.bookSources.count, 1)
        XCTAssertEqual(decoded.replaceRules.count, 1)

        let cfg = WebDAVConfigSnapshot(serverURL: "https://dav.jianguoyun.com/dav", username: "u", password: "p", remoteFolder: "NovelReader")
        let service = WebDAVSyncService(config: cfg)
        let targetURL = try service.backupFileURL()
        XCTAssertEqual(targetURL.absoluteString, "https://dav.jianguoyun.com/dav/NovelReader/novelreader_backup.json")
        let httpURL = WebDAVConfigSnapshot(serverURL: "http://dav.example.com/dav", username: "u", password: "p", remoteFolder: "")
        XCTAssertThrowsError(try WebDAVSyncService(config: httpURL).folderURL())
    }

    func testSanitizedAIErrorTextRedactsCredentials() {
        let raw = """
        {"error":"Authorization: Bearer sk-abcdefghijklmnopqrstuvwxyz012345, x-api-key: sk-abcdefghijklmnopqrstuvwxyz012345"}
        """
        let safe = sanitizedAIErrorText(raw, apiKey: "sk-abcdefghijklmnopqrstuvwxyz012345")
        XCTAssertFalse(safe.contains("sk-abcdefghijklmnopqrstuvwxyz012345"))
        XCTAssertTrue(safe.contains("[REDACTED]"))
    }

    func testAudioProgressBackupCompatibilityKeepsExplicitZeroAndKnownTextOffsets() throws {
        let cases: [(BookSourceType, Int?, Int?, Int)] = [
            (.legadoAudio, nil, nil, 83),
            (.localAudio, nil, nil, 83),
            (.legadoAudio, 0, nil, 0),
            (.legadoAudio, 35, nil, 35),
            (.legadoAudio, nil, 1, 0),
            (.legadoSource, nil, nil, 0),
            (.localTXT, nil, nil, 0)
        ]
        for (source, seconds, version, expected) in cases {
            let original = progressDTO(source: source, seconds: seconds, version: version)
            let decoded = try JSONDecoder().decode(BookBackupDTO.self, from: JSONEncoder().encode(original))
            XCTAssertEqual(decoded.restoredAudioResumeSeconds, expected)
            XCTAssertEqual(decoded.currentCharOffset, 83)
        }
    }

    @MainActor
    func testRestoreUsesBackupSourceMeaningAndDoesNotMigrateTwice() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let id = UUID()
        let existing = Book(id: id, title: "进度", sourceType: .legadoAudio, currentCharOffset: 999,
                            lastReadAt: .distantPast)
        context.insert(existing)
        func restore(_ dto: BookBackupDTO) throws {
            let payload = NovelReaderBackupPayload(schemaVersion: 1, exportedAt: .now, books: [dto], bookSources: [], replaceRules: [])
            _ = try WebDAVSyncService.mergeRestore(payload, into: context)
        }
        // The current model may have been auto-detected as audio since this text backup.
        try restore(progressDTO(id: id, source: .legadoSource, seconds: nil, version: nil))
        XCTAssertEqual(existing.audioResumeSeconds, 0)
        XCTAssertEqual(existing.currentCharOffset, 83)
        XCTAssertEqual(existing.audioProgressVersion, 1)
        try restore(progressDTO(id: id, source: .legadoAudio, seconds: nil, version: nil))
        XCTAssertEqual(existing.audioResumeSeconds, 83)
        try restore(progressDTO(id: id, source: .legadoAudio, seconds: 0, version: 1))
        existing.migrateLegacyAudioProgressIfNeeded()
        XCTAssertEqual(existing.audioResumeSeconds, 0)
        XCTAssertEqual(existing.audioProgressVersion, 1)
    }

    @MainActor
    func testPreferencesBackupRoundTripsEyeCareChapterCacheAnimationsAndWidgets() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let srcSuite = "webdav.prefs.src.\(UUID().uuidString)"
        let dstSuite = "webdav.prefs.dst.\(UUID().uuidString)"
        let srcDefaults = try XCTUnwrap(UserDefaults(suiteName: srcSuite))
        let dstDefaults = try XCTUnwrap(UserDefaults(suiteName: dstSuite))
        let srcDir = FileManager.default.temporaryDirectory.appendingPathComponent("WebDAVPrefsSrc-\(UUID().uuidString)", isDirectory: true)
        let dstDir = FileManager.default.temporaryDirectory.appendingPathComponent("WebDAVPrefsDst-\(UUID().uuidString)", isDirectory: true)
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
            try? FileManager.default.removeItem(at: srcDir)
            try? FileManager.default.removeItem(at: dstDir)
        }

        let srcTheme = ThemeManager(defaults: srcDefaults, storageDirectory: srcDir.appendingPathComponent("themes"))
        let dstTheme = ThemeManager(defaults: dstDefaults, storageDirectory: dstDir.appendingPathComponent("themes"))
        let srcEye = EyeCareSettingsStore(defaults: srcDefaults)
        let dstEye = EyeCareSettingsStore(defaults: dstDefaults)
        let srcLaunch = LaunchAnimationStore(defaults: srcDefaults, directoryURL: srcDir.appendingPathComponent("launch"))
        let dstLaunch = LaunchAnimationStore(defaults: dstDefaults, directoryURL: dstDir.appendingPathComponent("launch"))
        let srcLoad = LoadingAnimationStore(defaults: srcDefaults, directoryURL: srcDir.appendingPathComponent("load"))
        let dstLoad = LoadingAnimationStore(defaults: dstDefaults, directoryURL: dstDir.appendingPathComponent("load"))
        let srcWidgets = JournalWidgetStore(defaults: srcDefaults, storageDirectory: srcDir.appendingPathComponent("widgets"))
        let dstWidgets = JournalWidgetStore(defaults: dstDefaults, storageDirectory: dstDir.appendingPathComponent("widgets"))

        srcDefaults.set(7, forKey: "reader.chapterPreloadCount")
        srcDefaults.set(true, forKey: "app.tabBarFourPlusOneEnabled")
        srcDefaults.set(["discover", "journal", "bookshelf", "search"], forKey: "app.tabBar.hiddenOptionalTabs")
        srcEye.isEnabled = true
        srcEye.eInkEnabled = true
        srcEye.colorTemperature = 0.65
        srcLaunch.isEnabled = true
        srcLaunch.activeAnimationID = LaunchAnimationItem.builtInInkWashID
        srcLoad.activeAnimationID = LoadingAnimationItem.builtInOrbitRingID
        srcLoad.indicatorSize = .large
        srcLoad.customLoadingText = "翻卷中"
        let customWidget = JournalWidgetDefinition(name: "自定义阅读卡", engine: .declarative, isBuiltInTemplate: false)
        srcWidgets.customWidgets.append(customWidget)

        let payload = try WebDAVSyncService.buildPayload(
            from: context,
            themeManager: srcTheme,
            defaults: srcDefaults,
            eyeCare: srcEye,
            launchAnimations: srcLaunch,
            loadingAnimations: srcLoad,
            journalWidgets: srcWidgets
        )
        let encoded = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(NovelReaderBackupPayload.self, from: encoded)

        _ = try WebDAVSyncService.mergeRestore(
            decoded,
            into: context,
            themeManager: dstTheme,
            defaults: dstDefaults,
            eyeCare: dstEye,
            launchAnimations: dstLaunch,
            loadingAnimations: dstLoad,
            journalWidgets: dstWidgets
        )

        XCTAssertEqual(dstDefaults.object(forKey: "reader.chapterPreloadCount") as? Int, 7)
        XCTAssertEqual(dstDefaults.object(forKey: "app.tabBarFourPlusOneEnabled") as? Bool, true)
        XCTAssertEqual(dstDefaults.stringArray(forKey: "app.tabBar.hiddenOptionalTabs"), ["discover", "journal"])
        let legacyJSON = Data(#"{"chapterPreloadCount":3,"tabBarFourPlusOneEnabled":true}"#.utf8)
        let legacyPrefs = try JSONDecoder().decode(AppPreferencesBackupDTO.self, from: legacyJSON)
        XCTAssertNil(legacyPrefs.hiddenOptionalTabs)
        XCTAssertTrue(dstEye.isEnabled)
        XCTAssertTrue(dstEye.eInkEnabled)
        XCTAssertEqual(dstEye.colorTemperature, 0.65, accuracy: 0.001)
        XCTAssertTrue(dstLaunch.isEnabled)
        XCTAssertEqual(dstLaunch.activeAnimationID, LaunchAnimationItem.builtInInkWashID)
        XCTAssertEqual(dstLoad.activeAnimationID, LoadingAnimationItem.builtInOrbitRingID)
        XCTAssertEqual(dstLoad.indicatorSize, .large)
        XCTAssertEqual(dstLoad.customLoadingText, "翻卷中")
        XCTAssertTrue(dstWidgets.customWidgets.contains(where: { $0.id == customWidget.id }))
    }

    func testPropfindChildFilenameParsingExtractsFilesAndSkipsDirectory() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response><D:href>/Backup/ThemeAssets/</D:href></D:response>
          <D:response><D:href>/Backup/ThemeAssets/icon_pine_01.png</D:href></D:response>
          <D:response><href>/Backup/ThemeAssets/%E5%86%AC%E9%9B%AA%E6%9D%BE.jpg</href></D:response>
        </D:multistatus>
        """
        let parsed = WebDAVSyncService.parsePropfindChildFilenames(from: Data(xml.utf8))
        XCTAssertEqual(parsed, ["icon_pine_01.png", "冬雪松.jpg"])
    }

    func testOperationGateCancellationDoesNotLeakOwnership() async throws {
        let gate = WebDAVOperationGate()
        let key = "cancel-test-\(UUID().uuidString)"
        try await gate.acquire(key)

        let waiter = Task {
            try await gate.acquire(key)
            await gate.release(key)
        }
        try await Task.sleep(for: .milliseconds(40))
        waiter.cancel()
        do {
            try await waiter.value
            XCTFail("Cancelled waiter should throw CancellationError")
        } catch is CancellationError {
            // expected
        }

        // Release original holder and verify next acquirer succeeds immediately.
        await gate.release(key)
        try await gate.acquire(key)
        await gate.release(key)
    }

    func testCompatModeSkipsConditionalPreconditionHeadersOnPUT() async throws {
        let fixture = DAVFixture { request in
            XCTAssertEqual(request.httpMethod, "PUT")
            XCTAssertNil(request.value(forHTTPHeaderField: "If-Match"))
            XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
            return (201, ["ETag": "\"v1\""], Data())
        }
        let host = UUID().uuidString.lowercased() + ".dav.test"
        DAVProtocol.register(fixture, host: host)
        addTeardownBlock { DAVProtocol.remove(host: host) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DAVProtocol.self]
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel() }
        let service = WebDAVSyncService(
            config: WebDAVConfigSnapshot(
                serverURL: "https://" + host,
                username: "alice",
                password: "secret",
                remoteFolder: "",
                skipConditionalWriteHeaders: true
            ),
            session: session,
            versionStore: makeVersionStore().0
        )
        try await service.uploadBackup(emptyPayload)
        XCTAssertEqual(fixture.requests.map(\.httpMethod), ["PUT"])
    }

    @MainActor
    func testMergeRestoreRecreatesLocalBookWithChaptersAndCoverWhenArchiveRestored() throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self
        ])
        let srcContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let dstContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))

        let localBook = Book(
            title: "绍宋",
            author: "榴弹怕水",
            sourceType: .localTXT,
            sourceIdentifier: "local",
            bookURL: "book.txt",
            coverLocalPath: "custom_cover_123.jpg",
            currentChapterIndex: 1,
            currentCharOffset: 420,
            totalChapters: 2
        )
        srcContainer.mainContext.insert(localBook)
        srcContainer.mainContext.insert(Chapter(index: 0, title: "第一章", url: "txt://0", byteOffset: 0, byteLength: 1000, book: localBook))
        srcContainer.mainContext.insert(Chapter(index: 1, title: "第二章", url: "txt://1", byteOffset: 1000, byteLength: 1200, book: localBook))
        try srcContainer.mainContext.save()

        let payload = try WebDAVSyncService.buildPayload(from: srcContainer.mainContext, includeInlineThemeAssets: false)
        XCTAssertEqual(payload.books.first?.coverLocalPath, "custom_cover_123.jpg")
        XCTAssertEqual(payload.books.first?.localChapters?.count, 2)

        let summary = try WebDAVSyncService.mergeRestore(
            payload,
            into: dstContainer.mainContext,
            restoredLocalBookIDs: [localBook.id]
        )
        XCTAssertEqual(summary.localBooksRestored, 1)
        XCTAssertEqual(summary.localBooksRequiringImport, [])

        let restored = try XCTUnwrap(dstContainer.mainContext.fetch(FetchDescriptor<Book>()).first)
        XCTAssertEqual(restored.id, localBook.id)
        XCTAssertEqual(restored.coverLocalPath, "custom_cover_123.jpg")
        XCTAssertEqual(restored.currentChapterIndex, 1)
        XCTAssertEqual(restored.chapters.count, 2)
    }

    @MainActor
    func testExtendedUserBackupRoundTripsReaderSettingsCharactersAndFeatureStores() throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        let srcContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let dstContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))

        let srcSuite = "WebDAVExtSrc.\(UUID().uuidString)"
        let dstSuite = "WebDAVExtDst.\(UUID().uuidString)"
        let srcDefaults = try XCTUnwrap(UserDefaults(suiteName: srcSuite))
        let dstDefaults = try XCTUnwrap(UserDefaults(suiteName: dstSuite))
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("WebDAVExt.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
            try? FileManager.default.removeItem(at: tmpDir)
        }

        // Source settings + stores
        let srcReader = ReaderSettingsStore(defaults: srcDefaults)
        srcReader.globalFontSize = 23
        srcReader.globalPageTurnMode = .inkSpread
        srcReader.pageTurnTuning = PageTurnTuning(speedScale: 1.35, responsiveness: 1.25, animationIntensity: 0.75)
        srcReader.shelfLayoutMode = .kaleidoscope
        srcReader.setTabVisibleInDock(false, for: .aiCompanion)
        srcReader.setTabVisibleInDock(false, for: .journal)

        let srcContextual = ContextualTypesettingStore(defaults: srcDefaults)
        srcContextual.overrideTheme = true
        srcContextual.dialogueHighlightStyle = .liquidGlassBubbles

        let srcSmartFormat = WebNovelSmartFormatStore(defaults: srcDefaults)
        srcSmartFormat.isEnabled = true
        srcSmartFormat.splitDialogue = false

        let srcVocab = VocabularyStore(defaults: srcDefaults)
        srcVocab.add(word: "ephemeral", translation: "短暂的", contextSentence: "An ephemeral bloom.", bookTitle: "Test", chapterTitle: "Ch1")

        let srcCodex = WorldbuildingCodexStore(defaults: srcDefaults)
        let bookID = UUID()
        srcCodex.add(WorldbuildingEntry(bookID: bookID, category: .realm, name: "化神境", summary: "渡劫前大境"))

        let srcStudy = ChapterStudyNotesStore(baseDirectory: tmpDir.appendingPathComponent("srcNotes"))
        srcStudy.saveMarkdown("重要伏笔记录", for: bookID, chapterIndex: 2, chapterTitle: "第三章")

        let srcScene = SceneAutomationStore(defaults: srcDefaults)
        srcScene.isEnabled = true
        srcScene.nightStartHour = 22

        let charRow = BookCharacterEntry(bookID: bookID, bookTitle: "绍宋", firstSeenChapterIndex: 0, name: "赵玖", summary: "主角", aliases: "官家")
        srcContainer.mainContext.insert(charRow)
        try srcContainer.mainContext.save()

        let exported = ExtendedUserBackupCoordinator.export(
            from: srcContainer.mainContext,
            defaults: srcDefaults,
            contextualTypesetting: srcContextual,
            smartFormat: srcSmartFormat,
            vocabulary: srcVocab,
            worldbuilding: srcCodex,
            studyNotes: srcStudy,
            sceneAutomation: srcScene
        )
        let encoded = try JSONEncoder().encode(exported)
        let decoded = try JSONDecoder().decode(ExtendedUserBackupDTO.self, from: encoded)

        // Restore into destination stores (pre-seed a different hidden tab to verify overwrite)
        let dstReader = ReaderSettingsStore(defaults: dstDefaults)
        dstReader.setTabVisibleInDock(false, for: .discover)
        let dstContextual = ContextualTypesettingStore(defaults: dstDefaults)
        let dstSmartFormat = WebNovelSmartFormatStore(defaults: dstDefaults)
        let dstVocab = VocabularyStore(defaults: dstDefaults)
        let dstCodex = WorldbuildingCodexStore(defaults: dstDefaults)
        let dstStudy = ChapterStudyNotesStore(baseDirectory: tmpDir.appendingPathComponent("dstNotes"))
        let dstScene = SceneAutomationStore(defaults: dstDefaults)

        ExtendedUserBackupCoordinator.mergeRestore(
            decoded,
            into: dstContainer.mainContext,
            bookIDMapping: [:],
            defaults: dstDefaults,
            contextualTypesetting: dstContextual,
            smartFormat: dstSmartFormat,
            vocabulary: dstVocab,
            worldbuilding: dstCodex,
            studyNotes: dstStudy,
            sceneAutomation: dstScene
        )
        try dstContainer.mainContext.save()
        dstReader.reloadSyncedPreferencesFromDefaults()

        XCTAssertEqual(dstReader.globalFontSize, 23, accuracy: 0.001)
        XCTAssertEqual(dstReader.globalPageTurnMode, .inkSpread)
        XCTAssertEqual(dstReader.pageTurnTuning.speedScale, 1.35, accuracy: 0.001)
        XCTAssertEqual(dstReader.shelfLayoutMode, .kaleidoscope)
        XCTAssertEqual(dstReader.hiddenOptionalTabRawValues, ["aiCompanion", "journal"])
        XCTAssertEqual(dstReader.visiblePrimaryTabs, [.bookshelf, .discover, .settings])
        XCTAssertTrue(dstContextual.overrideTheme)
        XCTAssertEqual(dstContextual.dialogueHighlightStyle, .liquidGlassBubbles)
        XCTAssertTrue(dstSmartFormat.isEnabled)
        XCTAssertFalse(dstSmartFormat.splitDialogue)
        XCTAssertEqual(dstVocab.entries.first?.word, "ephemeral")
        XCTAssertEqual(dstCodex.allEntries.first?.name, "化神境")
        XCTAssertEqual(dstStudy.markdown(for: bookID, chapterIndex: 2), "重要伏笔记录")
        XCTAssertTrue(dstScene.isEnabled)
        XCTAssertEqual(dstScene.nightStartHour, 22)
        let restoredChars = try dstContainer.mainContext.fetch(FetchDescriptor<BookCharacterEntry>())
        XCTAssertEqual(restoredChars.count, 1)
        XCTAssertEqual(restoredChars.first?.name, "赵玖")
    }

    @MainActor
    func testSelectiveBackupScopeFiltersBuildPayloadAndMergeRestore() throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        let srcContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let dstContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))

        let book = Book(
            title: "凡人修仙传",
            author: "忘语",
            sourceType: .legadoSource,
            sourceIdentifier: "https://src.example.com",
            bookURL: "https://src.example.com/book/1"
        )
        srcContainer.mainContext.insert(book)
        srcContainer.mainContext.insert(BookSourceRecord(sourceURL: "https://src.example.com", name: "测试源", rawJSON: "{}"))
        srcContainer.mainContext.insert(ReplaceRule(name: "去广告", pattern: "广告", replacement: "", isRegex: false, isEnabled: true, scope: "all"))
        srcContainer.mainContext.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, paragraphExcerpt: "摘录", content: "批注"))
        try srcContainer.mainContext.save()

        let srcSuite = "test.scope.src.\(UUID().uuidString)"
        let dstSuite = "test.scope.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }
        let srcReader = ReaderSettingsStore(defaults: srcDefaults)
        srcReader.globalFontSize = 25

        // 1. Export only booksAndProgress (everything else OFF)
        let booksOnlyScope = WebDAVBackupScope(
            booksAndProgress: true,
            sourcesAndRules: false,
            notesAndStudy: false,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: false
        )
        let booksOnlyPayload = try WebDAVSyncService.buildPayload(
            from: srcContainer.mainContext,
            defaults: srcDefaults,
            includeInlineThemeAssets: false,
            scope: booksOnlyScope
        )
        XCTAssertEqual(booksOnlyPayload.books.count, 1)
        XCTAssertTrue(booksOnlyPayload.bookSources.isEmpty)
        XCTAssertTrue(booksOnlyPayload.replaceRules.isEmpty)
        XCTAssertTrue(booksOnlyPayload.notes.isEmpty)
        XCTAssertNil(booksOnlyPayload.preferences)
        XCTAssertNil(booksOnlyPayload.themes)
        XCTAssertNil(booksOnlyPayload.extendedData?.readerSettings)

        // 2. Full export, then restore with only sourcesAndRules ON
        let fullPayload = try WebDAVSyncService.buildPayload(
            from: srcContainer.mainContext,
            defaults: srcDefaults,
            includeInlineThemeAssets: false,
            scope: .all
        )
        let sourcesOnlyScope = WebDAVBackupScope(
            booksAndProgress: false,
            sourcesAndRules: true,
            notesAndStudy: false,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: false
        )
        let summary = try WebDAVSyncService.mergeRestore(
            fullPayload,
            into: dstContainer.mainContext,
            defaults: dstDefaults,
            scope: sourcesOnlyScope
        )
        XCTAssertEqual(summary.booksAdded, 0)
        XCTAssertEqual(summary.notesAdded, 0)
        XCTAssertEqual(summary.sourcesMerged, 1)
        XCTAssertEqual(summary.rulesMerged, 1)
        let dstReader = ReaderSettingsStore(defaults: dstDefaults)
        XCTAssertNotEqual(dstReader.globalFontSize, 25)
    }

    private func progressDTO(id: UUID = UUID(), source: BookSourceType, seconds: Int?, version: Int?) -> BookBackupDTO {
        BookBackupDTO(id: id, title: "进度", author: "", intro: "", sourceTypeRaw: source.rawValue,
            sourceIdentifier: "source", bookURL: "book", tocURL: "", coverRemoteURL: nil,
            currentChapterIndex: 0, currentCharOffset: 83, audioResumeSeconds: seconds, audioProgressVersion: version,
            totalChapters: 2, isPinned: false, shelfGroup: "", lastReadAt: .now, bookmarks: [])
    }
}

private final class DAVResponseSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Int, [String: String], Data)]
    init(_ replies: [(Int, [String: String], Data)]) { self.replies = replies }
    func next() -> (Int, [String: String], Data) {
        lock.withLock { replies.isEmpty ? (500, [:], Data()) : replies.removeFirst() }
    }
}

private final class DAVFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let respond: (URLRequest) -> (Int, [String: String], Data)
    init(_ respond: @escaping (URLRequest) -> (Int, [String: String], Data)) { self.respond = respond }
    var requests: [URLRequest] { lock.withLock { recorded } }
    func response(for request: URLRequest) -> (Int, [String: String], Data) {
        lock.withLock { recorded.append(request) }
        return respond(request)
    }
}

private final class DAVProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: DAVFixture] = [:]
    static func register(_ fixture: DAVFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let fixture = Self.lock.withLock({ Self.fixtures[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let (status, headers, data) = fixture.response(for: request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
