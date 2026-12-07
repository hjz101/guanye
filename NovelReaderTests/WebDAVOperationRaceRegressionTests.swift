import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class WebDAVOperationRaceRegressionTests: XCTestCase {
    func testUploadCapturedBeforeConcurrentRestoreCannotOverwriteRestoredRemoteData() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                             ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let localBook = Book(title: "本地已有 A", sourceType: .customAPI, bookURL: "https://book.test/a")
        context.insert(localBook)
        try context.save()
        let suite = "AuditWebDAVRace.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let themeDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let themes = ThemeManager(defaults: defaults, storageDirectory: themeDirectory)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: themeDirectory) }
        let staleSnapshot = try WebDAVSyncService.buildPayload(from: context, themeManager: themes)
        let remoteBookID = UUID()
        let remoteBook = BookBackupDTO(id: remoteBookID, title: "另一设备新增 B", author: "作者", intro: "",
            sourceTypeRaw: BookSourceType.customAPI.rawValue, sourceIdentifier: "source", bookURL: "https://book.test/b", tocURL: "", coverRemoteURL: nil,
            currentChapterIndex: 0, currentCharOffset: 0, totalChapters: 1, isPinned: false, shelfGroup: "", lastReadAt: .now, bookmarks: [])
        let freshRemote = NovelReaderBackupPayload(schemaVersion: 3, exportedAt: .now,
            books: staleSnapshot.books + [remoteBook], bookSources: [], replaceRules: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let fixture = AuditDAVGate(remoteData: try encoder.encode(freshRemote))
        let host = UUID().uuidString.lowercased() + ".audit-dav.test"
        AuditDAVGateProtocol.register(fixture, host: host)
        defer { AuditDAVGateProtocol.remove(host: host) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuditDAVGateProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let versionStore = WebDAVVersionStore(suiteName: suite)
        let service = WebDAVSyncService(config: WebDAVConfigSnapshot(serverURL: "https://" + host,
            username: "audit", password: "audit", remoteFolder: "backups"), session: session, versionStore: versionStore)
        let scope = try service.backupFileURL().absoluteString + "\naudit"
        await versionStore.replace(.etag("\"v1\""), for: scope, expected: nil)

        // Restore owns the gate and is held mid-GET; the upload has to wait for it and can only
        // build its snapshot afterwards, so the snapshot it writes must already contain B.
        fixture.holdGET = true
        let restore = Task { try await service.restoreBackup(into: context, themeManager: themes) }
        defer { restore.cancel() }
        try await waitUntil { fixture.hasHeldGET }
        let upload = Task { try await service.uploadCurrentSnapshot(from: context, themeManager: themes) }
        defer { upload.cancel() }
        try await Task.sleep(for: .milliseconds(120))
        fixture.releaseGET()
        let summary = try await restore.value
        XCTAssertEqual(summary.booksAdded, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Book>()), 2)
        let restoredBase = await versionStore.version(for: scope)
        XCTAssertEqual(restoredBase, .etag("\"v2\""))

        do { try await upload.value } catch { /* A rejected stale operation is safe. */ }
        XCTAssertFalse(fixture.sawEmptyPUTBody, "Fixture could not read the production PUT body")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let remoteAfterUpload = try decoder.decode(NovelReaderBackupPayload.self, from: fixture.remoteData)
        XCTAssertTrue(remoteAfterUpload.books.contains { $0.id == remoteBookID },
            "An upload captured before restore overwrote the newly accepted v2 cloud backup and removed book B")
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Audit MKCOL gate was not reached in 3 seconds")
        throw URLError(.timedOut)
    }
}

private final class AuditDAVGate: @unchecked Sendable {
    private let lock = NSLock()
    private var storedData: Data
    private var heldMKCOL: AuditDAVGateProtocol?
    private var heldGET: AuditDAVGateProtocol?
    var holdMKCOL = false
    var holdGET = false
    private var version = "\"v2\""
    private var emptyPUTBody = false
    init(remoteData: Data) { storedData = remoteData }
    var hasHeldMKCOL: Bool { lock.withLock { heldMKCOL != nil } }
    var hasHeldGET: Bool { lock.withLock { heldGET != nil } }
    var remoteData: Data { lock.withLock { storedData } }
    var sawEmptyPUTBody: Bool { lock.withLock { emptyPUTBody } }

    func handle(_ transport: AuditDAVGateProtocol) {
        if transport.request.httpMethod == "MKCOL" {
            let shouldHold = lock.withLock { () -> Bool in
                guard holdMKCOL, heldMKCOL == nil else { return false }
                heldMKCOL = transport
                return true
            }
            if shouldHold { return }
            transport.reply(status: 201, headers: [:], data: Data())
            return
        }
        if transport.request.httpMethod == "GET" {
            let shouldHold = lock.withLock { () -> Bool in
                guard holdGET, heldGET == nil else { return false }
                heldGET = transport
                return true
            }
            if shouldHold { return }
            let reply = lock.withLock { (storedData, version) }
            transport.reply(status: 200, headers: ["ETag": reply.1], data: reply.0)
            return
        }
        if transport.request.httpMethod == "PUT" {
            let body = Self.body(of: transport.request)
            let condition = transport.request.value(forHTTPHeaderField: "If-Match")
            let accepted = lock.withLock { () -> Bool in
                if body.isEmpty { emptyPUTBody = true }
                guard condition == version, !body.isEmpty else { return false }
                storedData = body
                version = "\"v3\""
                return true
            }
            transport.reply(status: accepted ? 204 : 412, headers: ["ETag": "\"v3\""], data: Data())
            return
        }
        transport.reply(status: 405, headers: [:], data: Data())
    }

    func releaseGET() {
        let reply = lock.withLock { () -> (AuditDAVGateProtocol?, Data, String) in
            defer {
                heldGET = nil
                holdGET = false
            }
            return (heldGET, storedData, version)
        }
        reply.0?.reply(status: 200, headers: ["ETag": reply.2], data: reply.1)
    }

    func releaseMKCOL() {
        let transport = lock.withLock { () -> AuditDAVGateProtocol? in
            defer { heldMKCOL = nil }
            return heldMKCOL
        }
        transport?.reply(status: 405, headers: [:], data: Data())
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }
}

private final class AuditDAVGateProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: AuditDAVGate] = [:]
    static func register(_ fixture: AuditDAVGate, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let fixture = Self.lock.withLock({ Self.fixtures[request.url?.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        fixture.handle(self)
    }
    override func stopLoading() {}
    func reply(status: Int, headers: [String: String], data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
