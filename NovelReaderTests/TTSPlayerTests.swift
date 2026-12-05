import AVFoundation
import Foundation
import MediaPlayer
import SwiftData
import Testing
@testable import NovelReader

@Suite("TTSPlayer Global Engine Tests")
@MainActor
struct TTSPlayerTests {
    @Test func splitSpeakableChunksIncludesTitleAndFiltersBlankLines() {
        let chunks = TTSPlayer.splitSpeakableChunks(
            title: "  第 1 章  初遇  ",
            text: "\r\n第一段。\r\n\r\n   \n第二段。\n"
        )
        #expect(chunks == ["第 1 章  初遇", "第一段。", "第二段。"])
    }

    @Test func utteranceRateMappingIsMonotonicAndBounded() {
        let slow = TTSPlayer.utteranceRate(forMultiplier: 0.5)
        let normal = TTSPlayer.utteranceRate(forMultiplier: 1.0)
        let fast = TTSPlayer.utteranceRate(forMultiplier: 2.0)

        #expect(slow < normal)
        #expect(normal < fast)
        #expect(abs(normal - Double(AVSpeechUtteranceDefaultSpeechRate)) < 0.001)
        #expect(slow >= Double(AVSpeechUtteranceMinimumSpeechRate))
        #expect(fast <= Double(AVSpeechUtteranceMaximumSpeechRate))
    }

    @Test func sleepTimerSupportsCountdownAndEndOfChapterModes() {
        let player = TTSPlayer()
        defer { player.stop() }

        player.setSleepAfterCurrentChapter()
        #expect(player.sleepTimerMode == .endOfChapter)
        #expect(player.formattedSleepRemaining == "播完本章")

        player.setSleepTimer(minutes: 30)
        #expect(player.formattedSleepRemaining == "30分")

        player.cancelSleepTimer()
        #expect(player.sleepTimerMode == .off)
        #expect(player.formattedSleepRemaining == nil)
    }

    @Test func paragraphNavigationAndScrubbingStayWithinBounds() {
        let player = TTSPlayer()
        defer { player.stop() }

        player.start(
            bookTitle: "测试书",
            chapterTitle: "第 1 章",
            text: "第一段\n第二段\n第三段"
        )

        #expect(player.isActive)
        #expect(player.paragraphs.count == 4)
        #expect(player.currentParagraphIndex == 0)

        player.nextParagraph()
        #expect(player.currentParagraphIndex == 1)

        player.jumpToParagraph(3)
        #expect(player.currentParagraphIndex == 3)
        #expect(player.currentExcerpt == "第三段")

        player.previousParagraph()
        #expect(player.currentParagraphIndex == 2)
    }

