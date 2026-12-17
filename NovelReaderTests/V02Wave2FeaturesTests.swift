import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("v0.2 Wave-2 Six-Feature Tests")
struct V02Wave2FeaturesTests {

    // MARK: - 1. Spotlight + Control Center

    @Test("SpotlightIndexService builds searchable items and round-trips book & note deep links")
    func spotlightRoundTripAndItems() {
        let bookID = UUID()
        let noteID = UUID()

        let bookIdent = SpotlightIndexService.bookItemIdentifier(bookID: bookID)
        let bookURL = SpotlightIndexService.deepLinkURL(forSpotlightIdentifier: bookIdent)
        #expect(bookURL?.absoluteString == "guanye://open?bookId=\(bookID.uuidString)")

        let noteIdent = SpotlightIndexService.noteItemIdentifier(
            bookID: bookID,
            chapterIndex: 14,
            paragraphIndex: 6,
            noteID: noteID
        )
        let noteURL = SpotlightIndexService.deepLinkURL(forSpotlightIdentifier: noteIdent)
        #expect(noteURL?.absoluteString == "guanye://open?bookId=\(bookID.uuidString)&chapter=14&paragraph=6")
        #expect(SpotlightIndexService.deepLinkURL(forSpotlightIdentifier: "invalid.id") == nil)

        let bookItems = SpotlightIndexService.buildBookItems([
            .init(id: bookID, title: "雪中悍刀行", author: "烽火戏诸侯", intro: "江湖庙堂", group: "武侠", statusLabel: "在读", lastReadAt: .now)
        ])
        #expect(bookItems.count == 1)
        #expect(bookItems[0].attributeSet.title == "雪中悍刀行")

        let noteItems = SpotlightIndexService.buildNoteItems([
            .init(id: noteID, bookID: bookID, bookTitle: "雪中悍刀行", chapterIndex: 14, chapterTitle: "第十五章", paragraphIndex: 6, excerpt: "天不生我李淳罡，剑道万古如长夜。", note: "经典名句", createdAt: .now)
        ])
        #expect(noteItems.count == 1)
        #expect(noteItems[0].attributeSet.title?.contains("经典名句") == true)
    }

    @Test("GuanyeControlActionBridge enqueues and consumes once; appearance toggle route parses cleanly")
    func controlCenterBridgeAndToggleRoute() {
        let suite = "test.control.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        GuanyeControlActionBridge.enqueueRoute("guanye://appearance?toggle=1", defaults: defaults)
        let consumed = GuanyeControlActionBridge.consumePendingRoute(defaults: defaults)
        #expect(consumed?.absoluteString == "guanye://appearance?toggle=1")
        #expect(consumed.map { AppIntentRoute.appearanceToggleRequested(from: $0) } == true)
        #expect(GuanyeControlActionBridge.consumePendingRoute(defaults: defaults) == nil)
    }

    // MARK: - 2. 书源 AI 诊断修复与草稿生成

