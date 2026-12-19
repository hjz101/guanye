import Foundation
import Testing
@testable import NovelReader

@Suite("Chapter Bilingual Translator & Cache Tests")
struct ChapterBilingualTranslatorTests {

    @Test("SHA-256 disk cache saves, reloads, measures, and clears cleanly")
    func diskCacheRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bilingual-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bookID = UUID()
        let chapter = "第一段测试原文。\n第二段测试原文。"
        let translations: [Int: String] = [
            0: "First test paragraph.",
            1: "Second test paragraph."
        ]

        #expect(ChapterBilingualDiskCache.load(bookID: bookID, chapterText: chapter, targetLanguage: .english, baseDirectory: tempDir) == nil)

        ChapterBilingualDiskCache.save(translations, bookID: bookID, chapterText: chapter, targetLanguage: .english, baseDirectory: tempDir)
        let loaded = ChapterBilingualDiskCache.load(bookID: bookID, chapterText: chapter, targetLanguage: .english, baseDirectory: tempDir)
        #expect(loaded == translations)
        #expect(ChapterBilingualDiskCache.totalBytes(baseDirectory: tempDir) > 0)

        // Different language misses cache
        #expect(ChapterBilingualDiskCache.load(bookID: bookID, chapterText: chapter, targetLanguage: .japanese, baseDirectory: tempDir) == nil)

        ChapterBilingualDiskCache.clearAll(baseDirectory: tempDir)
        #expect(ChapterBilingualDiskCache.totalBytes(baseDirectory: tempDir) == 0)
    }

    @Test("Batch JSON parser handles clean and markdown-fenced responses")
    func batchJSONParsing() {
        let raw = """
        ```json
        {"translations": {"0": "Hello world", "1": "Good morning"}}
        ```
        """
        let parsed = ChapterBilingualEngine.parseTranslationBatchJSON(raw)
        #expect(parsed[0] == "Hello world")
        #expect(parsed[1] == "Good morning")
    }

    @Test("TextPaginator renders off, bilingual, and translatedOnly modes accurately")
    func textPaginatorBilingualModes() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 20,
            verticalInsetBottom: 20,
            theme: .paper
        )
        let content = "山雨欲来风满楼。\n故人西辞黄鹤楼。"
        let trans: [Int: String] = [
            0: "The rising wind forebodes the coming storm.",
            1: "My old friend bids farewell at Yellow Crane Tower."
        ]

        let offAttr = TextPaginator.buildAttributedChapter(
            title: "第一章", content: content, config: config,
            bilingualMode: .off, bilingualTranslations: trans
        )
        #expect(offAttr.string.contains("山雨欲来风满楼"))
        #expect(!offAttr.string.contains("coming storm"))

        let biAttr = TextPaginator.buildAttributedChapter(
            title: "第一章", content: content, config: config,
            bilingualMode: .bilingual, bilingualTranslations: trans
        )
        #expect(biAttr.string.contains("山雨欲来风满楼"))
        #expect(biAttr.string.contains("coming storm"))

        let onlyAttr = TextPaginator.buildAttributedChapter(
            title: "第一章", content: content, config: config,
            bilingualMode: .translatedOnly, bilingualTranslations: trans
        )
        #expect(!onlyAttr.string.contains("山雨欲来风满楼"))
        #expect(onlyAttr.string.contains("coming storm"))
    }

    @Test("Offline TranslationSession request queues and persists to disk cache on completion")
    @MainActor
    func offlineTranslationRequestAppliesAndCaches() {
        let suiteName = "test.bilingual.offline.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("bilingual-off-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: cacheDir)
        }

        let store = ChapterBilingualStore(defaults: defaults, cacheDirectory: cacheDir)
        store.mode = .bilingual
        store.targetLanguage = .english
        store.preferOfflineSystemTranslation = true

        let bookID = UUID()
        let text = "春风得意马蹄疾。\n一日看尽长安花。"
        var didUpdate = false
        store.ensureTranslations(for: bookID, chapterText: text) { didUpdate = true }

        guard let req = store.pendingOfflineRequest else {
            Issue.record("Expected pendingOfflineRequest when offline translation is preferred")
            return
        }
        #expect(req.paragraphs.count == 2)
        store.applyOfflineTranslations([0: "Riding fast in the spring breeze.", 1: "Seeing all Chang'an flowers in one day."], for: req)
        #expect(didUpdate)
        #expect(store.pendingOfflineRequest == nil)
        #expect(store.translations(for: bookID, chapterText: text)[1]?.contains("Chang'an") == true)
    }
}
