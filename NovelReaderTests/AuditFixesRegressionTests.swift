import CoreText
import Foundation
import SwiftData
import XCTest
import ZIPFoundation
@testable import NovelReader

/// Regression coverage for the 20-finding codebase audit fixes.
@MainActor
final class AuditFixesRegressionTests: XCTestCase {

    // MARK: - 1. .qtheme symlink rejection

    func testQThemeArchiveWithSymlinkIsRejected() throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("audit-qtheme-\(UUID().uuidString)", isDirectory: true)
        let assets = staging.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let manifest = try JSONEncoder().encode(ThemePack.builtInPacks[0])
        try manifest.write(to: staging.appendingPathComponent("theme.json"))
        try fm.createSymbolicLink(at: assets.appendingPathComponent("bg.png"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))

        let archive = fm.temporaryDirectory.appendingPathComponent("audit-\(UUID().uuidString).qtheme")
        try fm.zipItem(at: staging, to: archive, shouldKeepParent: false)
        defer { try? fm.removeItem(at: archive) }

        XCTAssertThrowsError(try ThemeArchiveService.importArchive(from: archive))
    }

    // MARK: - 2. Custom HTTP TTS template: prose is never evaluated as JS

    func testTTSTemplateNeverEvaluatesBookProseAsJS() async throws {
        let config = LegadoJSContextConfig(baseUrl: "https://t.test")
        let prose = try await TTSRemoteSynthesizer.renderTemplateWithJS(
            #"{"text":"{{speakText}}"}"#, text: "hello {{1+1}} \"q\"", rateMultiplier: 1, voice: "v",
            forURL: false, escapeJSON: true, jsConfig: config
        )
        XCTAssertEqual(prose, #"{"text":"hello {{1+1}} \"q\""}"#)

        let evaluated = try await TTSRemoteSynthesizer.renderTemplateWithJS(
            "n={{1+2}}", text: "x", rateMultiplier: 1, voice: "v", forURL: false, jsConfig: config
        )
        XCTAssertEqual(evaluated, "n=3")
    }

    // MARK: - 3. CSS / SVG hardening

    func testCSSNonFiniteLengthsDoNotCrashAndSVGRejectsNonFiniteSize() {
        let css = ".title { background-size: 1e400px 99999999px; background-position: nan% 50%; }"
        let resolved = ReaderCSSStyleSheet.resolve(
            titleCSS: css, bubbleCSS: nil, godCSS: nil,
            legacyTitle: .default, legacyComments: .default, isDark: false
        )
        _ = resolved

        let tokens = ReaderSVGRenderer.ColorTokens(
            currentColorHex: "#000000", accentHex: "#111111", inkHex: "#222222", secondaryInkHex: "#333333", paperHex: "#FFFFFF"
        )
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='10' height='10'><rect width='10' height='10' fill='currentColor'/></svg>"
        XCTAssertNil(ReaderSVGRenderer.shared.rasterize(xml: svg, size: CGSize(width: CGFloat.infinity, height: 10), tokens: tokens))
        XCTAssertNotNil(ReaderSVGRenderer.shared.rasterize(xml: svg, size: CGSize(width: 99_999, height: 12), tokens: tokens))
    }

    // MARK: - 4. Redirect credential stripping

    func testRedirectCredentialStrippingRules() {
        let a = URL(string: "https://api.example.com/v1")
        XCTAssertTrue(SameOriginAuthRedirectDelegate.shouldStripCredentials(from: a, to: URL(string: "https://evil.test/x")))
        XCTAssertTrue(SameOriginAuthRedirectDelegate.shouldStripCredentials(from: a, to: URL(string: "http://api.example.com/v1")))
        XCTAssertFalse(SameOriginAuthRedirectDelegate.shouldStripCredentials(from: a, to: URL(string: "https://api.example.com/other")))
        XCTAssertFalse(SameOriginAuthRedirectDelegate.shouldStripCredentials(
            from: URL(string: "http://127.0.0.1:8080/a"), to: URL(string: "http://127.0.0.1:8080/b")))
    }

    // MARK: - 5. Diagnostic log redaction

    func testDiagnosticLogRedactsFullBearerAndBasicCredentials() {
        let bearer = AppDiagnosticLog.sanitize("Authorization: Bearer secret-token-123 next")
        XCTAssertFalse(bearer.contains("secret-token-123"))
        let basic = AppDiagnosticLog.sanitize("authorization: Basic dXNlcjpwYXNz")
        XCTAssertFalse(basic.contains("dXNlcjpwYXNz"))
    }

    // MARK: - 6. Legado cache TTL

    func testLegadoDiskCacheTTLAndLegacyValues() async throws {
        let suite = "audit.legado.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)

        store.putDiskCache(key: "plain", value: "v")
        XCTAssertEqual(store.getDiskCache(key: "plain"), "v")

        store.putDiskCache(key: "ttl", value: "v", ttlSeconds: 1)
        XCTAssertEqual(store.getDiskCache(key: "ttl"), "v")
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(store.getDiskCache(key: "ttl"), "")
    }

    // MARK: - 7. ThemePack strict decoding

    func testThemePackRejectsLegadoBookSourceJSON() {
        let json = #"{"bookSourceName":"X","bookSourceUrl":"https://a.com"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ThemePack.self, from: Data(json.utf8)))
    }

    // MARK: - 8. Legado replaceRegex forms

    func testApplyReplaceRegexSupportsAllForms() {
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(baseUrl: "https://t.test"))
        XCTAssertEqual(LegadoProvider.applyReplaceRegex("##foo##bar", using: engine, to: "a foo b"), "a bar b")
        XCTAssertEqual(LegadoProvider.applyReplaceRegex("foo##bar", using: engine, to: "a foo b"), "a bar b")
        XCTAssertEqual(LegadoProvider.applyReplaceRegex("##foo\n##b##X", using: engine, to: "foo b"), " X")
    }

    // MARK: - 9. AI companion

    func testConversationMergesConsecutiveUserTurnsAndParserSkipsThoughts() {
        var conversation = AICompanionConversation()
        conversation.beginTurn(displayText: "a", wireText: "a")
        conversation.failCurrentReply()
        conversation.beginTurn(displayText: "b", wireText: "b")
        let messages = conversation.requestMessages
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.content, "a\n\nb")

        let thought = #"{"candidates":[{"content":{"parts":[{"text":"hidden","thought":true},{"text":"shown"}]}}]}"#
        XCTAssertEqual(AICompanionSSEParser.deltaText(fromJSON: Data(thought.utf8)), "shown")

        var parser = AICompanionSSEParser()
        XCTAssertNil(parser.consume(line: "data: [DONE]"))
        XCTAssertTrue(parser.isDone)
    }

    // MARK: - 10. WebDAV theme restore keeps readerPackID

    @MainActor
    func testMergeRestoreKeepsReaderPackID() throws {
        let suite = "AuditFixesRegressionTests.readerPack.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("theme-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let themeManager = ThemeManager(defaults: defaults, storageDirectory: tempDir, assetStore: ThemeAssetStore(directoryURL: tempDir))
        let readerPack = ThemePack(id: "reader.pack", name: "阅读专属", baseSkin: .pureGlass)
        let payload = NovelReaderBackupPayload(
            schemaVersion: NovelReaderBackupPayload.currentSchemaVersion, exportedAt: .now,
            books: [], bookSources: [], replaceRules: [],
            themes: ThemeBackupDTO(customPacks: [readerPack], activePackID: nil, readerPackID: "reader.pack", bookThemeBindings: nil, assetsBase64: nil)
        )
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])

        _ = try WebDAVSyncService.mergeRestore(payload, into: container.mainContext, themeManager: themeManager, defaults: defaults)
        XCTAssertEqual(themeManager.readerPackID, "reader.pack")
    }

    // MARK: - 11. Dock visibility is tab-scoped

    func testDockHiddenStateIsScopedPerTab() {
        let dock = DockVisibilityStore()
        let token = UUID()
        dock.hide(token: token, in: .settings)
        XCTAssertTrue(dock.isHidden(for: .settings))
        XCTAssertFalse(dock.isHidden(for: .bookshelf))
        dock.show(token: token, in: .settings)
        XCTAssertFalse(dock.isHidden(for: .settings))
        XCTAssertFalse(dock.isHidden)
    }

    // MARK: - 12. LocalArchiveSafety rejects traversal & symlinks

    func testLocalArchiveSafetyRejectsTraversalAndSymlink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("archive-safety-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        XCTAssertThrowsError(try LocalArchiveSafety.sandboxedURL("../escape.txt", relativeTo: root, root: root, percentEncoded: false))

        let staging = root.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: staging.appendingPathComponent("link.txt"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let zipURL = root.appendingPathComponent("bad.zip")
        try fm.zipItem(at: staging, to: zipURL, shouldKeepParent: false)
        let archive = try Archive(url: zipURL, accessMode: .read)
        XCTAssertThrowsError(try LocalArchiveSafety.preflight(archive, destination: root.appendingPathComponent("out", isDirectory: true)))
    }

    func testPrivateVarPrefixDoesNotBreakArchiveExtractionOnRealIOS() throws {
        let fm = FileManager.default
        // Simulates real-device iOS `FileManager.default.temporaryDirectory` which starts with `/private/var/...`.
        let privateRoot = URL(fileURLWithPath: "/private/var/tmp/qtheme-private-var-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: privateRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: privateRoot) }

        // 1. LocalArchiveSafety must resolve not-yet-existing nested paths under `/private/var` cleanly.
        let safeNested = try LocalArchiveSafety.sandboxedURL(
            "assets/bg_dark.jpg",
            relativeTo: privateRoot,
            root: privateRoot,
            percentEncoded: false
        )
        XCTAssertTrue(safeNested.path.hasSuffix("/assets/bg_dark.jpg"))
        XCTAssertThrowsError(
            try LocalArchiveSafety.sandboxedURL("../escape.txt", relativeTo: privateRoot, root: privateRoot, percentEncoded: false)
        )

        // 2. ThemeArchiveService must extract a ZIP with implicit subdirectories (no explicit `assets/` dir entry) into `/private/var/...`.
        let zipURL = privateRoot.appendingPathComponent("theme.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        let manifestData = try JSONEncoder().encode(ThemePack.builtInPacks[0])
        try archive.addEntry(with: "theme.json", type: .file, uncompressedSize: Int64(manifestData.count), provider: { pos, size in
            manifestData.subdata(in: Int(pos)..<Int(pos) + size)
        })
        let dummyImage = Data([0x89, 0x50, 0x4E, 0x47])
        try archive.addEntry(with: "assets/bg_dark.jpg", type: .file, uncompressedSize: Int64(dummyImage.count), provider: { pos, size in
            dummyImage.subdata(in: Int(pos)..<Int(pos) + size)
        })

        let extractDest = privateRoot.appendingPathComponent("extract_dest", isDirectory: true)
        try fm.createDirectory(at: extractDest, withIntermediateDirectories: true)
        try ThemeArchiveService.safelyExtractArchive(at: zipURL, to: extractDest)
        XCTAssertTrue(fm.fileExists(atPath: extractDest.appendingPathComponent("assets/bg_dark.jpg").path))
        XCTAssertTrue(fm.fileExists(atPath: extractDest.appendingPathComponent("theme.json").path))
    }

    // MARK: - 13. MangaImageCache pixel memory cost

    func testMangaImageCacheUsesDecodedPixelCost() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100))
        let img = renderer.image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let cost = MangaImageCache.memoryCost(for: img)
        let minExpected = 200 * 100 * 4
        XCTAssertGreaterThanOrEqual(cost, minExpected)
    }

    // MARK: - 14. LocalLibrarySearchService finds real local TXT body

    func testLocalLibrarySearchFindsRealLocalTXTBody() async throws {
        let fm = FileManager.default
        let tempTXT = fm.temporaryDirectory.appendingPathComponent("search-test-\(UUID().uuidString).txt")
        let content = "第一章 初见\n\n长安夜雨落青砖，少年独步孤灯下。\n\n第二章 远行\n\n天明云散。"
        try content.write(to: tempTXT, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: tempTXT) }

        let imported = try LocalTXTProvider().importFile(from: tempTXT)
        defer { LocalFileStorage.deleteBookFiles(for: imported.bookID) }

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)
        try AppFileImport.commitBook(imported, originalURL: tempTXT, modelContext: ctx)

        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        let done = expectation(description: "local search finished")
        service.search(keyword: "长安夜雨", in: ctx, onBatch: { hits.append(contentsOf: $0) }, onFinish: { done.fulfill() })
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.bookID, imported.bookID)
    }

    // MARK: - 15. OfflineDownloadManager concurrent slots + directoryHash

    func testOfflineDownloadManagerSupportsMultiSlotConcurrency() async throws {
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false), maxConcurrent: 3)
        manager.setWiFiOnly(false)
        var peak = 0
        var active = 0
        let finished = expectation(description: "3 tasks done")
        var completed = 0
        manager.configure { _ in
            active += 1
            peak = max(peak, active)
            try await Task.sleep(for: .milliseconds(80))
            active -= 1
            completed += 1
            if completed == 3 { finished.fulfill() }
            return 100
        }
        let bookID = UUID()
        manager.enqueue((0..<3).map {
            OfflineDownloadTask(kind: .chapter, bookID: bookID, bookTitle: "Test", title: "Ch \($0)")
        })
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertGreaterThanOrEqual(peak, 2)
    }

    // MARK: - 16. TXTSourceMapCache lazy on-demand build

    func testTXTSourceMapCacheBuildsLazily() throws {
        let raw = "第一章 开篇\n\n第一段文字。\n\n第二章 续篇\n\n第二段文字。"
        let data = Data(raw.utf8)
        let ch1 = ChapterMeta(index: 0, title: "第一章 开篇", url: "", byteOffset: 0, byteLength: data.count)
        let cache = TXTSourceMapCache(data: data, chapters: [ch1], rules: [], bookTitle: "测试", scriptMode: .original)
        XCTAssertNotNil(cache[0])
        XCTAssertNil(cache[99])
    }

    func testParagraphCommentBadgeNeverSplitsAcrossCoreTextLines() {
        let paragraph = "韩胖子招呼了几位熟客一声，便把韩立带到酒楼后面，来到了一个偏僻小院子里。"
        let anchor = CommentAnchor(
            id: "para-0",
            paragraphIndex: 0,
            kind: .paragraph,
            count: 3,
            previewText: paragraph,
            title: "段评"
        )
        let bundle = ChapterCommentsBundle(anchors: [anchor])
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 16,
            paragraphSpacing: 20,
            horizontalMargin: 28,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(
            title: "",
            content: paragraph,
            config: config,
            comments: bundle,
            showComments: true
        )

        let framesetter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        for width in stride(from: 240.0, through: 380.0, by: 2.0) {
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 400), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            let lines = CTFrameGetLines(frame) as NSArray
            var linesWithParagraphBubble = 0
            for i in 0..<lines.count {
                let line = lines[i] as! CTLine
                let runs = CTLineGetGlyphRuns(line) as NSArray
                var hasBubbleOnLine = false
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    if (attrs[NSAttributedString.Key.novelCommentBubbleKind] as? String) == "paragraph" {
                        hasBubbleOnLine = true
                        break
                    }
                }
                if hasBubbleOnLine { linesWithParagraphBubble += 1 }
            }
            XCTAssertEqual(linesWithParagraphBubble, 1, "Comment badge split across lines at width=\(width)")
        }
    }

    func testPreviewBookAutoAddsAfterThresholdAndCleanupPreservesShelfBooks() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                             ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
                             PendingTXTRecovery.self, BookCharacterEntry.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let shelfBook = Book(title: "已在书架", sourceType: .legadoSource)
        let previewBook = Book(title: "搜索试读", sourceType: .legadoVideo, currentChapterIndex: 2, isPreviewOnly: true)
        let orphanPreview = Book(title: "异常退出残留", sourceType: .legadoManga, isPreviewOnly: true)
        context.insert(shelfBook)
        context.insert(previewBook)
        context.insert(orphanPreview)
        try context.save()

        XCTAssertTrue(shelfBook.isInBookshelf)
        XCTAssertFalse(previewBook.isInBookshelf)
        XCTAssertEqual(BookshelfPreviewCoordinator.autoAddThresholdSeconds, 600)

        // Cleanup removes orphan preview while keeping active excluded preview and shelf book
        BookshelfPreviewCoordinator.cleanupOrphanPreviewBooks(in: context, excludingBookID: previewBook.id)
        let afterCleanup = try context.fetch(FetchDescriptor<Book>())
        XCTAssertEqual(Set(afterCleanup.map(\.id)), Set([shelfBook.id, previewBook.id]))

        // Timer auto-promotes preview book after threshold (using short threshold for unit test)
        let timer = PreviewAutoAddTimer()
        var autoAddMessage: String?
        timer.start(book: previewBook, modelContext: context, thresholdSeconds: 0.08) { msg in
            autoAddMessage = msg
        }
        try await Task.sleep(for: .milliseconds(160))

        XCTAssertTrue(previewBook.isInBookshelf)
        XCTAssertEqual(previewBook.currentChapterIndex, 2)
        XCTAssertEqual(autoAddMessage, "已观看满 10 分钟，已自动加入书架")

        // Discard deletes a declined preview book completely
        let declined = Book(title: "试看后不加入", sourceType: .legadoAudio, isPreviewOnly: true)
        context.insert(declined)
        try context.save()
        BookshelfPreviewCoordinator.discardPreviewBook(declined, in: context)
        let finalBooks = try context.fetch(FetchDescriptor<Book>())
        XCTAssertFalse(finalBooks.contains(where: { $0.id == declined.id }))
        XCTAssertTrue(finalBooks.contains(where: { $0.id == shelfBook.id }))
        XCTAssertTrue(finalBooks.contains(where: { $0.id == previewBook.id }))
    }

    func testLegadoJavaGetStringAndSetContentWorkWithJSONPathAndHTML() throws {
        let cfg = LegadoJSContextConfig(baseUrl: "https://fanqie.example.com")
        let jsonBody = #"{"data":{"book":{"book_id":"7349981201","chapters":[{"title":"第1章"},{"title":"第2章"}]}}}"#

        let bookID = try LegadoJSSandbox.evaluateSync(
            script: "java.getString('$..book_id')",
            result: jsonBody,
            config: cfg
        )
        XCTAssertEqual(bookID, "7349981201")

        let chained = try LegadoJSSandbox.evaluateSync(
            script: "java.setContent('<div><a href=\"/chap/1\">第一章</a></div>').getString('a@href', true)",
            result: "",
            config: cfg
        )
        XCTAssertEqual(chained, "https://fanqie.example.com/chap/1")

        let titles = try LegadoJSSandbox.evaluateSync(
            script: "java.getStringList('$..chapters[*].title').join(',')",
            result: jsonBody,
            config: cfg
        )
        XCTAssertEqual(titles, "第1章,第2章")
    }

    func testTTSRateMultiplierChangesApplyLiveAndAcrossUtteranceScale() {
        let rate10 = TTSPlayer.utteranceRate(forMultiplier: 1.0)
        let rate15 = TTSPlayer.utteranceRate(forMultiplier: 1.5)
        let rate18 = TTSPlayer.utteranceRate(forMultiplier: 1.8)
        let rate07 = TTSPlayer.utteranceRate(forMultiplier: 0.7)
        XCTAssertGreaterThan(rate15 - rate10, 0.12)
        XCTAssertGreaterThan(rate18, rate15)
        XCTAssertLessThan(rate07, rate10)

        final class SpyClip: TTSAudioClip {
            var rate: Float = 1.0
            var volume: Float = 1.0
            var onFinish: ((Bool) -> Void)?
            func play() -> Bool { true }
            func pause() {}
            func stop() {}
        }

        let clip = SpyClip()
        let player = TTSPlayer()
        player.audioPlayer = clip
        player.activeClipSynthesizedRate = 1.0
        player.rateMultiplier = 1.5
        XCTAssertEqual(clip.rate, 1.5, accuracy: 0.01)

        player.rateMultiplier = 0.8
        XCTAssertEqual(clip.rate, 0.8, accuracy: 0.01)
    }

    func testAudioCommentsServiceExtractsIDsAndParsesAlbumAndTrackPayloads() throws {
        let qimoIDs = AudioCommentsService.extractIdentifiers(
            bookURL: "https://qdgo.qimo.host/api/xmly/album?id=3595841",
            tocURL: "https://qdgo.qimo.host/api/xmly/album?albumId=3595841",
            chapterURL: "https://qdgo.qimo.host/api/xmly/detail?id=1039368168",
            sourceIdentifier: "https://qdgo.qimo.host/api/xmly"
        )
        XCTAssertEqual(qimoIDs.albumID, "3595841")
        XCTAssertEqual(qimoIDs.trackID, "1039368168")

        let albumJSON = Data(#"""
        {
          "ret": 0,
          "data": {
            "albumScore": 4.9,
            "allCommentsCount": 24704,
            "labelList": [{"id": 16, "tag": "音色好美", "count": 153}],
            "comments": {
              "pageId": 1,
              "maxPageId": 12,
              "totalCount": 24704,
              "list": [{
                "commentId": 88991,
                "nickname": "听友A",
                "content": "演播很带感",
                "likes": 1437,
                "createdAt": 1700000000000,
                "isHighQuality": true,
                "anchorLiked": true,
                "replyCount": 2,
                "replies": [{"id": 1, "nickname": "主播", "content": "谢谢支持", "likes": 12}]
              }]
            }
          }
        }
        """#.utf8)
        let albumPage = try XCTUnwrap(AudioCommentsService.parseGenericOrXimalayaPayload(albumJSON, page: 1, providerLabel: "喜马拉雅专辑"))
        XCTAssertEqual(albumPage.totalCount, 24704)
        XCTAssertEqual(albumPage.albumScore ?? 0, 4.9, accuracy: 0.01)
        XCTAssertEqual(albumPage.tags.first?.tag, "音色好美")
        XCTAssertEqual(albumPage.items.first?.nickname, "听友A")
        XCTAssertEqual(albumPage.items.first?.isHighQuality, true)
        XCTAssertEqual(albumPage.items.first?.anchorLiked, true)
        XCTAssertEqual(albumPage.items.first?.replies.first?.content, "谢谢支持")
        XCTAssertTrue(albumPage.hasMore)

        let trackJSON = Data(#"""
        {
          "ret": 0,
          "totalCount": 3,
          "maxPageId": 1,
          "list": [{
            "id": 1077969431,
            "nickname": "勿忘初心mx",
            "content": "每天听都已成习惯",
            "likes": 3,
            "createdAt": 1796772844000,
            "isTop": true,
            "region": "浙江"
          }]
        }
        """#.utf8)
        let trackPage = try XCTUnwrap(AudioCommentsService.parseGenericOrXimalayaPayload(trackJSON, page: 1, providerLabel: "喜马拉雅单集"))
        XCTAssertEqual(trackPage.totalCount, 3)
        XCTAssertEqual(trackPage.items.first?.region, "浙江")
        XCTAssertEqual(trackPage.items.first?.isPinned, true)
        XCTAssertFalse(trackPage.hasMore)
    }

    func testDownsampledCoverJPEGResizesLargeImageWithinLimit() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pngData = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 3200), format: format).pngData { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 3200))
        }
        let jpeg = try XCTUnwrap(BookshelfView.downsampledCoverJPEG(from: pngData, maxPixelSize: 900))
        let decoded = try XCTUnwrap(UIImage(data: jpeg))
        let maxDim = max(decoded.size.width * decoded.scale, decoded.size.height * decoded.scale)
        XCTAssertLessThanOrEqual(maxDim, 900)
        XCTAssertGreaterThan(maxDim, 400)
    }

    func testQuickPurifyRuleMatchesOriginalTextInTraditionalMode() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let book = Book(title: "繁体净化测试", author: "作者", sourceType: .localTXT, sourceIdentifier: "local")
        let ch = Chapter(index: 0, title: "第一章", url: "ch0", book: book)
        ctx.insert(book)
        ctx.insert(ch)
        try ctx.save()

        let suiteName = "purify-trad-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.chineseScriptMode = .traditional

        let noisySimplified = "请收藏最新阅读网站获取免费更新"
        let bodySimplified = "长安夜雨落青砖。\n\(noisySimplified)\n少年独步孤灯下。"
        let vm = ReaderViewModel(
            book: book,
            modelContext: ctx,
            settings: settings,
            chapterResolver: { _ in ParsedStructuredChapter(plainText: bodySimplified, comments: .empty) }
        )
        vm.viewportSize = CGSize(width: 390, height: 760)
        await vm.loadInitialChapter()

        let displayedTraditionalAd = settings.chineseScriptMode.convert(noisySimplified)
        XCTAssertTrue(vm.currentChapterText.contains(displayedTraditionalAd))

        vm.addQuickReplaceRule(for: displayedTraditionalAd)
        XCTAssertFalse(vm.rawChapterText.contains(noisySimplified))
        XCTAssertFalse(vm.currentChapterText.contains(displayedTraditionalAd))
    }

    func testVerticalModeTurnPagePublishesScrollAnchor() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let book = Book(title: "竖滑翻页测试", author: "作者", sourceType: .localTXT, sourceIdentifier: "local")
        let ch = Chapter(index: 0, title: "第一章", url: "ch0", book: book)
        ctx.insert(book)
        ctx.insert(ch)
        try ctx.save()

        let suiteName = "vertical-turn-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical

        let longBody = (0..<60).map { "第\($0)段：长安夜雨落青砖，少年独步孤灯下，细雨微风拂过长街。" }.joined(separator: "\n")
        let vm = ReaderViewModel(
            book: book,
            modelContext: ctx,
            settings: settings,
            chapterResolver: { _ in ParsedStructuredChapter(plainText: longBody, comments: .empty) }
        )
        vm.viewportSize = CGSize(width: 390, height: 760)
        await vm.loadInitialChapter()
        XCTAssertGreaterThan(vm.pageSlices.count, 1)

        let initialAnchor = vm.scrollAnchor
        await vm.turnPageForward()
        XCTAssertEqual(vm.currentPageIndex, 1)
        XCTAssertNotEqual(vm.scrollAnchor, initialAnchor)

        let afterForwardAnchor = vm.scrollAnchor
        await vm.turnPageBackward()
        XCTAssertEqual(vm.currentPageIndex, 0)
        XCTAssertNotEqual(vm.scrollAnchor, afterForwardAnchor)
    }

    func testSwiftDataStoreResolverMigratesPopulatedLegacyAppGroupStoreIntoEmptySandbox() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("store-migrate-\(UUID().uuidString)", isDirectory: true)
        let sandboxDir = root.appendingPathComponent("sandbox", isDirectory: true)
        let legacyDir = root.appendingPathComponent("appgroup", isDirectory: true)
        try fm.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let sandboxURL = sandboxDir.appendingPathComponent("default.store")
        let legacyURL = legacyDir.appendingPathComponent("default.store")
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])

        do {
            let legacyContainer = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: legacyURL, cloudKitDatabase: .none)]
            )
            let ctx = ModelContext(legacyContainer)
            ctx.insert(Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, sourceIdentifier: "local"))
            ctx.insert(BookSourceRecord(
                sourceURL: "https://example.com/source",
                name: "测试书源",
                rawJSON: #"{"bookSourceUrl":"https://example.com/source","bookSourceName":"测试书源"}"#
            ))
            try ctx.save()
        }

        do {
            // Simulate an empty store created in sandbox before recovery ran.
            let emptySandbox = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: sandboxURL, cloudKitDatabase: .none)]
            )
            _ = ModelContext(emptySandbox)
        }

        let resolved = SwiftDataStoreResolver.resolveCanonicalStoreURL(
            sandboxURL: sandboxURL,
            candidateLegacyURLs: [legacyURL],
            fileManager: fm
        )
        XCTAssertEqual(resolved.standardizedFileURL, sandboxURL.standardizedFileURL)

        let reopened = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: resolved, cloudKitDatabase: .none)]
        )
        let ctx = ModelContext(reopened)
        let books = try ctx.fetch(FetchDescriptor<Book>())
        let sources = try ctx.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertEqual(books.map(\.title), ["绍宋"])
        XCTAssertEqual(sources.map(\.name), ["测试书源"])
        XCTAssertGreaterThan(SwiftDataStoreResolver.countUserRecords(at: legacyURL, fileManager: fm), 0)
    }

    func testSwiftDataStoreResolverPreservesPopulatedSandboxOverLegacyStore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("store-keep-\(UUID().uuidString)", isDirectory: true)
        let sandboxDir = root.appendingPathComponent("sandbox", isDirectory: true)
        let legacyDir = root.appendingPathComponent("appgroup", isDirectory: true)
        try fm.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let sandboxURL = sandboxDir.appendingPathComponent("default.store")
        let legacyURL = legacyDir.appendingPathComponent("default.store")
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])

        do {
            let sandboxContainer = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: sandboxURL, cloudKitDatabase: .none)]
            )
            let ctx = ModelContext(sandboxContainer)
            ctx.insert(Book(title: "沙盒藏书", author: "作者", sourceType: .localTXT, sourceIdentifier: "local"))
            try ctx.save()
        }

        do {
            let emptyLegacy = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: legacyURL, cloudKitDatabase: .none)]
            )
            _ = ModelContext(emptyLegacy)
        }

        let resolved = SwiftDataStoreResolver.resolveCanonicalStoreURL(
            sandboxURL: sandboxURL,
            candidateLegacyURLs: [legacyURL],
            fileManager: fm
        )
        XCTAssertEqual(resolved.standardizedFileURL, sandboxURL.standardizedFileURL)

        let reopened = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, url: resolved, cloudKitDatabase: .none)]
        )
        let books = try ModelContext(reopened).fetch(FetchDescriptor<Book>())
        XCTAssertEqual(books.map(\.title), ["沙盒藏书"])
    }

    func testBookshelfUpdateRadarDismissCancelsAndClearsEntries() async throws {
        struct HangingProvider: BookContentProvider {
            func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
                try await Task.sleep(for: .seconds(5))
                return []
            }
            func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { "" }
        }

        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let book = Book(title: "追更关闭测试", author: "作者", sourceType: .customAPI, sourceIdentifier: "api")
        container.mainContext.insert(book)
        try container.mainContext.save()

        let radar = BookshelfUpdateCoordinator()
        radar.start(jobs: [.init(book: book, provider: HangingProvider())], context: container.mainContext)
        XCTAssertTrue(radar.isRunning)
        XCTAssertEqual(radar.entries.count, 1)

        radar.dismiss()
        XCTAssertFalse(radar.isRunning)
        XCTAssertTrue(radar.entries.isEmpty)
    }

    func testLaunchHTMLBackdropColorMatchesDarkAndGradientCSS() {
        let palette = ThemeManager.shared.resolvedPalette(colorScheme: .light)
        let darkHTML = """
        <!doctype html><html><head><style>
        body { margin: 0; background: #0d1117; color: #fff; }
        </style></head><body><div>观页</div></body></html>
        """
        let extractedDark = SplashHTMLSandboxRepresentable.extractBackdropColor(
            from: darkHTML,
            palette: palette,
            isDark: false
        )
        XCTAssertEqual(extractedDark.hexString.uppercased(), "#0D1117")

        let gradientHTML = """
        <html><head><style>
        html, body { background: radial-gradient(circle at center, #1a2234 0%, #090c14 100%); }
        </style></head><body></body></html>
        """
        let extractedGradient = SplashHTMLSandboxRepresentable.extractBackdropColor(
            from: gradientHTML,
            palette: palette,
            isDark: false
        )
        XCTAssertEqual(extractedGradient.hexString.uppercased(), "#1A2234")
    }

    func testCommentBubbleSizeAndTextPositionOverridesPropagateToCoreTextAndCSS() throws {
        // 1. Legacy JSON without new bubble geometry fields decodes cleanly with defaults.
        let legacyJSON = #"{"bubbleStyle":"capsule","bubbleCornerRadius":8,"bubbleFontScale":0.72,"bubbleOpacity":1.0,"bubbleShowIcon":false,"minHotCommentCount":1,"godCommentStyle":"accentBar"}"#
        let decodedLegacy = try JSONDecoder().decode(CommentStyleThemeConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.bubbleScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(decodedLegacy.bubbleWidth, 0, accuracy: 0.001)
        XCTAssertEqual(decodedLegacy.bubbleHeight, 0, accuracy: 0.001)
        XCTAssertEqual(decodedLegacy.bubbleTextSize, 0, accuracy: 0.001)
        XCTAssertEqual(decodedLegacy.bubbleTextOffsetX, 0, accuracy: 0.001)
        XCTAssertEqual(decodedLegacy.bubbleTextOffsetY, 0, accuracy: 0.001)
        XCTAssertFalse(decodedLegacy.hasCustomBubbleGeometry)

        // 2. CSS width/height/text-offset parse properly and slider overrides apply even over custom CSS.
        let cssString = """
        .comment-bubble {
            background: #222222;
            width: 36px;
            height: 26px;
            font-size: 10px;
            text-offset-x: 3px;
            text-offset-y: -2px;
        }
        """
        let cssOnly = ReaderCSSStyleSheet.resolve(
            titleCSS: nil,
            bubbleCSS: cssString,
            godCSS: nil,
            legacyTitle: .default,
            legacyComments: .default,
            isDark: false
        ).commentBubble
        let cssMetrics = cssOnly.resolvedCommentBubbleMetrics(textWidth: 12, ascent: 9, descent: 2)
        XCTAssertEqual(cssMetrics.width, 36, accuracy: 0.1)
        XCTAssertEqual(cssMetrics.height, 26, accuracy: 0.1)
        XCTAssertEqual(cssMetrics.textShiftX, 3, accuracy: 0.1)
        XCTAssertEqual(cssMetrics.textShiftY, -2, accuracy: 0.1)

        // 3. Visual slider overrides propagate into CoreText ParagraphBubbleRunPayload even with custom CSS.
        var customStyle = CommentStyleThemeConfig.default
        customStyle.bubbleScale = 1.5
        customStyle.bubbleWidth = 44
        customStyle.bubbleHeight = 32
        customStyle.bubbleTextSize = 15
        customStyle.bubbleTextOffsetX = 6
        customStyle.bubbleTextOffsetY = -4
        customStyle.bubbleBaselineOffset = 3

        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 14,
            paragraphSpacing: 18,
            horizontalMargin: 24,
            verticalInsetTop: 32,
            verticalInsetBottom: 32,
            theme: .paper,
            commentStyle: customStyle,
            commentBubbleCSS: cssString
        )
        let bundle = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "p0", paragraphIndex: 0, kind: .paragraph, count: 99, previewText: "段落", title: "段评")
        ])
        let attr = TextPaginator.buildAttributedChapter(
            title: "",
            content: "测试自定义段评气泡尺寸与文字位置。",
            config: config,
            comments: bundle,
            showComments: true
        )

        var foundPayload: ParagraphBubbleRunPayload?
        attr.enumerateAttribute(.novelCommentBubblePayload, in: NSRange(location: 0, length: attr.length)) { value, _, _ in
            if let p = value as? ParagraphBubbleRunPayload { foundPayload = p }
        }
        let payload = try XCTUnwrap(foundPayload)
        XCTAssertEqual(payload.bubbleWidth, 66, accuracy: 0.1) // 44 * 1.5
        XCTAssertEqual(payload.bubbleHeight, 48, accuracy: 0.1) // 32 * 1.5
        XCTAssertEqual(payload.textShiftX, 6, accuracy: 0.1)
        XCTAssertEqual(payload.textShiftY, -4, accuracy: 0.1)
        let labelFont = payload.badgeAttributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertEqual(labelFont?.pointSize ?? 0, 15, accuracy: 0.1)
    }

    func testChapterLoadTimeoutAndManualCancelNeverLeaveLoadingStuck() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let book = Book(title: "超时防卡死测试", author: "作者", sourceType: .legadoSource, sourceIdentifier: "https://example.com")
        let ch0 = Chapter(index: 0, title: "第一章", url: "https://example.com/0", cachedContent: "第一章已缓存正文。", book: book)
        let ch1 = Chapter(index: 1, title: "第二章", url: "https://example.com/1", book: book)
        ctx.insert(book)
        ctx.insert(ch0)
        ctx.insert(ch1)
        try ctx.save()

        let suite = "chapter-timeout-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)

        let vm = ReaderViewModel(
            book: book,
            modelContext: ctx,
            settings: settings,
            chapterResolver: { ch in
                if ch.index == 0 {
                    return ParsedStructuredChapter(plainText: "第一章已缓存正文。", comments: .empty)
                }
                try await Task.sleep(for: .seconds(30))
                return ParsedStructuredChapter(plainText: "永远不会返回", comments: .empty)
            }
        )
        vm.viewportSize = CGSize(width: 390, height: 740)
        vm.chapterLoadTimeoutSeconds = 0.15

        await vm.loadInitialChapter()
        XCTAssertFalse(vm.isLoading)
        XCTAssertEqual(vm.currentChapterIndex, 0)

        // 1. Timeout must exit cleanly without sticking on `isLoading == true`.
        await vm.loadChapter(at: 1)
        XCTAssertFalse(vm.isLoading)
        XCTAssertFalse(vm.isChapterLoadInFlight)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(vm.lastFailedChapterIndex, 1)

        // 2. Manual cancel during a long load must clear `isLoading` immediately.
        vm.chapterLoadTimeoutSeconds = 10
        let loadTask = Task { await vm.loadChapter(at: 1) }
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(vm.isLoading)
        vm.cancelChapterLoading()
        _ = await loadTask.value
        XCTAssertFalse(vm.isLoading)
        XCTAssertFalse(vm.isChapterLoadInFlight)
        XCTAssertNil(vm.errorMessage)
    }

    func testLegadoJSAndTemplateHashRulesNeverTriggerJSSyntaxError() async throws {
        let varBag = LegadoVarBag()
        let bookSnap = LegadoJSBookSnapshot(
            id: "1",
            name: "神通者",
            bookUrl: "https://fanqienovel.com/page/739912345?book_id=739912345",
            tocUrl: ""
        )
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            baseUrl: "https://fanqienovel.com/page/739912345",
            book: bookSnap,
            varBag: varBag
        ))

        // 1. `@js:...##pattern##replacement[###]` (inline & multiline, preserving `##` inside JS literals/regexes)
        let jsWithTrailingRegex = """
        @js:
        let raw = "keep##literal|" + baseUrl;
        let hasDoubleHash = /##/.test(raw);
        hasDoubleHash ? baseUrl : ""
        ##/page/(\\d+)##$1###
        """
        let extractedId = try await engine.evaluateStringAsync(rule: jsWithTrailingRegex, in: "{}")
        XCTAssertEqual(extractedId, "739912345")

        // 2. `@js:` containing `"<js>...</js>"` literal must not be hijacked by `<js>` tag matcher
        let atJSWithInnerTagLiteral = #"@js:var t = "<js>ignore</js>" + "7399"; t##<js>ignore</js>##id="#
        let tagSafeVal = try await engine.evaluateStringAsync(rule: atJSWithInnerTagLiteral, in: "")
        XCTAssertEqual(tagSafeVal, "id=7399")

        // 3. `{{...##...}}`, `{{##...###}}`, `{{#css:nth-child(1)}}`, `{{@@...}}`, and outer `##` after `{{...}}`
        let html = #"<div id="bookId">ID:739912345</div><div id="toc"><a href="/dir/739912345">目录</a></div>"#
        let tocURL1 = try await engine.evaluateStringAsync(
            rule: "https://api.fanqie.test/dir?bookId={{baseUrl##(\\d+)##$1###}}&b2={{book.bookUrl##.*book_id=(\\d+).*##$1}}",
            in: html,
            isURL: true
        )
        XCTAssertEqual(tocURL1, "https://api.fanqie.test/dir?bookId=739912345&b2=739912345")

        let tocURL2 = try await engine.evaluateStringAsync(
            rule: "https://api.fanqie.test{{##ID:(\\d+)##/toc/$1###}}",
            in: html,
            isURL: true
        )
        XCTAssertEqual(tocURL2, "https://api.fanqie.test/toc/739912345")

        let cssInTemplate = try await engine.evaluateStringAsync(
            rule: "{{#toc a:nth-child(1)@href}}",
            in: html,
            isURL: true
        )
        XCTAssertEqual(cssInTemplate, "https://fanqienovel.com/dir/739912345")

        let outerRegexOnTemplate = try await engine.evaluateStringAsync(
            rule: "{{baseUrl}}##/page/(\\d+)##https://api.fanqie.test/catalog/$1###",
            in: html,
            isURL: true
        )
        XCTAssertEqual(outerRegexOnTemplate, "https://api.fanqie.test/catalog/739912345")

        // 4. `{{...}}` placeholders inside `@js:` on HTML & JSON without breaking `{{page}}` in explore generators
        let htmlJSRule = #"@js:let bid = "{{#bookId@text##\D+##}}"; "book_" + bid"#
        let htmlJSOut = try await engine.evaluateStringAsync(rule: htmlJSRule, in: html)
        XCTAssertEqual(htmlJSOut, "book_739912345")

        let jsonJSRule = #"@js:let bid = "{{$.rawId##\D+##}}"; "json_" + bid"#
        let jsonJSOut = try await engine.evaluateStringAsync(rule: jsonJSRule, in: #"{"rawId":"id_8899"}"#)
        XCTAssertEqual(jsonJSOut, "json_8899")

        let exploreGeneratorJS = #"@js:JSON.stringify([{title:"推荐",url:"https://api.fanqie.test/list?page={{page}}"}])"#
        let exploreOut = try await engine.evaluateStringAsync(rule: exploreGeneratorJS, in: "")
        XCTAssertTrue(exploreOut.contains("{{page}}"))

        // 5. `@put:{...}` + `@get:{...}` + `#!` shebang + chapter list `@js:...##...`
        _ = try await engine.evaluateStringAsync(rule: ####"@put:{savedBid: "##ID:(\d+)##$1###"}@@#toc a@text"####, in: html)
        let fromGet = try await engine.evaluateStringAsync(rule: "https://api.fanqie.test/ch/@get:{savedBid}", in: html)
        XCTAssertEqual(fromGet, "https://api.fanqie.test/ch/739912345")

        let shebangChapters = try await engine.extractChapterMetasAsync(
            listRule: "@js:\n#!js\nJSON.stringify([{n:'第一章_广告',u:'/c/1'},{n:'第二章_广告',u:'/c/2'}])\n##_广告##",
            nameRule: "$.n",
            urlRule: "$.u",
            in: "{}",
            fallbackURL: "https://fanqienovel.com"
        )
        XCTAssertEqual(shebangChapters.map(\.title), ["第一章", "第二章"])
        XCTAssertEqual(shebangChapters.map(\.url), ["https://fanqienovel.com/c/1", "https://fanqienovel.com/c/2"])
    }

    @MainActor
    func testDiscoverSourceOrderingPersistsPinsMovesAndFallsBackDeterministically() {
        let suite = "discover-order-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ReaderSettingsStore(defaults: defaults)
        let xmly = LegadoBookSource(bookSourceUrl: "https://xmly.test", bookSourceName: "喜马拉雅有声书", bookSourceType: 1, customOrder: 20, exploreUrl: "推荐::/1")
        let shushan = LegadoBookSource(bookSourceUrl: "https://shushan.test", bookSourceName: "📚书山聚合", bookSourceType: 0, customOrder: 10, exploreUrl: "推荐::/1")
        let fanqie = LegadoBookSource(bookSourceUrl: "https://fanqie.test", bookSourceName: "番茄小说", bookSourceType: 0, customOrder: 5, exploreUrl: "推荐::/1")

        // Default order respects `customOrder` deterministically before manual sorting.
        let initial = settings.sortSourcesForDiscover([xmly, shushan, fanqie])
        XCTAssertEqual(initial.map(\.bookSourceUrl), ["https://fanqie.test", "https://shushan.test", "https://xmly.test"])

        // Pin `📚书山聚合` to top.
        settings.pinDiscoverSourceToTop("https://shushan.test", current: initial)
        let afterPin = settings.sortSourcesForDiscover([xmly, shushan, fanqie])
        XCTAssertEqual(afterPin.map(\.bookSourceUrl), ["https://shushan.test", "https://fanqie.test", "https://xmly.test"])

        // Drag row 2 (`xmly`) to index 1.
        settings.moveDiscoverSources(current: afterPin, fromOffsets: IndexSet(integer: 2), toOffset: 1)
        let reloadedSettings = ReaderSettingsStore(defaults: defaults)
        let persisted = reloadedSettings.sortSourcesForDiscover([xmly, shushan, fanqie])
        XCTAssertEqual(persisted.map(\.bookSourceUrl), ["https://shushan.test", "https://xmly.test", "https://fanqie.test"])

        // Newly imported source appends cleanly after custom-ordered sources.
        let qidian = LegadoBookSource(bookSourceUrl: "https://qidian.test", bookSourceName: "起点小说", bookSourceType: 0, customOrder: 1, exploreUrl: "推荐::/1")
        let withNew = reloadedSettings.sortSourcesForDiscover([qidian, xmly, shushan, fanqie])
        XCTAssertEqual(withNew.map(\.bookSourceUrl), ["https://shushan.test", "https://xmly.test", "https://fanqie.test", "https://qidian.test"])

        // Reset restores deterministic default order.
        reloadedSettings.resetDiscoverSourceOrder()
        let afterReset = reloadedSettings.sortSourcesForDiscover([xmly, shushan, fanqie, qidian])
        XCTAssertEqual(afterReset.map(\.bookSourceUrl), ["https://qidian.test", "https://fanqie.test", "https://shushan.test", "https://xmly.test"])
    }

    func testFullAuditLegadoDOMCombinatorsJSONPathAndMangaLazyLoad() async throws {
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            baseUrl: "https://full-audit.test/book/42"
        ))

        // 1. Mixed-container prose + `<br>` newlines + CSS `[href!="#"]` attribute exclusion
        let mixedHTML = """
        <html><body>
          <div id="content"><div class="tip">温馨提示</div>第一段正文<br><br>第二段正文</div>
          <div id="links"><a href="#">跳过</a><a href="/ch/1">第一章</a></div>
          <span id="fallback">兜底文本</span>
        </body></html>
        """
        let htmlProse = try await engine.evaluateStringAsync(rule: "#content@html", in: mixedHTML)
        XCTAssertTrue(htmlProse.contains("第一段正文"))
        XCTAssertTrue(htmlProse.contains("第二段正文"))
        XCTAssertTrue(htmlProse.contains("\n"))

        let validHref = try await engine.evaluateStringAsync(rule: "#links a[href!=\"#\"]@href", in: mixedHTML)
        XCTAssertEqual(validHref, "/ch/1")

        // 2. Top-level `||` around `<js>...</js>` evaluates fallback branch against original HTML
        let fallbackVal = try await engine.evaluateStringAsync(rule: "<js>\"\"</js>||#fallback@text", in: mixedHTML)
        XCTAssertEqual(fallbackVal, "兜底文本")

        // 3. Bare object-literal JS (`source.header` pattern) evaluates without SyntaxError
        let headerJSON = try await engine.evaluateStringAsync(rule: "<js>{\"Authorization\": \"Bearer tok123\"}</js>", in: "")
        XCTAssertTrue(headerJSON.contains("Bearer tok123"))

        // 4. JSONPath normalizes `null` -> "" and `Bool` -> "true"/"false"
        let jsonPayload = #"{"a":null,"b":true,"c":false}"#
        let nullVal = try await engine.evaluateStringAsync(rule: "$.a", in: jsonPayload)
        let trueVal = try await engine.evaluateStringAsync(rule: "$.b", in: jsonPayload)
        let falseVal = try await engine.evaluateStringAsync(rule: "$.c", in: jsonPayload)
        XCTAssertEqual(nullVal, "")
        XCTAssertEqual(trueVal, "true")
        XCTAssertEqual(falseVal, "false")

        // 5. Relative chapter URL preserves trailing Legado `,{...}` request options
        let chaptersJSON = #"{"list":[{"n":"第一章","u":"/api/ch/1,{\"method\":\"POST\"}"}]}"#
        let metas = try await engine.extractChapterMetasAsync(
            listRule: "$.list[*]",
            nameRule: "$.n",
            urlRule: "$.u",
            in: chaptersJSON,
            fallbackURL: "https://full-audit.test/book/42"
        )
        XCTAssertEqual(metas.count, 1)
        XCTAssertEqual(metas.first?.url, #"https://full-audit.test/api/ch/1,{"method":"POST"}"#)

        // 6. Manga lazy-load `data-original` / `data-src` beats placeholder `src`, and case-insensitive `referer` is preserved
        let mangaHTML = """
        <img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" data-original="https://img.full-audit.test/p1.webp">
        <img src="https://img.full-audit.test/loading.gif" data-src="/manga/p2.jpg">
        """
        let pages = LegadoProvider.detectMangaImageURLs(
            mangaHTML,
            baseUrl: "https://full-audit.test/chapter/1",
            fallbackHeaders: ["referer": "https://custom-ref.test/"]
        )
        XCTAssertEqual(pages.map(\.url.absoluteString), [
            "https://img.full-audit.test/p1.webp",
            "https://full-audit.test/manga/p2.jpg"
        ])
        XCTAssertEqual(pages.first?.headers["referer"], "https://custom-ref.test/")
        XCTAssertNil(pages.first?.headers["Referer"])
    }

    func testFullAuditMediaIsolationTraditionalSearchAndWidgetCopySafety() throws {
        // 1. Media-category isolation in SourceSwitchPolicy
        let textCandidate = SearchBookResult(
            id: "1", title: "凡人", author: "忘语", intro: "", coverURL: nil,
            bookURL: "https://novel.test/1", tocURL: "", latestChapter: nil,
            sourceName: "小说源", sourceIdentifier: "https://novel.test", sourceType: .legadoSource
        )
        let mangaCandidate = SearchBookResult(
            id: "2", title: "凡人漫画", author: "忘语", intro: "", coverURL: nil,
            bookURL: "https://manga.test/1", tocURL: "", latestChapter: nil,
            sourceName: "漫画源", sourceIdentifier: "https://manga.test", sourceType: .legadoManga
        )
        XCTAssertNil(SourceSwitchPolicy.targetType(expectedCategory: .manga, candidate: textCandidate))
        XCTAssertEqual(SourceSwitchPolicy.targetType(expectedCategory: .manga, candidate: textCandidate, sourceInMangaMode: true), .legadoManga)
        XCTAssertEqual(SourceSwitchPolicy.targetType(expectedCategory: .manga, candidate: mangaCandidate), .legadoManga)
        XCTAssertNil(SourceSwitchPolicy.targetType(expectedCategory: .novel, candidate: mangaCandidate))
        XCTAssertNil(SourceSwitchPolicy.targetType(expectedCategory: .novel, candidate: textCandidate, sourceInVideoMode: true))
        XCTAssertEqual(SourceSwitchPolicy.targetType(expectedCategory: .novel, candidate: textCandidate), .legadoSource)

        // 2. Traditional Chinese (`s2t`) in-book search matches Simplified prose
        let matches = ChapterBodyText.searchMatches(
            chapterIndex: 0,
            chapterTitle: "第一章",
            content: "立秋后的长安城，暮色渐起。",
            needle: "長安",
            scriptMode: .traditional
        )
        XCTAssertEqual(matches.count, 1)

        // 3. AppIntentRouteRelay drains once & RecentBookBridge clears only matching book ID
        let relay = AppIntentRouteRelay()
        let idA = UUID()
        let idB = UUID()
        relay.enqueue(AppIntentRoute.openBook(id: idA))
        XCTAssertEqual(relay.drain(), [AppIntentRoute.openBook(id: idA)])
        XCTAssertTrue(relay.drain().isEmpty)

        RecentBookBridge.clearForTesting()
        defer { RecentBookBridge.clearForTesting() }
        RecentBookBridge.remember(idA)
        RecentBookBridge.clearIfMatching(idB)
        XCTAssertEqual(RecentBookBridge.recentBookID, idA)
        RecentBookBridge.clearIfMatching(idA)
        XCTAssertNil(RecentBookBridge.recentBookID)

        // 4. JournalWidgetStore.makeEditableCopy does not persist orphan copies if cancelled, and rebindCustomWidget updates board entry
        let suite = "widget-copy-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetCopy-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = JournalWidgetStore(defaults: defaults, storageDirectory: dir)
        let initialCount = store.customWidgets.count
        let starter = try XCTUnwrap(JournalWidgetStore.starterWidgets.first)
        store.addCustomWidgetToBoard(starter.id, size: .medium)
        let entryID = try XCTUnwrap(store.boardEntries.last?.id)

        let draftCopy = store.makeEditableCopy(of: starter)
        XCTAssertEqual(store.customWidgets.count, initialCount)
        try store.saveCustomWidget(draftCopy)
        store.rebindCustomWidget(entryID: entryID, widgetID: draftCopy.id)
        XCTAssertEqual(store.customWidgets.count, initialCount + 1)
        XCTAssertEqual(store.boardEntries.first(where: { $0.id == entryID })?.customWidgetID, draftCopy.id)
    }

    func testThemeAssetLibraryGroupingLegacyPrefixInferenceAndBatchCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AssetGrouping-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ThemeAssetStore(directoryURL: dir)

        let png = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        })

        // 1. Standalone manual import
        let standaloneIcon = try store.importLibraryIcon(from: png, name: "相册图标 #1")

        // 2. Legacy theme-collected items (no explicit `groupName`, only `"<主题名> · <槽位>"` prefix)
        let f1 = try store.saveIconImage(from: png)
        let f2 = try store.saveIconImage(from: png)
        let legacyGrass = try store.registerExistingFile(filename: f1, kind: .icon, name: "青青草原 · 书架")
        let legacyGrandLine = try store.registerExistingFile(filename: f2, kind: .icon, name: "伟大航路 · 发现")

        // 3. Explicit `collectAssets(from:)` stamps `sourcePackID` & `groupName`, and backfills legacy items without duplicating
        let f3 = try store.saveIconImage(from: png)
        var grassPack = ThemePack.builtInPacks[0]
        grassPack.name = "青青草原"
        grassPack.isBuiltIn = false
        grassPack.iconOverrides = [
            ThemeIconSlot.tabBookshelf.rawValue: ThemeIconOverride(symbolName: nil, imageFilename: f1, useOriginalColors: true),
            ThemeIconSlot.tabSettings.rawValue: ThemeIconOverride(symbolName: nil, imageFilename: f3, useOriginalColors: true)
        ]
        let added = store.collectAssets(from: grassPack)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.collectAssets(from: grassPack), 0)

        let allIcons = store.libraryAssets(kind: .icon, includeBuiltInSVG: false)
        let buckets = ThemeLibraryAsset.grouped(allIcons, customPacks: [grassPack], activePackName: "伟大航路")

        // Order: 单独导入 -> 当前主题 (伟大航路) -> 其他主题 (青青草原)
        XCTAssertEqual(buckets.map(\.group.title), ["单独导入", "伟大航路", "青青草原"])
        XCTAssertEqual(buckets[0].items.map { $0.displayLabel(in: buckets[0].group) }, ["相册图标 #1"])
        XCTAssertEqual(buckets[1].items.map { $0.displayLabel(in: buckets[1].group) }, ["发现"])
        XCTAssertEqual(Set(buckets[2].items.map { $0.displayLabel(in: buckets[2].group) }), ["书架", "设置"])

        // Built-in SVGs sort last after standalone/theme SVGs
        _ = try store.saveLibrarySVG(name: "青青草原 · 栏目角花", rawSVG: "<svg viewBox=\"0 0 16 16\"><circle cx=\"8\" cy=\"8\" r=\"6\" fill=\"var(--accent)\"/></svg>")
        let svgBuckets = ThemeLibraryAsset.grouped(store.libraryAssets(kind: .svg, includeBuiltInSVG: true), customPacks: [grassPack], activePackName: nil)
        XCTAssertEqual(svgBuckets.map(\.group.title), ["青青草原", "内置素材"])

        // 4. Detach a legacy prefixed asset explicitly to `单独导入`
        try store.setLibraryAssetGroup(id: legacyGrandLine.id, groupName: ThemeLibraryAsset.standaloneExplicitMarker)
        let regrouped = ThemeLibraryAsset.grouped(store.libraryAssets(kind: .icon, includeBuiltInSVG: false), customPacks: [grassPack], activePackName: nil)
        XCTAssertEqual(regrouped.map(\.group.title), ["单独导入", "青青草原"])
        XCTAssertEqual(regrouped[0].items.count, 2)
        XCTAssertTrue(regrouped[0].items.map(\.id).contains(standaloneIcon.id))

        // 5. Batch removing a theme group preserves disk files still referenced by `grassPack`
        let grassIDs = Set(regrouped[1].items.map(\.id))
        XCTAssertTrue(grassIDs.contains(legacyGrass.id))
        let removedCount = try store.deleteLibraryAssets(ids: grassIDs, referencedByPacks: grassPack.referencedAssetFilenames)
        XCTAssertEqual(removedCount, 2)
        XCTAssertNotNil(store.fileURL(for: f1))
        XCTAssertNotNil(store.fileURL(for: f3))
    }

    func testFanqieQimoCommentEditionEndToEndBookInfoTocAndParagraphComments() async throws {
        let sourceJSON = ####"""
        {
          "bookSourceName": "番茄小说（qimo）（段评版）",
          "bookSourceGroup": "正版",
          "loginUi": "[{\"name\": \"Token\", \"type\": \"password\"}]",
          "bookSourceUrl": "https://fqgo.qimo.host",
          "bookSourceType": 0,
          "enabled": true,
          "ruleBookInfo": {
            "init": "$.data",
            "name": "book_name",
            "author": "author##<em>|</em>",
            "intro": "&nbsp;&nbsp;🔖 更新时间：{{java.timeFormat(java.getString('$..last_publish_time')*1000)}}\n{{'\\n&lrm;\\n'}}\n✏️ 开坑：{{$.create_time##T|\\+.*## }}\n🔗 源站：{{$..source}}{{'\\n&lrm;\\n'}}\n📖 阅读：count={count}{{'\\n&lrm;\\n'}}\n🏷️ 简介：{{$..abstract}}\n<js>\nread_count=java.getString('$..read_count')\nif(read_count>10000)read_count=(Number(read_count)/10000).toFixed(2)+'万'\nresult.replace('{count}',read_count).replace(/.+：\\n&lrm;\\n/,'')\n</js>",
            "kind": "{{$..category}},连载{{$..creation_status}}完结,{{$..score}}分,{{$..create_time##T.*}}@js:result.replace(/连载0完结/g,'完结').replace(/连载1完结/g,'连载')",
            "tocUrl": "@js:\nvar id = String(java.getString('$..book_id'));\nid === 'tokengate-notice-book' ? source.bookSourceUrl + '/catalog?book_id=' + id : 'https://fanqienovel.com/api/reader/directory/detail?bookId=' + id;"
          },
          "ruleToc": {
            "chapterList": "<js>\n  let defaultVariable = { \"volume\": { \"status\": true, \"mode\": 1, \"spacer\": \" | \", \"emptyVolumeName\": { \"action\": false, \"replace\": \"第一卷：默认\" }, \"onlyOneShow\": true } };\n  let variable = defaultVariable;\n  let data = JSON.parse(result).data;\n  let list = data.chapterListWithVolume;\n  let volume = data.volumeNameList;\n  let chapters = [];\n  let volume_names = [];\n  for(let i in list){\n    for(let x in list[i]){\n      let c = list[i][x];\n      if(variable.volume.status == true && variable.volume.mode == 1 && volume_names.indexOf(c.volume_name) == -1){\n        volume_names.push(c.volume_name);\n        if(volume.length != 1 || variable.volume.onlyOneShow){\n          chapters.push({ title: c.volume_name, isVolume: true });\n        }\n      }\n      c.url = source.bookSourceUrl + `/content?item_id=${c.itemId}&book_id=${(String(baseUrl).match(/[?&](?:bookId|book_id)=([^&,]+)/) || [\"\", \"\"])[1]}&token=test_tok`;\n      chapters.push(c);\n    }\n  }\n  chapters\n</js>",
            "chapterName": "title<js>##正文卷.|正文.|VIP章节.|免费章节.|VIP卷.|默认卷.|章节目录.|最新章节.|[\\(（【].*?[求更谢乐发订/万架字票合补加].*?[】）\\)]</js>",
            "chapterUrl": "url",
            "isVolume": "isVolume"
          },
          "jsLib": "function openSourceComments(url, bridge) { bridge.showBrowser(String(url), null, null, '{}'); }\nfunction commentBubble(count, url, platform, bridge) {\n  var svg = '<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"180\" height=\"100\"><text x=\"90\" y=\"68\">' + Math.min(Number(count) || 0, 999) + '</text></svg>';\n  var options = { style: 'TEXT', type: 'fq', click: 'openSourceComments(' + JSON.stringify(url) + ', java)' };\n  return \"<img src='data:image/svg+xml;base64,\" + bridge.base64Encode(svg) + ',' + JSON.stringify(options).replace(/'/g, '&#39;') + \"' />\";\n}"
        }
        """####
        let source = try JSONDecoder().decode(LegadoBookSource.self, from: Data(sourceJSON.utf8))
        let ruleInfo = try XCTUnwrap(source.ruleBookInfo)
        let ruleToc = try XCTUnwrap(source.ruleToc)

        // 0. `ruleSearch` (`book_name||title@put:{book_id: book_id}##<em>|</em>|《|》` + `@get:{book_id}` when `book_name` wins)
        let searchBag = LegadoVarBag()
        let searchEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            varBag: searchBag
        ))
        let searchItemJSON = #"{"book_id":"7399888","book_name":"<em>《神通者》</em>","author":"<em>天蚕土豆</em>","creation_status":1}"#
        let parsedSearchName = try searchEngine.evaluateString(
            rule: "book_name||title@put:{book_id: book_id}##<em>|</em>|《|》",
            in: searchItemJSON
        )
        XCTAssertEqual(parsedSearchName, "神通者")
        let parsedSearchURL = try searchEngine.evaluateString(
            rule: "{{source.bookSourceUrl}}/detail?book_id=@get:{book_id}&token=tok",
            in: searchItemJSON,
            isURL: true
        )
        XCTAssertEqual(parsedSearchURL, "https://fqgo.qimo.host/detail?book_id=7399888&token=tok")
        let parsedWordCount = try searchEngine.evaluateString(
            rule: "连载{{$.creation_status}}完本##连载0|1完本",
            in: searchItemJSON
        )
        XCTAssertEqual(parsedWordCount, "连载")

        // 1. `ruleBookInfo` (`init` + `intro` reading `java.getString('$..read_count')` from raw `src` + `tocUrl`)
        let detailJSON = """
        {"data":{"book_id":"7399888","book_name":"神通者","author":"<em>天蚕土豆</em>","last_publish_time":1730000000,"create_time":"2026-05-01T12:30:00+08:00","source":"番茄小说","read_count":158000,"abstract":"世间生灵，体生异骨。","category":"玄幻","creation_status":1,"score":"9.6"}}
        """
        let infoEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: "https://fqgo.qimo.host/detail?book_id=7399888"
        ))
        let infoPayload = try await infoEngine.evaluateStringAsync(rule: ruleInfo.initRule, in: detailJSON)
        let intro = try await infoEngine.evaluateStringAsync(rule: ruleInfo.intro, in: infoPayload)
        XCTAssertTrue(intro.contains("15.80万"))
        XCTAssertTrue(intro.contains("2026-05-01 12:30:00 "))
        let kind = try await infoEngine.evaluateStringAsync(rule: ruleInfo.kind, in: infoPayload)
        XCTAssertEqual(kind, "玄幻,连载,9.6分,2026-05-01")
        let tocURL = try await infoEngine.evaluateStringAsync(rule: ruleInfo.tocUrl, in: infoPayload, isURL: true, parseJSResultAsJSON: true)
        XCTAssertEqual(tocURL, "https://fanqienovel.com/api/reader/directory/detail?bookId=7399888")

        // 2. `ruleToc` (`title<js>##正文卷.|...[\\(（【].*?[求更...].*?[】）\\)]</js>` + `isVolume: true` skipping)
        let tocPayload = """
        {"data":{"volumeNameList":["第一卷"],"chapterListWithVolume":[[{"itemId":"1001","volume_name":"第一卷","title":"正文卷.第1章 神通骨【求追读求票！】"},{"itemId":"1002","volume_name":"第一卷","title":"VIP章节.第2章 灵妙之法（加更）"}]]}}
        """
        let tocEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: tocURL
        ))
        let chapters = try await tocEngine.extractChapterMetasAsync(
            listRule: ruleToc.chapterList,
            nameRule: ruleToc.chapterName,
            urlRule: ruleToc.chapterUrl,
            isVolumeRule: ruleToc.isVolume,
            in: tocPayload,
            fallbackURL: tocURL
        )
        XCTAssertEqual(chapters.map(\.title), ["第1章 神通骨", "第2章 灵妙之法"])
        XCTAssertEqual(chapters.map(\.url), [
            "https://fqgo.qimo.host/content?item_id=1001&book_id=7399888&token=test_tok",
            "https://fqgo.qimo.host/content?item_id=1002&book_id=7399888&token=test_tok"
        ])

        // 3. `ruleContent` + `jsLib` qimo `\n`-joined plain paragraphs with inline `<img ...>` 段评 bubbles & 本章讨论
        let contentEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: chapters[0].url
        ))
        let simulatedQimoRule = """
        <js>
        var p0 = '世间生灵，体生异骨。' + commentBubble(17, 'https://dp.qimo.host/fanqie/fqdlpl.php?book_id=7399888&item_id=1001&para=0', 'fanqie', java);
        var p1 = '第二段没有评论的正文。';
        var p2 = '第三段有六条热评。' + commentBubble(6, 'https://dp.qimo.host/fanqie/fqdlpl.php?book_id=7399888&item_id=1001&para=2', 'fanqie', java);
        var chSvg = '<svg xmlns="http://www.w3.org/2000/svg"><text>本章讨论 ›</text></svg>';
        var chOpt = {style:'TEXT',type:'fq',click:'openSourceComments("https://qdgo.qimo.host/fanqie/chapter?book_id=7399888&item_id=1001", java)'};
        var chImg = "\\n<img src='data:image/svg+xml;base64," + java.base64Encode(chSvg) + ',' + JSON.stringify(chOpt).replace(/'/g, '&#39;') + "' />";
        [p0, p1, p2].join('\\n') + chImg;
        </js>
        """
        let rawChapterMarkup = try await contentEngine.evaluateStringAsync(rule: simulatedQimoRule, in: "")
        let parsed = ChapterCommentParser.parse(rawChapterMarkup, sourceBaseURL: source.bookSourceUrl)
        let lines = parsed.plainText.components(separatedBy: "\n")
        XCTAssertEqual(lines, ["世间生灵，体生异骨。", "第二段没有评论的正文。", "第三段有六条热评。"])
        XCTAssertEqual(parsed.comments.paragraphAnchorsByIndex[0]?.count, 17)
        XCTAssertEqual(parsed.comments.paragraphAnchorsByIndex[0]?.remoteURL, "https://dp.qimo.host/fanqie/fqdlpl.php?book_id=7399888&item_id=1001&para=0")
        XCTAssertNil(parsed.comments.paragraphAnchorsByIndex[1])
        XCTAssertEqual(parsed.comments.paragraphAnchorsByIndex[2]?.count, 6)
        XCTAssertEqual(parsed.comments.paragraphAnchorsByIndex[2]?.remoteURL, "https://dp.qimo.host/fanqie/fqdlpl.php?book_id=7399888&item_id=1001&para=2")
        XCTAssertEqual(parsed.comments.chapterAnchor?.remoteURL, "https://qdgo.qimo.host/fanqie/chapter?book_id=7399888&item_id=1001")
    }
}