    @Test("BookSourceAIDiagnosticService extracts fenced JSON, validates patched source, and computes exact diffs")
    func bookSourceAIDiagnosisAndDiff() throws {
        let originalJSON = """
        {
          "bookSourceName": "测试书源",
          "bookSourceUrl": "https://novel.example.com",
          "bookSourceType": 0,
          "enabled": true,
          "ruleToc": {
            "chapterList": ".old-list li",
            "chapterName": "a@text",
            "chapterUrl": "a@href"
          },
          "ruleContent": {
            "content": "#old-content@html"
          }
        }
        """
        let original = try JSONDecoder().decode(LegadoBookSource.self, from: Data(originalJSON.utf8))

        let aiReply = """
        分析完成，修复建议如下：
        ```json
        {
          "summary": "更新目录列表与正文容器选择器",
          "rootCause": "站点改版导致 .old-list 与 #old-content 失效",
          "failedStage": "目录",
          "patchedSource": {
            "bookSourceName": "测试书源",
            "bookSourceUrl": "https://novel.example.com",
            "bookSourceType": 0,
            "enabled": true,
            "ruleToc": {
              "chapterList": ".chapter-grid a",
              "chapterName": "text",
              "chapterUrl": "href"
            },
            "ruleContent": {
              "content": "#chapter-body@html"
            }
          }
        }
        ```
        """

        let diagnosis = try BookSourceAIDiagnosticService.parseDiagnosisResponse(aiReply, original: original)
        #expect(diagnosis.failedStage == "目录")
        #expect(diagnosis.patchedSource.ruleToc?.chapterList == ".chapter-grid a")
        #expect(diagnosis.diffs.contains { $0.fieldPath == "ruleToc.chapterList" && $0.beforeValue == ".old-list li" && $0.afterValue == ".chapter-grid a" })
        #expect(diagnosis.diffs.contains { $0.fieldPath == "ruleContent.content" && $0.afterValue == "#chapter-body@html" })

        let draftReply = """
        {
          "summary": "生成草稿成功",
          "source": {
            "bookSourceName": "笔趣测试站",
            "bookSourceUrl": "https://biqu.example.com",
            "bookSourceType": 0,
            "enabled": true
          }
        }
        """
        let draft = try BookSourceAIDiagnosticService.parseGeneratedSourceResponse(draftReply)
        #expect(draft.source.bookSourceName == "笔趣测试站")
        #expect(draft.source.bookSourceUrl == "https://biqu.example.com")
    }

    @Test("BookSourceAIDiagnosticService ignores think/template braces, preserves jsLib on merge patch, and keeps core rules in compact context")
    func bookSourceAIDiagnosisPreservesJsLibAndHandlesReasoningProse() throws {
        let bigJsLib = String(repeating: "function helper() { return 1; }\n", count: 300) // ~9.6 KB
        let original = LegadoBookSource(
            bookSourceUrl: "https://bigjs.example.com",
            bookSourceName: "大脚本书源",
            jsLib: bigJsLib,
            loginUrl: "https://bigjs.example.com/login",
            searchUrl: "/search?q={{key}}",
            exploreUrl: "玄幻::/xuanhuan/",
            ruleSearch: LegadoRuleSearch(bookList: ".old-item", name: "a@text", bookUrl: "a@href"),
            ruleToc: LegadoRuleToc(chapterList: ".old-toc a", chapterName: "text", chapterUrl: "href"),
            ruleContent: LegadoRuleContent(content: "#old-body@html")
        )

        // Compact context must keep core rules visible even when jsLib is huge.
        let compact = BookSourceAIDiagnosticService.buildCompactSourceContext(for: original)
        #expect(compact.contains(".old-toc a"))
        #expect(compact.contains("#old-body@html"))
        #expect(compact.contains("省略其余"))

        // Reply includes <think> block and incidental {{key}} braces before the actual JSON patch.
        let trickyReply = """
        <think>先检查 searchUrl 里的 {{key}} 占位符和 {page}，看来不需要改 searchUrl。</think>
        我发现 searchUrl 里的 {{key}} 是正确的，问题出在目录和正文规则：
        ```json
        {
          "summary": "仅修正目录与正文选择器",
          "rootCause": "页面改版后目录改为 .new-list a，正文容器为 #chapter-text",
          "failedStage": "目录",
          "patches": {
            "ruleToc.chapterList": ".new-list a",
            "ruleContent": {
              "content": "#chapter-text@html"
            }
          }
        }
        ```
        """

        let diagnosis = try BookSourceAIDiagnosticService.parseDiagnosisResponse(trickyReply, original: original)
        #expect(diagnosis.patchedSource.ruleToc?.chapterList == ".new-list a")
        #expect(diagnosis.patchedSource.ruleContent?.content == "#chapter-text@html")
        // Untouched fields must be preserved losslessly!
        #expect(diagnosis.patchedSource.jsLib == bigJsLib)
        #expect(diagnosis.patchedSource.loginUrl == "https://bigjs.example.com/login")
        #expect(diagnosis.patchedSource.exploreUrl == "玄幻::/xuanhuan/")
        #expect(diagnosis.patchedSource.ruleSearch?.bookList == ".old-item")
        #expect(diagnosis.diffs.count == 2)
    }

