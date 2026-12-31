import Foundation
import SwiftData
import Testing
@testable import NovelReader

private final class IncrementalDAVMockProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: (URLRequest) -> (Int, [String: String], Data)] = [:]

    static func register(host: String, handler: @escaping (URLRequest) -> (Int, [String: String], Data)) {
        lock.lock()
        handlers[host] = handler
        lock.unlock()
    }

    static func unregister(host: String) {
        lock.lock()
        handlers.removeValue(forKey: host)
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.lock.unlock()
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let (status, headers, data) = handler(request)
        if let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) {
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        }
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class IncrementalDAVMemoryServer: @unchecked Sendable {
    let host = "inc-\(UUID().uuidString.lowercased()).dav.test"
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var etags: [String: String] = [:]
    private(set) var putPaths: [String] = []

    func seedFile(path: String, data: Data, etag: String) {
        lock.lock()
        files[path] = data
        etags[path] = etag
        lock.unlock()
    }

    func putCount(matching suffix: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return putPaths.filter { $0.hasSuffix(suffix) }.count
    }

    func storedData(matching suffix: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return files.first(where: { $0.key.hasSuffix(suffix) })?.value
    }

    func makeService(folder: String, store: WebDAVVersionStore) -> WebDAVSyncService {
        IncrementalDAVMockProtocol.register(host: host) { [weak self] req in
            guard let self, let url = req.url else { return (500, [:], Data()) }
            return self.handle(req, path: url.path)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [IncrementalDAVMockProtocol.self]
        let session = URLSession(configuration: config)
        return WebDAVSyncService(
            config: WebDAVConfigSnapshot(
                serverURL: "https://\(host)/dav/",
                username: "tester",
                password: "secret",
                remoteFolder: folder
            ),
            session: session,
            versionStore: store
        )
    }

    deinit {
        IncrementalDAVMockProtocol.unregister(host: host)
    }

    private func readBody(_ req: URLRequest) -> Data {
        if let body = req.httpBody { return body }
        guard let stream = req.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while stream.hasBytesAvailable {
            let n = stream.read(&buf, maxLength: buf.count)
            if n > 0 { out.append(buf, count: n) } else { break }
        }
        return out
    }

    private func handle(_ req: URLRequest, path: String) -> (Int, [String: String], Data) {
        let method = req.httpMethod ?? "GET"
        lock.lock()
        defer { lock.unlock() }
        switch method {
        case "MKCOL":
            return (201, [:], Data())
        case "HEAD":
            if files[path] != nil {
                return (200, etags[path].map { ["ETag": $0] } ?? [:], Data())
            }
            return (404, [:], Data())
        case "GET":
            if let data = files[path] {
                return (200, etags[path].map { ["ETag": $0] } ?? [:], data)
            }
            return (404, [:], Data())
        case "PUT":
            let body = readBody(req)
            files[path] = body
            let newTag = "\"v\(putPaths.count + 1)\""
            etags[path] = newTag
            putPaths.append(path)
            return (201, ["ETag": newTag], Data())
        case "PROPFIND":
            let prefix = path.hasSuffix("/") ? path : path + "/"
            let children = files.keys.filter { $0.hasPrefix(prefix) }.map { "<d:response><d:href>\($0)</d:href></d:response>" }.joined()
            let xml = "<?xml version=\"1.0\"?><d:multistatus xmlns:d=\"DAV:\">\(children)</d:multistatus>"
            return (207, ["Content-Type": "application/xml"], Data(xml.utf8))
        default:
            return (405, [:], Data())
        }
    }
}

@Suite("后台备份协调器")
struct BackgroundBackupCoordinatorTests {

    @Test("离开备份页面后显示后台浮窗，回到当前备份页面自动隐藏冗余浮窗")
    @MainActor
    func floatingBannerVisibilityFollowsActiveChannelAndPagePresence() {
        let coordinator = BackgroundBackupCoordinator()
        coordinator.setStateForTesting(
            webdavIsBusy: true,
            webdavAction: "backup",
            webdavProgress: WebDAVSyncProgress(
                phase: .syncingLocalBooks,
                currentItem: "正在上传《绍宋》",
                overallFraction: 0.55,
                stageCompleted: 1,
                stageTotal: 3
            )
        )

        // User is currently on WebDAV page -> pill suppressed
        coordinator.setChannelVisible(.webdav, visible: true)
        #expect(coordinator.activeFloatingBanner == nil)

        // User navigates back to Bookshelf / Reader -> pill appears with live progress
        coordinator.setChannelVisible(.webdav, visible: false)
        let banner = coordinator.activeFloatingBanner
        #expect(banner?.channel == .webdav)
        #expect(banner?.title == "WebDAV 后台备份中")
        #expect(banner?.detail == "正在上传《绍宋》 (1/3)")
        #expect(banner?.fraction == 0.55)
        #expect(banner?.canCancel == true)

        // User dismisses pill -> pill hides while task stays running
        coordinator.dismissFloatingPill()
        #expect(coordinator.activeFloatingBanner == nil)
        #expect(coordinator.isAnyBackupRunning == true)
    }

    @Test("本地备份打包中离开页面显示浮窗，完成后挂起待导出文件并在返回时光机时一次性取出")
    @MainActor
    func localBackupPendingExportHandoffSurvivesNavigation() {
        let coordinator = BackgroundBackupCoordinator()
        let fakeArchiveURL = URL(fileURLWithPath: "/tmp/guanye_test_backup.guanyebackup")

        coordinator.setStateForTesting(
            localIsBusy: true,
            localWorkingStatus: "正在打包全量数据与本地书…",
            pendingLocalExportURL: fakeArchiveURL
        )

        coordinator.setChannelVisible(.local, visible: false)
        let banner = coordinator.activeFloatingBanner
        #expect(banner?.channel == .local)
        #expect(banner?.title == "本地备份打包中")
        #expect(banner?.fraction == nil)

        // Returning to Time Machine consumes the ready archive URL exactly once
        #expect(coordinator.consumePendingLocalExportURL() == fakeArchiveURL)
        #expect(coordinator.consumePendingLocalExportURL() == nil)
    }

    @Test("观页云空间与 iCloud 在后台同步时均输出对应通道状态")
    @MainActor
    func cloudSpaceAndICloudReportBackgroundBannersWhenAway() {
        let coordinator = BackgroundBackupCoordinator()
        coordinator.setStateForTesting(cloudSpaceIsBusy: true)
        #expect(coordinator.activeFloatingBanner?.channel == .cloudSpace)

        coordinator.setStateForTesting(iCloudIsBusy: true)
        #expect(coordinator.activeFloatingBanner?.channel == .iCloud)
    }

    @Test("增量备份直接以本地覆盖未知云端版本，且无变更时跳过重复上传、仅上传变更书籍")
    @MainActor
    func incrementalBackupOverwritesRemoteAndSkipsUnchangedAssets() async throws {
        let suite = "test.inc.webdav.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = WebDAVVersionStore(suiteName: suite)
        let server = IncrementalDAVMemoryServer()
        let folder = "inc-folder"
        let service = server.makeService(folder: folder, store: store)

        // Pre-seed remote with an unknown cloud version ("remote-v99") containing an obsolete cloud book
        let remoteOnlyPayload = NovelReaderBackupPayload(
            schemaVersion: NovelReaderBackupPayload.currentSchemaVersion,
            exportedAt: .now,
            books: [
                BookBackupDTO(
                    id: UUID(),
                    title: "旧云端书",
                    author: "云端",
                    intro: "",
                    sourceTypeRaw: BookSourceType.customAPI.rawValue,
                    sourceIdentifier: "cloud",
                    bookURL: "https://cloud.test/old",
                    tocURL: "",
                    coverRemoteURL: nil,
                    currentChapterIndex: 9,
                    currentCharOffset: 0,
                    totalChapters: 10,
                    isPinned: false,
                    shelfGroup: "默认",
                    lastReadAt: .now,
                    bookmarks: []
                )
            ],
            bookSources: [],
            replaceRules: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        server.seedFile(
            path: "/dav/\(folder)/\(WebDAVSyncService.backupFileName)",
            data: try encoder.encode(remoteOnlyPayload),
            etag: "\"remote-v99\""
        )

        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let localBookA = Book(title: "本地书A", author: "甲", sourceType: .localPDF, totalChapters: 1)
        let localBookB = Book(title: "本地书B", author: "乙", sourceType: .localPDF, totalChapters: 1)
        ctx.insert(localBookA)
        ctx.insert(localBookB)
        try ctx.save()

        let dirA = WebDAVSyncService.localBookDirectory(for: localBookA.id)
        let dirB = WebDAVSyncService.localBookDirectory(for: localBookB.id)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try Data("book-a-v1".utf8).write(to: dirA.appendingPathComponent("a.pdf"))
        try Data("book-b-v1".utf8).write(to: dirB.appendingPathComponent("b.pdf"))
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let scope = WebDAVBackupScope(
            booksAndProgress: true,
            sourcesAndRules: true,
            notesAndStudy: true,
            readerPreferences: true,
            customTemplates: true,
            themes: false,
            localBooks: true
        )

        // 1. First incremental backup overwrites unknown cloud version directly (NO restore of "旧云端书" into local!)
        _ = try await service.uploadCurrentSnapshot(from: ctx, scope: scope, forceOverwrite: true, incremental: true)
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 1)
        #expect(server.putCount(matching: "\(localBookA.id.uuidString).zip") == 1)
        #expect(server.putCount(matching: "\(localBookB.id.uuidString).zip") == 1)
        let localTitlesAfterFirst = try ctx.fetch(FetchDescriptor<Book>()).map(\.title)
        #expect(!localTitlesAfterFirst.contains("旧云端书"))
        let remoteAfterFirst = try await service.downloadBackup()
        #expect(Set(remoteAfterFirst.books.map(\.title)) == Set(["本地书A", "本地书B"]))

        // 2. Second backup with zero changes skips snapshot JSON AND skips both unchanged local books
        var secondProgress: WebDAVSyncProgress?
        _ = try await service.uploadCurrentSnapshot(
            from: ctx,
            scope: scope,
            forceOverwrite: true,
            incremental: true,
            onDetailedProgress: { secondProgress = $0 }
        )
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 1)
        #expect(server.putCount(matching: "\(localBookA.id.uuidString).zip") == 1)
        #expect(server.putCount(matching: "\(localBookB.id.uuidString).zip") == 1)
        #expect(secondProgress?.completedStages.contains { $0.contains("增量跳过") } == true)

        // 3. Modify ONLY book A's local file & progress -> uploads snapshot JSON + ONLY book A (book B still skipped!)
        localBookA.currentChapterIndex = 1
        try ctx.save()
        try Data("book-a-v2-updated-content".utf8).write(to: dirA.appendingPathComponent("a.pdf"))

        _ = try await service.uploadCurrentSnapshot(from: ctx, scope: scope, forceOverwrite: true, incremental: true)
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 2)
        #expect(server.putCount(matching: "\(localBookA.id.uuidString).zip") == 2)
        #expect(server.putCount(matching: "\(localBookB.id.uuidString).zip") == 1)
    }

    @Test("静默自动同步在本地无变更时跳过云端更新版本，变更覆盖异版云端前归档旧快照至 history-0..4.json，且本地书恢复上限对齐 120 MiB")
    @MainActor
    func silentAutoSyncProtectsNewerRemoteAndArchivesPriorRemoteBeforeOverwrite() async throws {
        let suite = "test.silent.webdav.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = WebDAVVersionStore(suiteName: suite)
        let server = IncrementalDAVMemoryServer()
        let folder = "silent-folder"
        let service = server.makeService(folder: folder, store: store)

        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let bookID = UUID()
        let localBook = Book(
            id: bookID,
            title: "剑来",
            author: "烽火戏诸侯",
            sourceType: .customAPI,
            sourceIdentifier: "src",
            bookURL: "https://book.test/jianlai",
            currentChapterIndex: 3,
            currentCharOffset: 100,
            totalChapters: 50
        )
        ctx.insert(localBook)
        try ctx.save()

        let silentScope = WebDAVBackupScope.all.forSilentAutoSync

        // 1. Initial silent sync uploads chapter 3
        _ = try await service.uploadCurrentSnapshot(
            from: ctx,
            scope: silentScope,
            syncThemeAssets: false,
            syncLocalBooks: false,
            forceOverwrite: true,
            incremental: true,
            isSilentAutoSync: true
        )
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 1)

        // 2. Another device uploads newer progress (chapter 18) with a newer ETag
        let deviceBPayload = NovelReaderBackupPayload(
            schemaVersion: NovelReaderBackupPayload.currentSchemaVersion,
            exportedAt: .now,
            books: [
                BookBackupDTO(
                    id: bookID,
                    title: "剑来",
                    author: "烽火戏诸侯",
                    intro: "",
                    sourceTypeRaw: BookSourceType.customAPI.rawValue,
                    sourceIdentifier: "src",
                    bookURL: "https://book.test/jianlai",
                    tocURL: "",
                    coverRemoteURL: nil,
                    currentChapterIndex: 18,
                    currentCharOffset: 520,
                    totalChapters: 50,
                    isPinned: false,
                    shelfGroup: "",
                    lastReadAt: .now,
                    bookmarks: []
                )
            ],
            bookSources: [],
            replaceRules: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        server.seedFile(
            path: "/dav/\(folder)/\(WebDAVSyncService.backupFileName)",
            data: try encoder.encode(deviceBPayload),
            etag: "\"device-b-v2\""
        )

        // 3. Unchanged local device enters background: HEAD returns 200 with newer ETag -> must skip and preserve chapter 18!
        _ = try await service.uploadCurrentSnapshot(
            from: ctx,
            scope: silentScope,
            syncThemeAssets: false,
            syncLocalBooks: false,
            forceOverwrite: true,
            incremental: true,
            isSilentAutoSync: true
        )
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 1)
        let preservedRemote = try await service.downloadBackup()
        #expect(preservedRemote.books.first?.currentChapterIndex == 18)

        // 4. Local device advances to chapter 25 and syncs: archives prior remote (chapter 18) into history-0..4.json before overwriting!
        let rawSlot = UserDefaults.standard.integer(forKey: "webdav.historySlot")
        let expectedSlot = ((rawSlot % 5) + 5) % 5
        localBook.currentChapterIndex = 25
        try ctx.save()

        _ = try await service.uploadCurrentSnapshot(
            from: ctx,
            scope: silentScope,
            syncThemeAssets: false,
            syncLocalBooks: false,
            forceOverwrite: true,
            incremental: true,
            isSilentAutoSync: true
        )
        #expect(server.putCount(matching: WebDAVSyncService.backupFileName) == 2)
        let overwrittenRemote = try await service.downloadBackup()
        #expect(overwrittenRemote.books.first?.currentChapterIndex == 25)

        let historyData = try #require(server.storedData(matching: "/history-\(expectedSlot).json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archivedSnapshot = try decoder.decode(NovelReaderBackupPayload.self, from: historyData)
        #expect(archivedSnapshot.books.first?.currentChapterIndex == 18)

        // 5. Local book archive restore limits allow 64-120 MiB single files and 240 MiB total
        let limits = WebDAVSyncService.localBookArchiveSafetyLimits
        #expect(limits.maxFileBytes == UInt64(WebDAVSyncService.maxSingleLocalBookBytes))
        #expect(limits.maxTotalBytes == UInt64(WebDAVSyncService.maxSingleLocalBookBytes) * 2)
    }
}
