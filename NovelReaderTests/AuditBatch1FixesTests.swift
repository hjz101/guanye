import Foundation
import SwiftData
import UIKit
import XCTest
import ZIPFoundation
@testable import NovelReader

final class AuditBatch1FixesTests: XCTestCase {

    // MARK: - Task 1: Vertical Continuous Scroll State Sync, Window Cap, Anchor & Highlights

    @MainActor
    func testVerticalTailChapterUpdatesCharOffsetAIContextBookmarkETAAndHighlights() async throws {
        let suite = "AuditBatch1.Vertical.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self, ReplaceRule.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let book = Book(title: "竖排审计测试书", author: "作者", sourceType: .localTXT, sourceIdentifier: "audit-vertical-1")
        context.insert(book)
        let ch0 = Chapter(index: 0, title: "第一章 启程", url: "ch0", book: book)
        let ch1 = Chapter(index: 1, title: "第二章 远行", url: "ch1", book: book)
        context.insert(ch0)
        context.insert(ch1)
        book.totalChapters = 2
        try context.save()

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical

        let ch0Body = "第一章首段内容，绝不应混入第二章书签。\n第一章次段内容。"
        let ch1Para0 = "第二章第零段，长安城外秋风渐起。"
        let ch1Para1 = "第二章第一段，远行客独上高楼望明月。"
        let ch1Body = "\(ch1Para0)\n\(ch1Para1)"

        let vm = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: settings,
            chapterResolver: { chapter in
                ParsedStructuredChapter(plainText: chapter.index == 0 ? ch0Body : ch1Body, comments: .empty)
            }
        )
        defer { vm.setPrivacyLocked(true) }

        await vm.loadInitialChapter()
        if let anchor = vm.pendingVerticalScrollAnchor {
            vm.didApplyVerticalScrollAnchor(anchor)
        }
        await vm.appendNextVerticalChapterIfNeeded()
        XCTAssertEqual(vm.verticalTailSegments.count, 1)

        // Scroll into chapter 1 (tail segment)
        vm.activateScrolledVerticalChapter(to: 1)
        let tailSegment = try XCTUnwrap(vm.verticalTailSegments.first)
        XCTAssertEqual(vm.currentChapterIndex, 1)
        XCTAssertEqual(vm.renderToken, tailSegment.renderToken)

        // 1. UTF-16 offset aligns with rendered CoreText offset (chapter title + newline + paragraph 0 + newline)
        vm.updateVerticalReadingPosition(paragraphIndex: 1, renderToken: tailSegment.renderToken)
        let expectedOffset = "\(ch1.title)\n\(ch1Para0)\n".utf16.count
        XCTAssertEqual(vm.currentCharOffset, expectedOffset)

        // 2. AI visible context updates for tail chapter
        vm.markAIParagraphVisible(1, text: ch1Para1)
        XCTAssertTrue(vm.aiReadContextText.contains(ch1Para1))
        XCTAssertFalse(vm.aiReadContextText.contains("第一章"))

        // 3. Bookmark in tail chapter uses tail paragraph preview, never chapter 0 pageSlices
        vm.toggleBookmark()
        let createdBookmark = try XCTUnwrap(book.bookmarks.first)
        XCTAssertEqual(createdBookmark.chapterIndex, 1)
        XCTAssertEqual(createdBookmark.charOffset, expectedOffset)
        XCTAssertTrue(createdBookmark.excerpt.contains("第二章第一段"))
        XCTAssertFalse(createdBookmark.excerpt.contains("第一章"))

        // 4. Remaining ETA works cleanly in tail chapter
        XCTAssertFalse(vm.chapterRemainingETAText.isEmpty)

        // 5. Chapter comment anchor uses local-chapter-<index> and passes commentAnchor(for:) validation
        let chapterAnchor = vm.chapterCommentAnchor(for: tailSegment)
        XCTAssertEqual(chapterAnchor.id, "local-chapter-1")
        let selection = vm.commentSelection(for: chapterAnchor)
        XCTAssertNotNil(vm.commentAnchor(for: selection))
        vm.submitLocalNote("第二章写得真好", for: selection)
        XCTAssertEqual(vm.verticalTailSegments.first?.localNotes.filter { $0.paragraphIndex == -1 }.count, 1)