    // MARK: - 3. 每日一签 + 书摘复习 + 金句小组件

    @Test("DailyQuoteReviewStore deterministic daily pick, Leitner intervals, and widget store round-trip")
    @MainActor
    func dailyQuoteAndSpacedReview() {
        let suite = "test.quote.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DailyQuoteReviewStore(defaults: defaults)
        let bookID = UUID()
        let entries: [DailyQuoteEntry] = (1...4).map { idx in
            DailyQuoteEntry(
                id: UUID(),
                bookID: bookID,
                bookTitle: "长安十二时辰",
                chapterIndex: idx,
                chapterTitle: "第\(idx)章",
                paragraphIndex: idx,
                quoteText: "金句内容第\(idx)条",
                noteText: "批注\(idx)",
                inkHex: HighlightInkColor.cinnabar.hex,
                createdAt: Date(timeIntervalSince1970: TimeInterval(1_000 * idx))
            )
        }

        let pickA = store.dailyQuote(from: entries, dayKey: "2026-12-11")
        let pickB = store.dailyQuote(from: entries, dayKey: "2026-12-11")
        #expect(pickA != nil && pickA == pickB)

        store.shuffleDailyQuote(dayKey: "2026-12-11")
        let shuffled = store.dailyQuote(from: entries, dayKey: "2026-12-11")
        #expect(shuffled != pickA)

        let now = Date(timeIntervalSince1970: 100_000)
        let dueInitial = store.dueReviewEntries(from: entries, now: now, limit: 5)
        #expect(dueInitial.count == 4)

        let firstID = dueInitial[0].id
        let sched1 = store.recordReview(noteID: firstID, remembered: true, now: now)
        #expect(sched1.stage == 1)
        #expect(sched1.nextDueAt > now)

        let dueAfter = store.dueReviewEntries(from: entries, now: now, limit: 5)
        #expect(!dueAfter.contains { $0.id == firstID })

        let schedReset = store.recordReview(noteID: firstID, remembered: false, now: now)
        #expect(schedReset.stage == 0)

        let widgetSnap = WidgetDailyQuoteSnapshot(
            quoteText: "金句内容第1条",
            noteText: "批注1",
            bookID: bookID.uuidString,
            bookTitle: "长安十二时辰",
            chapterIndex: 1,
            chapterTitle: "第1章",
            paragraphIndex: 2,
            inkHex: "#B83D2B",
            dayKey: "2026-12-11"
        )
        DailyQuoteWidgetStore.save(widgetSnap, defaults: defaults, reload: {})
        let loaded = DailyQuoteWidgetStore.load(defaults: defaults)
        #expect(loaded == widgetSnap)
        #expect(loaded?.deepLinkURL?.absoluteString == "guanye://open?bookId=\(bookID.uuidString)&chapter=1&paragraph=2")
    }

    // MARK: - 4. 提词器匀速滚屏 + 外接键盘/蓝牙翻页器映射

