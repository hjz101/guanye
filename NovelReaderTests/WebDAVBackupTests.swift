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
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self])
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
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self])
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

private final class DAVProtocol: URLProtocol, @unchecked Sendable {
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