        // 6. Highlighting immediately syncs back to verticalTailSegments
        vm.toggleHighlight(paragraphIndex: 1, paragraphText: ch1Para1, color: .amber)
        XCTAssertEqual(vm.verticalTailSegments.first?.highlights[1], HighlightInkColor.amber.hex)
    }

    @MainActor
    func testVerticalTailSegmentsWindowCapAndAppendTaskCancellation() async throws {
        let suite = "AuditBatch1.VerticalCap.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self, ReplaceRule.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let book = Book(title: "竖排窗口测试书", author: "作者", sourceType: .localTXT, sourceIdentifier: "audit-vertical-cap")
        context.insert(book)
        for i in 0..<10 {
            let ch = Chapter(index: i, title: "第\(i + 1)章", url: "ch\(i)", book: book)
            context.insert(ch)
        }
        book.totalChapters = 10
        try context.save()

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical

        let vm = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: settings,
            chapterResolver: { chapter in
                ParsedStructuredChapter(plainText: "第\(chapter.index + 1)章正文第一段。\n第二段。", comments: .empty)
            }
        )
        defer { vm.setPrivacyLocked(true) }

        await vm.loadInitialChapter()
        for _ in 1..<10 {
            await vm.appendNextVerticalChapterIfNeeded()
        }
        XCTAssertEqual(vm.verticalTailSegments.count, ReaderViewModel.maxVerticalTailSegments)
        XCTAssertEqual(vm.lastLoadedVerticalChapterIndex, 9)
        XCTAssertEqual(vm.verticalTailSegments.first?.chapterIndex, 4)

        // Verify verticalAppendTask tracks in-flight append and cancels on chapter cancel
        let slowVM = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: settings,
            chapterResolver: { chapter in
                if chapter.index == 1 {
                    try await Task.sleep(for: .seconds(5))
                }
                return ParsedStructuredChapter(plainText: "第\(chapter.index + 1)章正文。", comments: .empty)
            }
        )
        defer { slowVM.setPrivacyLocked(true) }

        await slowVM.loadInitialChapter()
        let appendDriver = Task {
            await slowVM.appendNextVerticalChapterIfNeeded()
        }
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertNotNil(slowVM.verticalAppendTask)
        slowVM.cancelChapterLoading()
        await appendDriver.value
        XCTAssertNil(slowVM.verticalAppendTask)
        XCTAssertTrue(slowVM.verticalTailSegments.isEmpty)
    }

    // MARK: - Task 2: .red Archive Size Limit & Path Traversal Protection

    @MainActor
    func testRedArchiveRejectsOversizedFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch1_RedSize_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let oversizedFile = dir.appendingPathComponent("huge.red")
        FileManager.default.createFile(atPath: oversizedFile.path, contents: ExternalThemeImportAdapter.redMagicHeader)
        let handle = try FileHandle(forWritingTo: oversizedFile)
        try handle.truncate(atOffset: UInt64(ExternalThemeImportAdapter.maximumRedArchiveBytes) + 1)
        try handle.close()

        let assetStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("assets", isDirectory: true))
        XCTAssertThrowsError(try ExternalThemeImportAdapter.importRedArchive(from: oversizedFile, assetStore: assetStore))
    }

    @MainActor
    func testRedArchiveBlocksPathTraversalInAssetIDsAndReaderSchema() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch1_RedTraversal_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = makeTinyPNGData()
        let decoyDir = dir.appendingPathComponent("outside_secret", isDirectory: true)
        try FileManager.default.createDirectory(at: decoyDir, withIntermediateDirectories: true)
        let decoyImage = decoyDir.appendingPathComponent("secret.png")
        try png.write(to: decoyImage)

        let staging = dir.appendingPathComponent("staging", isDirectory: true)
        let schemaDir = staging.appendingPathComponent("reader_schema/safe_schema", isDirectory: true)
        try FileManager.default.createDirectory(at: schemaDir, withIntermediateDirectories: true)

        let themeJSON = """
        {
          "name": "安全测试主题",
          "light": {
            "primaryColor": "#FF336699",
            "coverGalleryId": "../../outside_secret",
            "navbarPackId": "../escape",
            "readerColorSchemaId": "safe_schema"
          }
        }
        """
        try Data(themeJSON.utf8).write(to: staging.appendingPathComponent("theme.json"))

        let schemaJSON = """
        {
          "backgroundColor": "#FFF8F4EC",
          "textColor": "#FF222222",
          "backgroundImage": "../../../../../\(decoyDir.lastPathComponent)/secret.png"
        }
        """
        try Data(schemaJSON.utf8).write(to: schemaDir.appendingPathComponent("schema.json"))

        let innerZip = dir.appendingPathComponent("inner.zip")
        try FileManager.default.zipItem(at: staging, to: innerZip, shouldKeepParent: false)

        var redBytes = Data(ExternalThemeImportAdapter.redMagicHeader)
        redBytes.append(try Data(contentsOf: innerZip))
        let redFile = dir.appendingPathComponent("traversal.red")
        try redBytes.write(to: redFile)

        let assetStore = ThemeAssetStore(directoryURL: dir.appendingPathComponent("assets", isDirectory: true))
        let result = try ExternalThemeImportAdapter.importRedArchive(from: redFile, assetStore: assetStore)

        XCTAssertTrue(result.pack.chrome.defaultCoverLightFilenames.isEmpty)
        XCTAssertTrue(result.pack.iconOverrides.isEmpty)
        XCTAssertNil(result.pack.readerPaper.backgroundImageFilename)
        XCTAssertEqual(result.pack.readerPaper.lightBackgroundHex, "#F8F4EC")
    }

    // MARK: - Task 3: WebArticleImporter SSRF Protection & Regex Fix

    private func makeTestURL(scheme: String = "https", host: String, path: String = "/probe") -> URL {
        if host.contains(":"), !host.hasPrefix("["), let ipv6URL = URL(string: "\(scheme)://[\(host)]\(path)") {
            return ipv6URL
        }
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.path = path
        return comps.url ?? URL(string: "\(scheme)://\(host)\(path)")!
    }

    func testWebArticleImporterIsSafePublicURLBlocksNonPublicIPs() {
        let blockedHosts = [
            "127.0.0.1",
            "127.255.255.254",
            "10.0.0.1",
            "172.16.0.1",
            "172.31.255.254",
            "192.168.1.1",
            "169.254.10.20",
            "100.64.0.1",
            "100.127.255.254",
            "0.0.0.0",
            "0.1.2.3",
            "::1",
            "::",
            "fc00::1",
            "fd12:3456::1",
            "fe80::1",
            "::ffff:127.0.0.1",
            "::ffff:10.0.0.1",
            "localhost",
            "printer.local"
        ]
        for host in blockedHosts {
            let url = makeTestURL(scheme: "http", host: host)
            XCTAssertFalse(WebArticleImporter.isSafePublicURL(url), "Should block \(host)")
        }

        let allowedHosts = [
            "example.com",
            "8.8.8.8",
            "172.32.0.1",
            "100.63.0.1",
            "2606:4700:4700::1111"
        ]
        for host in allowedHosts {
            let url = makeTestURL(scheme: "https", host: host, path: "/article")
            XCTAssertTrue(WebArticleImporter.isSafePublicURL(url), "Should allow \(host)")
        }
    }

    func testWebArticleImporterBlocksRedirectToLoopback() async {
        RedirectBlockingURLProtocol.requestedURLs = []
        RedirectBlockingURLProtocol.redirectTarget = makeTestURL(scheme: "http", host: "127.0.0.1", path: "/internal")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RedirectBlockingURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let startURL = makeTestURL(scheme: "https", host: "example.com", path: "/redirect-me")
        do {
            _ = try await WebArticleImporter.fetchAndExtract(
                urlString: startURL.absoluteString,
                session: session
            )
            XCTFail("Expected redirect to loopback to be blocked")
        } catch let error as WebArticleExtractor.ExtractionError {
            guard case .blockedHost = error else {
                XCTFail("Expected .blockedHost, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertFalse(
            RedirectBlockingURLProtocol.requestedURLs.contains(where: { $0.host == "127.0.0.1" }),
            "Redirect target loopback must never be requested"
        )
    }

    func testWebArticleExtractorCollapsesSpacesAndTabsWithRegex() throws {
        let html = """
        <html>
        <head><title>空白折叠测试</title></head>
        <body>
            <article>
                <p>第一段   包含\t\t多个连续空格与制表符，确保正文字符数超过提取阈值，从而验证正则替换已经正确生效。</p>
                <p>第二段同样\t   包含多余空白，用来确认每段都会被干净地折叠为单个空格。</p>
            </article>
        </body>
        </html>
        """
        let article = try WebArticleExtractor.extract(
            html: html,
            sourceURL: makeTestURL(scheme: "https", host: "example.com", path: "/article")
        )
        XCTAssertFalse(article.bodyText.contains("\t"))
        XCTAssertFalse(article.bodyText.contains("  "))
        XCTAssertTrue(article.bodyText.contains("第一段 包含 多个连续空格与制表符"))
    }

    // MARK: - Task 4: BackgroundUpdateNotifier Duplicate Keys, Directory Merge & Save Guard

    @MainActor
    func testBackgroundUpdateNotifierMergesDirectoryAndAbortsOnSaveFailure() async throws {
        let suite = "AuditBatch1.BgUpdate.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let bookURL = makeTestURL(scheme: "https", host: "example.com", path: "/book/1").absoluteString
        let ch0URL = makeTestURL(scheme: "https", host: "example.com", path: "/ch/0").absoluteString
        let ch1URL = makeTestURL(scheme: "https", host: "example.com", path: "/ch/1").absoluteString
        let ch1DupURL = makeTestURL(scheme: "https", host: "example.com", path: "/ch/1-dup").absoluteString

        let book = Book(
            title: "连载追更测试",
            author: "作者",
            sourceType: .customAPI,
            sourceIdentifier: "api-book-1",
            bookURL: bookURL,
            totalChapters: 1
        )
        context.insert(book)
        let ch0 = Chapter(index: 0, title: "第一章", url: ch0URL, book: book)
        context.insert(ch0)
        try context.save()

        let notifier = BackgroundUpdateNotifier(defaults: defaults)

        // 1. Save failure aborts without updating lastRunAt, lastSummary, or sending notification
        var sentNotifications: [(String, String)] = []
        let failedResult = await notifier.performSilentUpdateCheck(
            modelContainer: container,
            chapterFetcher: { _, _, _, _ in
                [
                    ChapterMeta(index: 0, title: "第一章", url: ch0URL),
                    ChapterMeta(index: 1, title: "第二章", url: ch1URL),
                    ChapterMeta(index: 1, title: "第二章重复键", url: ch1DupURL)
                ]
            },
            saveContext: { _ in
                throw NSError(domain: "AuditBatch1", code: 500, userInfo: [NSLocalizedDescriptionKey: "Disk full"])
            },
            notificationSender: { title, body in
                sentNotifications.append((title, body))
            }
        )
        XCTAssertFalse(failedResult)
        XCTAssertNil(notifier.lastRunAt)
        XCTAssertTrue(notifier.lastSummary.isEmpty)
        XCTAssertTrue(sentNotifications.isEmpty)

        // 2. Successful run merges online directory cleanly (deduplicating duplicate chapter index) and notifies
        let successResult = await notifier.performSilentUpdateCheck(
            modelContainer: container,
            chapterFetcher: { _, _, _, _ in
                [
                    ChapterMeta(index: 0, title: "第一章", url: ch0URL),
                    ChapterMeta(index: 1, title: "第二章", url: ch1URL),
                    ChapterMeta(index: 1, title: "第二章重复键", url: ch1DupURL)
                ]
            },
            notificationSender: { title, body in
                sentNotifications.append((title, body))
            }
        )
        XCTAssertTrue(successResult)
        XCTAssertNotNil(notifier.lastRunAt)
        XCTAssertFalse(notifier.lastSummary.isEmpty)
        XCTAssertEqual(sentNotifications.count, 1)

        let verifyContext = ModelContext(container)
        let savedBook = try XCTUnwrap(try verifyContext.fetch(FetchDescriptor<Book>()).first)
        XCTAssertEqual(savedBook.totalChapters, 2)
        XCTAssertEqual(savedBook.chapters.count, 2)
    }

    // MARK: - Helpers

    private func makeTinyPNGData(color: UIColor = .systemBlue) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        return renderer.pngData { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }
}

private final class RedirectBlockingURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestedURLs: [URL] = []
    nonisolated(unsafe) static var redirectTarget: URL = {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.path = "/internal"
        return comps.url!
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.requestedURLs.append(url)
        if url.host == "example.com" {
            let redirectResponse = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": Self.redirectTarget.absoluteString]
            )!
            let redirectedReq = URLRequest(url: Self.redirectTarget)
            client?.urlProtocol(self, wasRedirectedTo: redirectedReq, redirectResponse: redirectResponse)
            client?.urlProtocol(self, didReceive: redirectResponse, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("secret".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