    @Test("TeleprompterAutoScroller clamps speed & frame dt; ReaderKeyBindingStore persists presets & remaps")
    @MainActor
    func teleprompterAndHardwareKeyBindings() {
        let suite = "test.scrollkeys.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let scroller = TeleprompterAutoScroller(defaults: defaults)
        #expect(scroller.stepDelta(elapsedSeconds: 0.016) == 0)

        scroller.adjustSpeed(by: 500)
        #expect(scroller.pointsPerSecond == TeleprompterAutoScroller.maxSpeed)
        scroller.adjustSpeed(by: -500)
        #expect(scroller.pointsPerSecond == TeleprompterAutoScroller.minSpeed)

        scroller.pointsPerSecond = 60
        scroller.isActive = true
        scroller.isPaused = false
        #expect(abs(scroller.stepDelta(elapsedSeconds: 0.05) - 3.0) < 0.01)
        // Large dt is clamped to 0.08s so app-backgrounding never causes a massive jump
        #expect(abs(scroller.stepDelta(elapsedSeconds: 5.0) - 4.8) < 0.01)
        scroller.isPaused = true
        #expect(scroller.stepDelta(elapsedSeconds: 0.05) == 0)
        scroller.stop()

        let keyStore = ReaderKeyBindingStore(defaults: defaults)
        keyStore.applyPreset(.bluetoothClicker)
        #expect(keyStore.action(for: .returnKey) == .nextPage)
        keyStore.setAction(.toggleTTS, for: .keyS)
        #expect(keyStore.action(for: .keyS) == .toggleTTS)
        keyStore.isEnabled = false
        #expect(keyStore.action(for: .rightArrow) == .none)
    }

    // MARK: - 5. 多角色广播剧配音 + TTS 离线章节预合成

    @Test("TTSMultiCharacterCastStore attributes speakers and assigns persistent distinct voices")
    @MainActor
    func multiCharacterTTSAttributionAndCasting() {
        let suite = "test.ttscast.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TTSMultiCharacterCastStore(defaults: defaults)
        store.isEnabled = true

        let line = "韩立淡淡道：“此事我自有计较。”南宫婉轻笑一声：“师弟果然谨慎。”"
        let segs = TTSDialogueSplitter.attributedSegments(in: line, knownCharacters: ["韩立", "南宫婉"])
        #expect(segs != nil)
        let dialogueSegs = (segs ?? []).filter { $0.role == .dialogue }
        #expect(dialogueSegs.count == 2)
        #expect(dialogueSegs[0].speakerName == "韩立")
        #expect(dialogueSegs[1].speakerName == "南宫婉")

        let bookID = UUID()
        let base = TTSEngineConfigSnapshot(
            activeEngine: .edgeTTS,
            edgeVoiceID: "zh-CN-XiaoxiaoNeural",
            openAIBaseURL: "",
            openAIAPIKey: "",
            openAIModel: "",
            openAIVoice: "nova",
            openAIResponseFormat: "mp3",
            customHTTP: CustomHTTPTTSConfig(),
            autoFallbackToSystem: true,
            dualVoiceEnabled: true,
            edgeDialogueVoiceID: "zh-CN-YunxiNeural"
        )

        let v1 = store.resolveVoiceSnapshot(for: dialogueSegs[0], base: base, bookID: bookID)
        let v2 = store.resolveVoiceSnapshot(for: dialogueSegs[1], base: base, bookID: bookID)
        let v1Again = store.resolveVoiceSnapshot(for: dialogueSegs[0], base: base, bookID: bookID)

        #expect(v1.edgeVoiceID != base.edgeVoiceID)
        #expect(v2.edgeVoiceID != base.edgeVoiceID)
        #expect(v1.edgeVoiceID != v2.edgeVoiceID)
        #expect(v1.edgeVoiceID == v1Again.edgeVoiceID)
    }

    @Test("TTSOfflineAudioCache pre-synthesizes paragraphs, hits disk cache on repeat, and clears cleanly")
    @MainActor
    func ttsOfflinePreSynthesisDiskCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TTSOfflineTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = TTSOfflineAudioCache(directory: tempDir)
        let snap = TTSEngineConfigSnapshot(
            activeEngine: .edgeTTS,
            edgeVoiceID: "zh-CN-YunxiNeural",
            openAIBaseURL: "",
            openAIAPIKey: "",
            openAIModel: "",
            openAIVoice: "nova",
            openAIResponseFormat: "mp3",
            customHTTP: CustomHTTPTTSConfig(),
            autoFallbackToSystem: true
        )

