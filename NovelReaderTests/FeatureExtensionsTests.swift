import Foundation
import Testing
@testable import NovelReader

struct FeatureExtensionsTests {
    @Test func mangaAndVideoDetectionAvoidsProseFalsePositives() {
        // 1. Manga HTML `<img>` extraction with data-src & anti-hotlink Referer
        let mangaHTML = """
        <img data-src="https://img.comic.test/ch1/001.jpg" />
        <img src="//img.comic.test/ch1/002.webp" />
        <img data-original="https://img.comic.test/ch1/003.png" />
        """
        let imgs = LegadoProvider.detectMangaImageURLs(mangaHTML, baseUrl: "https://comic.test")
        #expect(imgs.count == 3)
        #expect(imgs[0].url.absoluteString == "https://img.comic.test/ch1/001.jpg")
        #expect(imgs[1].url.absoluteString == "https://img.comic.test/ch1/002.webp")
        #expect(imgs[0].headers["Referer"] == "https://comic.test")

        // 2. Normal novel prose must NOT trigger manga or video
        let prose = "立秋后的长安城，暮色比往日来得更早些。朱雀大街上的灯笼一盏盏亮了起来。"
        #expect(LegadoProvider.detectMangaImageURLs(prose).isEmpty)
        #expect(LegadoProvider.detectVideoStreamContent(prose) == nil)

        // 3. Video stream `.mp4` with Legado headers
        let videoSpec = #"https://cdn.drama.test/ep01.mp4,{"headers":{"Referer":"https://drama.test"}}"#
        let video = LegadoProvider.detectVideoStreamContent(videoSpec, baseUrl: "https://drama.test")
        #expect(video != nil)
        #expect(video?.url.absoluteString == "https://cdn.drama.test/ep01.mp4")
        #expect(video?.headers["Referer"] == "https://drama.test")
        // Audio detector must NOT hijack `.mp4` video stream
        #expect(LegadoProvider.detectAudioStreamContent(videoSpec, baseUrl: "https://drama.test") == nil)

        // 4. Short-drama `.m3u8` in forceVideo mode
        let hls = "https://cdn.drama.test/ep02/index.m3u8"
        #expect(LegadoProvider.detectVideoStreamContent(hls, forceVideo: true)?.url.absoluteString == hls)

        // 5. Direct aggregate-source bookURL detection (UXX `?uxt=4`/`?uxt=1` + Shushan `data:detailsUrl;base64,...`)
        #expect(LegadoProvider.isMangaBookURL("https://uxxtv.com/book/123?uxt=4"))
        #expect(LegadoProvider.isVideoBookURL("https://uxxtv.com/book/456?uxt=1"))
        #expect(!LegadoProvider.isMangaBookURL("https://uxxtv.com/book/789?uxt=2"))
        #expect(!LegadoProvider.isVideoBookURL("https://uxxtv.com/book/789?uxt=2"))

        let shushanComicB64 = Data(#"{"source":"测试","tab":"comic","book_id":"100"}"#.utf8).base64EncodedString()
        let shushanVideoB64 = Data(#"{"source":"测试","tab":"video","book_id":"200"}"#.utf8).base64EncodedString()
        let shushanNovelB64 = Data(#"{"source":"测试","tab":"novel","book_id":"300"}"#.utf8).base64EncodedString()
        #expect(LegadoProvider.isMangaBookURL(#"data:detailsUrl;base64,\#(shushanComicB64),{"type":"susan"}"#))
        #expect(LegadoProvider.isVideoBookURL(#"data:detailsUrl;base64,\#(shushanVideoB64),{"type":"susan"}"#))
        #expect(!LegadoProvider.isMangaBookURL(#"data:detailsUrl;base64,\#(shushanNovelB64),{"type":"susan"}"#))
        #expect(!LegadoProvider.isVideoBookURL(#"data:detailsUrl;base64,\#(shushanNovelB64),{"type":"susan"}"#))
    }

    @Test func highlightInkColorsAndLocalNoteMetadataWorkCleanly() {
        #expect(HighlightInkColor.allCases.count == 4)
        let note = LocalReaderNote(
            bookID: UUID(),
            chapterIndex: 2,
            paragraphIndex: 5,
            paragraphExcerpt: "立秋后的长安城，暮色比往日来得更早些。",
            content: "意境绝佳",
            highlightColorHex: HighlightInkColor.cinnabar.hex,
            bookTitle: "长安夜雨",
            chapterTitle: "第三章"
        )
        #expect(note.highlightColor == .cinnabar)
        #expect(note.bookTitle == "长安夜雨")
        #expect(note.chapterTitle == "第三章")
    }

    @Test func bookExportGeneratesValidTXTAndEPUB3Archive() throws {
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("BookExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        let chapters = [
            BookExportService.ExportChapter(index: 0, title: "第一章 朱雀灯火", content: "立秋后的长安城。\n灯笼一盏盏亮起。"),
            BookExportService.ExportChapter(index: 1, title: "第二章 铜鱼密令", content: "半枚铜鱼符落入掌心 & 暗潮涌动。")
        ]

        let txtURL = try BookExportService.exportTXT(
            title: "长安夜雨",
            author: "观页测试",
            intro: "古风悬疑短篇",
            chapters: chapters,
            outputDirectory: outDir
        )
        let txtContent = try String(contentsOf: txtURL, encoding: .utf8)
        #expect(txtContent.contains("《长安夜雨》"))
        #expect(txtContent.contains("第一章 朱雀灯火"))
        #expect(txtContent.contains("半枚铜鱼符"))

        let epubURL = try BookExportService.exportEPUB(
            title: "长安夜雨",
            author: "观页测试",
            intro: "古风悬疑短篇",
            chapters: chapters,
            outputDirectory: outDir
        )
        #expect(epubURL.pathExtension == "epub")
        #expect(FileManager.default.fileExists(atPath: epubURL.path))
        let zipBytes = try Data(contentsOf: epubURL)
        #expect(zipBytes.count > 400)
        // ZIP magic header `PK`
        #expect(zipBytes[0] == 0x50 && zipBytes[1] == 0x4B)
    }

    @Test @MainActor func aiCompanionURLResolutionAndSpoilerSafePromptWork() {
        #expect(AIReadingCompanionStore.resolveChatCompletionsURL(from: "https://api.openai.com/v1")?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(AIReadingCompanionStore.resolveChatCompletionsURL(from: "https://api.deepseek.com")?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
        #expect(AIReadingCompanionStore.resolveChatCompletionsURL(from: "https://open.bigmodel.cn/api/paas/v4")?.absoluteString == "https://open.bigmodel.cn/api/paas/v4/chat/completions")
        #expect(AIReadingCompanionStore.resolveChatCompletionsURL(from: "https://generativelanguage.googleapis.com/v1beta/openai")?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        #expect(AIReadingCompanionStore.resolveChatCompletionsURL(from: "https://proxy.test/v1/chat/completions")?.absoluteString == "https://proxy.test/v1/chat/completions")

        let prompt = AIReadingCompanionStore.buildPrompt(
            mode: .characterLookup,
            bookTitle: "长安夜雨",
            author: "测试作者",
            currentChapterTitle: "第十二章",
            contextExcerpt: "沈清秋手执折扇步入茶楼。",
            userQuery: "沈清秋",
            customInstruction: "重点标出伏笔"
        )
        #expect(prompt.system.contains("绝不可编造或剧透"))
        #expect(prompt.system.contains("重点标出伏笔"))
        #expect(prompt.user.contains("沈清秋"))

        let suite = "test.ai.companion.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AIReadingCompanionStore(defaults: defaults)
        store.defaultMode = .chapterSummary
        store.contextChapterCount = 99
        store.customInstruction = "精炼要点"
        #expect(store.contextChapterCount == 8)

        let reloaded = AIReadingCompanionStore(defaults: defaults)
        #expect(reloaded.defaultMode == .chapterSummary)
        #expect(reloaded.contextChapterCount == 8)
        #expect(reloaded.customInstruction == "精炼要点")
    }

    @Test @MainActor func bookSourceSubscriptionStorePersistsAndDeduplicates() {
        let suite = "test.source.subs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = BookSourceSubscriptionStore(defaults: defaults)
        #expect(store.addSubscription(name: "无效", urlString: "ftp://bad.url") == nil)

        let added = store.addSubscription(name: "精选书源", urlString: "https://example.test/sources.json")
        #expect(added != nil)
        #expect(store.subscriptions.count == 1)

        // Adding same URL updates name instead of duplicating
        _ = store.addSubscription(name: "精选书源 v2", urlString: "https://example.test/sources.json")
        #expect(store.subscriptions.count == 1)
        #expect(store.subscriptions[0].name == "精选书源 v2")

        // Reload from UserDefaults
        let reloaded = BookSourceSubscriptionStore(defaults: defaults)
        #expect(reloaded.subscriptions.count == 1)
        #expect(reloaded.subscriptions[0].name == "精选书源 v2")
    }

    @Test @MainActor func webDAVAutoSyncTogglePersists() {
        let suite = "test.webdav.autosync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WebDAVConfigStore(defaults: defaults)
        #expect(store.autoSyncEnabled == false)
        store.autoSyncEnabled = true

        let reloaded = WebDAVConfigStore(defaults: defaults)
        #expect(reloaded.autoSyncEnabled == true)
    }

    @Test func widgetSnapshotRoundTripPreservesRecentBooks() {
        let sample = WidgetBookSnapshot(
            id: UUID().uuidString,
            title: "长安夜雨",
            author: "观页书房",
            chapterTitle: "第五章",
            progress: 0.65,
            isAudio: false,
            updatedAt: .now,
            coverJPEGData: nil
        )
        ReadingWidgetSnapshotStore.save([sample])
        let loaded = ReadingWidgetSnapshotStore.load()
        #expect(loaded.first?.title == "长安夜雨")
        #expect(loaded.first?.chapterTitle == "第五章")
    }

    @Test func parseURLSpecRecoversUnescapedQuotesInJSBody() {
        let brokenSpec = #"https://bot.n.cn/api/tts/v1?roleid=DeepSeek,{"body":"text=他说"你好"&set_speed=10&audio_type=mp3","headers":{"zm-token":"abc123","Cookie":"a=1"},"method":"POST"}"#
        let (url, opt) = LegadoNetwork.parseURLSpec(brokenSpec)
        #expect(url == "https://bot.n.cn/api/tts/v1?roleid=DeepSeek")
        #expect(opt?.method == "POST")
        #expect(opt?.headers?["zm-token"] == "abc123")
        #expect(opt?.body?.contains("你好") == true)
    }

    @Test func bookshelfMediaPopoutAlwaysHasFourChoicesAndReplacesActiveWithAll() {
        let allChoices = BookMediaCategory.popoutChoices(selected: nil)
        #expect(allChoices == [.novel, .manga, .audio, .video])

        let dramaChoices = BookMediaCategory.popoutChoices(selected: .video)
        #expect(dramaChoices.count == 4)
        #expect(dramaChoices == [nil, .novel, .manga, .audio])
    }

    @Test func bookResolvedMediaCategoryClassifiesExplicitAndLegacyURLs() {
        let novel = Book(title: "诡秘之主", sourceType: .localTXT)
        let drama = Book(title: "短剧测试", sourceType: .legadoVideo)
        let legacyManga = Book(
            title: "旧漫画",
            sourceType: .legadoSource,
            bookURL: "https://example.com/item/1?uxt=4"
        )
        let legacyDrama = Book(
            title: "旧短剧",
            sourceType: .legadoSource,
            bookURL: "https://example.com/item/2?uxt=1"
        )
        let legacyAudio = Book(
            title: "旧听书",
            sourceType: .legadoSource,
            bookURL: "https://example.com/item/3?uxt=3"
        )

        #expect(novel.resolvedMediaCategory == .novel)
        #expect(drama.resolvedMediaCategory == .video)
        #expect(legacyManga.resolvedMediaCategory == .manga)
        #expect(legacyDrama.resolvedMediaCategory == .video)
        #expect(legacyAudio.resolvedMediaCategory == .audio)
    }
}