    @Test func edgeTTSv2DRMTokensMatchReferenceGoldenVectorsByteForByte() {
        #expect(
            EdgeTTSDRM.generateSecMSGECv2(unixTimestamp: 1_764_840_000.0)
                == "A1B558EC66B2E7BB-49FF0BF2E1DC73A1DE1A751F11568F30BB398216768FED227AC295A041950427"
        )
        #expect(
            EdgeTTSDRM.generateSecMSGECv2(unixTimestamp: 1_700_000_000.0)
                == "2CD23A2CA0B2595A-F3C846C370E05F9CC83ACC5F995C5F5D87A4D0F14CE8936A0F902E64099E38A2"
        )
    }

    @Test func openAISpeechURLResolverHandlesAllBaseURLForms() {
        #expect(TTSRemoteSynthesizer.resolveOpenAISpeechURL(baseURL: "https://api.openai.com/v1") == "https://api.openai.com/v1/audio/speech")
        #expect(TTSRemoteSynthesizer.resolveOpenAISpeechURL(baseURL: "https://api.siliconflow.cn/") == "https://api.siliconflow.cn/v1/audio/speech")
        #expect(TTSRemoteSynthesizer.resolveOpenAISpeechURL(baseURL: "https://my-proxy.dev/v1/audio/speech") == "https://my-proxy.dev/v1/audio/speech")
    }

    @Test func customHTTPTemplateRenderingAndLegadoImportWorkCleanly() {
        let renderedJSON = TTSRemoteSynthesizer.renderTemplate(
            #"{"text":"{{speakText}}","voice":"{{voice}}","speed":{{speakSpeed}},"pct":"{{ratePercent}}"}"#,
            text: "他说：\"你好\"\n世界",
            rateMultiplier: 1.2,
            voice: "zh-CN-XiaoxiaoNeural",
            forURL: false,
            escapeJSON: true
        )
        #expect(renderedJSON.contains(#"\"你好\"\n世界"#))
        #expect(renderedJSON.contains("\"speed\":1.20"))
        #expect(renderedJSON.contains("\"pct\":\"+20%\""))

        let legadoJSON = """
        [{
          "name": "自建 Edge 代理",
          "url": "https://tts.example.com/api/speak,{\\"method\\":\\"POST\\",\\"body\\":\\"{\\\\\\"text\\\\\\":\\\\\\"{{speakText}}\\\\\\",\\\\\\"speed\\\\\\":{{speakSpeed}}}\\",\\"headers\\":{\\"Authorization\\":\\"Bearer demo\\"}}"
        }]
        """
        let parsed = CustomHTTPTTSConfig.parseLegadoHttpTTSJSON(legadoJSON)
        #expect(parsed != nil)
        #expect(parsed?.name == "自建 Edge 代理")
        #expect(parsed?.method == "POST")
        #expect(parsed?.urlTemplate == "https://tts.example.com/api/speak")
        #expect(parsed?.headersJSON.contains("Bearer demo") == true)
        #expect(parsed?.bodyTemplate.contains("{{speakText}}") == true)
    }

    @Test func startBookPlaybackNowPlayingArtworkIsSafeFromBackgroundQueue() async throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let book = Book(
            title: "测试书封听书",
            author: "作者",
            sourceType: .localTXT,
            sourceIdentifier: "test-book"
        )
        let chapter = Chapter(index: 0, title: "第一章", url: "0", book: book)
        context.insert(book)
        context.insert(chapter)
        try context.save()

        let player = TTSPlayer()
        defer { player.stop() }

        player.startBookPlayback(
            book: book,
            chapters: [chapter],
            chapterIndex: 0,
            chapterTitle: "第一章",
            text: "这是测试朗读正文第一段。\n第二段。",
            modelContext: context,
            settings: ReaderSettingsStore(),
            apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)
        )

        let artwork = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork != nil)

        // Apple's MediaRemote invokes MPMediaItemArtwork's requestHandler on a background XPC queue.
        // In Swift 6, a @MainActor-isolated closure here crashes immediately with _dispatch_assert_queue_fail.
        nonisolated(unsafe) let capturedArtwork = artwork
        let renderedSize = await Task.detached(priority: .userInitiated) {
            capturedArtwork?.image(at: CGSize(width: 240, height: 240))?.size ?? .zero
        }.value
        #expect(renderedSize.width > 0 && renderedSize.height > 0)
    }

    @Test func customHTTPMultiProfileSaveSwitchPersistAndBatchImport() {
        let suiteName = "com.novelreader.tests.customhttp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TTSEngineConfigStore(defaults: defaults)
        #expect(store.savedCustomHTTPProfiles.isEmpty)

        // Blank URL cannot be saved
        #expect(store.saveCurrentCustomHTTPProfile() == nil)

        // 1. Save first custom profile
        store.customHTTP.name = "本地 GPT-SoVITS"
        store.customHTTP.method = "POST"
        store.customHTTP.urlTemplate = "http://127.0.0.1:9880/tts"
        let first = store.saveCurrentCustomHTTPProfile()
        #expect(first?.isNew == true)
        #expect(store.savedCustomHTTPProfiles.count == 1)
        #expect(store.hasUnsavedCustomHTTPChanges == false)

        // 2. Edit in place marks unsaved, then save updates without duplicating
        store.customHTTP.voiceName = "narrator_cn"
        #expect(store.hasUnsavedCustomHTTPChanges == true)
        let updated = store.saveCurrentCustomHTTPProfile()
        #expect(updated?.isNew == false)
        #expect(store.savedCustomHTTPProfiles.count == 1)
        #expect(store.savedCustomHTTPProfiles[0].voiceName == "narrator_cn")

        // 3. Create new draft and save second profile simultaneously
        store.createNewCustomHTTPDraft()
        store.customHTTP.name = "豆包中转"
        store.customHTTP.method = "GET"
        store.customHTTP.urlTemplate = "https://tts.example.com/doubao?text={{urlEncode(speakText)}}"
        let second = store.saveCurrentCustomHTTPProfile()
        #expect(second?.isNew == true)
        #expect(store.savedCustomHTTPProfiles.count == 2)

        // 4. Save As New duplicates cleanly with distinct name
        let copy = store.saveCurrentCustomHTTPAsNewProfile()
        #expect(copy != nil)
        #expect(copy?.name == "豆包中转 (2)")
        #expect(store.savedCustomHTTPProfiles.count == 3)

        // 5. Batch import Legado httpTTS JSON array appends all entries without overwriting existing ones
        let batchJSON = """
        [
          {"name": "微软自建A", "url": "https://a.example.com/tts?text={{speakText}}"},
          {"name": "微软自建B", "url": "https://b.example.com/tts,{\\"method\\":\\"POST\\",\\"body\\":\\"{\\\\\\"text\\\\\\":\\\\\\"{{speakText}}\\\\\\"}\\"}"}
        ]
        """
        let imported = store.importLegadoHttpTTSProfiles(batchJSON)
        #expect(imported.count == 2)
        #expect(store.savedCustomHTTPProfiles.count == 5)
        #expect(store.customHTTP.name == "微软自建A")

        // Re-importing same JSON deduplicates instead of duplicating
        let reimported = store.importLegadoHttpTTSProfiles(batchJSON)
        #expect(reimported.count == 2)
        #expect(store.savedCustomHTTPProfiles.count == 5)

        // 6. Persistence across fresh store instance
        let reloaded = TTSEngineConfigStore(defaults: defaults)
        #expect(reloaded.savedCustomHTTPProfiles.count == 5)
        #expect(reloaded.selectedCustomHTTPProfileID == store.selectedCustomHTTPProfileID)
        #expect(reloaded.customHTTP.name == "微软自建A")

        // 7. Switching & deleting
        let target = reloaded.savedCustomHTTPProfiles[0]
        reloaded.selectCustomHTTPProfile(target)
        #expect(reloaded.customHTTP.name == "本地 GPT-SoVITS")
        reloaded.deleteCustomHTTPProfile(id: target.id)
        #expect(reloaded.savedCustomHTTPProfiles.count == 4)
        #expect(reloaded.selectedCustomHTTPProfileID != target.id)
    }

    @Test func legacySingleCustomHTTPMigratesAutomaticallyIntoSavedList() throws {
        let suiteName = "com.novelreader.tests.customhttp.legacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Legacy JSON without an `id` field
        let legacyPayload = #"{"name":"旧版接口","method":"GET","urlTemplate":"https://legacy.example.com/speak?t={{speakText}}","headersJSON":"{}","bodyTemplate":"","voiceName":"v1","responseMode":"rawAudio","jsonFieldPath":""}"#
        defaults.set(Data(legacyPayload.utf8), forKey: "tts.engine.customHTTP")

        let store = TTSEngineConfigStore(defaults: defaults)
        #expect(store.savedCustomHTTPProfiles.count == 1)
        #expect(store.savedCustomHTTPProfiles[0].name == "旧版接口")
        #expect(store.selectedCustomHTTPProfileID == store.savedCustomHTTPProfiles[0].id)
    }

    @Test func aggregateSourceAudioContentDetectionHandlesStreamsWithoutFalsePositives() {
        // 1. Bare audio URL with query params
        let direct = LegadoProvider.detectAudioStreamContent("https://cdn.example.com/audio/ep01.m4a?token=abc")
        #expect(direct?.url.absoluteString == "https://cdn.example.com/audio/ep01.m4a?token=abc")

        // 2. Legado inline header options
        let withHeaders = LegadoProvider.detectAudioStreamContent(
            #"https://stream.example.com/play?id=42,{"headers":{"Referer":"https://origin.example.com/"}}"#
        )
        #expect(withHeaders?.url.absoluteString == "https://stream.example.com/play?id=42")
        #expect(withHeaders?.headers["Referer"] == "https://origin.example.com/")

        // 3. Embedded <audio> tag
        let htmlAudio = LegadoProvider.detectAudioStreamContent(#"<audio controls src="https://cdn.example.com/ch1.mp3"></audio>"#)
        #expect(htmlAudio?.url.absoluteString == "https://cdn.example.com/ch1.mp3")

        // 4. Normal novel prose (even mentioning a URL) must NOT trigger audio player
        let prose = "第一章 初遇\n他打开了浏览器，输入了 https://example.com 查看公告。\n夜色渐深，窗外微风拂过。"
        #expect(LegadoProvider.detectAudioStreamContent(prose) == nil)

        // 5. Manga image URLs / <img> tags must NOT trigger audio player
        #expect(LegadoProvider.detectAudioStreamContent("https://img.example.com/page01.jpg") == nil)
        #expect(LegadoProvider.detectAudioStreamContent(#"<img src="https://img.example.com/1.webp">"#) == nil)
    }

    @Test func modernLegadoExploreSelectFiltersParseAndExecuteModeAndServerSwitch() async throws {
        let exploreJSON = """
        [
          {
            "title": "线路",
            "type": "select",
            "chars": ["https://node1.example.com", "https://node2.example.com"],
            "default": "https://node1.example.com",
            "action": "show(infoMap['线路'],'server')",
            "style": {"layout_flexBasisPercent": 1}
          },
          {
            "title": "模式",
            "type": "select",
            "chars": ["小说", "听书", "短剧", "漫画"],
            "default": "小说",
            "action": "show(infoMap['模式'],'find_tab')",
            "style": {"layout_flexBasisPercent": 0.33}
          },
          {
            "title": "热榜",
            "url": "https://node1.example.com/rank?page={{page}}"
          }
        ]
        """

        let kinds = LegadoProvider.parseExploreKinds(from: exploreJSON)
        #expect(kinds.count == 3)
        let serverFilter = kinds[0]
        let modeFilter = kinds[1]
        let rankKind = kinds[2]

        #expect(serverFilter.isSelectFilter == true)
        #expect(serverFilter.isHeader == false)
        #expect(serverFilter.options == ["https://node1.example.com", "https://node2.example.com"])
        #expect(modeFilter.isSelectFilter == true)
        #expect(modeFilter.options == ["小说", "听书", "短剧", "漫画"])
        #expect(rankKind.isSelectFilter == false)
        #expect(rankKind.url == "https://node1.example.com/rank?page={{page}}")

        // Execute real JS filter action against isolated LegadoRuntimeStore
        let suiteName = "com.novelreader.tests.explorefilter.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let runtimeStore = LegadoRuntimeStore(defaults: defaults)

        let source = LegadoBookSource(
            bookSourceUrl: "https://agg.example.com",
            bookSourceName: "测试聚合源",
            jsLib: """
            function show(m, t) {
                const { source } = this;
                var raw = source.getVariable() || '{}';
                var data = JSON.parse(raw);
                data[t] = m;
                source.setVariable(JSON.stringify(data));
            }
            """
        )

        let provider = LegadoProvider(source: source, store: runtimeStore)
        _ = try await provider.executeExploreFilterAction(
            kind: modeFilter,
            selectedOption: "听书",
            allFilters: [serverFilter, modeFilter]
        )
        _ = try await provider.executeExploreFilterAction(
            kind: serverFilter,
            selectedOption: "https://node2.example.com",
            allFilters: [serverFilter, modeFilter]
        )

        let savedVar = runtimeStore.getSourceVariable(sourceKey: source.bookSourceUrl)
        #expect(savedVar.contains(#""find_tab":"听书""#))
        #expect(savedVar.contains(#""server":"https://node2.example.com""#))
        #expect(LegadoProvider.isSourceInAudioMode(sourceURL: source.bookSourceUrl, store: runtimeStore) == true)

        // Encoded data:;base64 aggregate URL with 听书 tab marker -> directly routed to player
        let encodedAudioPayload = Data(#"{"item_id":"123","tab":"听书","sources":"番茄"}"#.utf8).base64EncodedString()
        #expect(LegadoProvider.isAudioBookURL("data:;base64,\(encodedAudioPayload),{\"type\":\"test\"}") == true)

        let encodedNovelPayload = Data(#"{"item_id":"123","tab":"小说","sources":"番茄"}"#.utf8).base64EncodedString()
        #expect(LegadoProvider.isAudioBookURL("data:;base64,\(encodedNovelPayload)") == false)
    }
}