        let paragraphs = ["第一章 夜雨寄北", "君问归期未有期，巴山夜雨涨秋池。"]
        let pass1 = await cache.preSynthesizeParagraphs(
            bookID: UUID(),
            paragraphs: paragraphs,
            rateMultiplier: 1.0,
            baseSnapshot: snap
        ) { text, _, _ in
            Data("MOCK-MP3-\(text)".utf8)
        }
        #expect(pass1.synthesized == 2)
        #expect(pass1.skippedCached == 0)
        #expect(pass1.failed == 0)
        #expect(cache.cachedSegmentCount() == 2)

        let pass2 = await cache.preSynthesizeParagraphs(
            bookID: UUID(),
            paragraphs: paragraphs,
            rateMultiplier: 1.0,
            baseSnapshot: snap
        ) { _, _, _ in
            Issue.record("Should not hit network when audio is already cached on disk")
            return Data()
        }
        #expect(pass2.synthesized == 0)
        #expect(pass2.skippedCached == 2)

        cache.clearAll()
        #expect(cache.cachedSegmentCount() == 0)
    }

    // MARK: - 6. 网页长文「稍后阅读」一键收录书架

    @Test("WebArticleExtractor cleans HTML noise, detects clipboard URLs, blocks private hosts, and saves to bookshelf")
    @MainActor
    func webArticleReadabilityAndBookshelfSave() throws {
        let html = """
        <!doctype html>
        <html>
        <head>
          <title>为什么好软件都像好书一样克制 - 观页专栏</title>
          <meta name="author" content="林间书客" />
          <meta property="og:site_name" content="观页专栏" />
        </head>
        <body>
          <nav><a href="/">首页</a><a href="/about">关于</a></nav>
          <article>
            <h1>为什么好软件都像好书一样克制</h1>
            <p>翻开一本排版考究的纸质书，最先感受到的不是繁复的装饰，而是恰到好处的留白与字距。</p>
            <p>在信息过载的时代，真正令人安心的阅读工具应当退居幕后，让读者与文字直接对话。</p>
            <script>console.log('ad tracker');</script>
          </article>
          <footer>版权所有 © 2026 广告位招租</footer>
        </body>
        </html>
        """

        let url = URL(string: "https://example.com/posts/restraint")!
        let article = try WebArticleExtractor.extract(html: html, sourceURL: url)
        #expect(article.title == "为什么好软件都像好书一样克制")
        #expect(article.author == "林间书客")
        #expect(article.bodyText.contains("恰到好处的留白与字距"))
        #expect(!article.bodyText.contains("ad tracker"))
        #expect(!article.bodyText.contains("广告位招租"))

        let clip = "推荐一篇深度好文 https://mp.weixin.qq.com/s/abc123 点击阅读全文"
        #expect(WebArticleImporter.extractFirstHTTPURL(from: clip) == "https://mp.weixin.qq.com/s/abc123")
        #expect(WebArticleImporter.isSafePublicURL(URL(string: "https://example.com/a")!))
        #expect(!WebArticleImporter.isSafePublicURL(URL(string: "http://127.0.0.1:8080/secret")!))
        #expect(!WebArticleImporter.isSafePublicURL(URL(string: "http://192.168.1.1/admin")!))

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, configurations: config)
        let context = ModelContext(container)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebClipBooks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let book = try WebArticleImporter.saveToBookshelf(
            article,
            shelfGroup: "稍后阅读",
            modelContext: context,
            storageRoot: tempRoot
        )
        #expect(book.title == article.title)
        #expect(book.shelfGroup == "稍后阅读")
        #expect(book.sourceType == .localTXT)
        #expect(book.readingStatus == .wantToRead)
        let savedTXT = LocalFileStorage.normalizedTXTURL(for: book.id, root: tempRoot)
        #expect(FileManager.default.fileExists(atPath: savedTXT.path))
    }
}
