import Foundation
import Testing
@testable import NovelReader

@Suite("Reading Enhancements & Vault Tests")
struct ReadingEnhancementsAndVaultTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.guanye.tests.m0.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    // MARK: - 1. SceneAmbienceClassifier & ReadingEnhancementStore

    @Test("SceneAmbienceClassifier detects rain, fireplace, ocean, breeze, tension, and neutral")
    func sceneAmbienceClassification() {
        #expect(SceneAmbienceClassifier.classify(chapterText: "窗外大雨滂沱，雨夜里雷鸣阵阵，细雨敲窗。") == .rain)
        #expect(SceneAmbienceClassifier.classify(chapterText: "客栈内炉火正旺，篝火与烛火映照着酒馆木桌。") == .fireplace)
        #expect(SceneAmbienceClassifier.classify(chapterText: "大海之上惊涛拍岸，海浪与江水涌入孤舟渡口。") == .ocean)
        #expect(SceneAmbienceClassifier.classify(chapterText: "竹林深处微风拂过树叶，清风伴着山风与月色。") == .breeze)
        #expect(SceneAmbienceClassifier.classify(chapterText: "场中杀气腾腾，双方剑拔弩张，生死危急只在一瞬。") == .tension)
        #expect(SceneAmbienceClassifier.classify(chapterText: "他推开木门，静静坐下翻开账簿。") == .neutral)
        #expect(SceneAmbienceClassifier.classify(chapterText: "") == .neutral)
    }

    @Test("ReadingEnhancementStore persists paper foley, bionic reading, and ruler settings")
    @MainActor
    func readingEnhancementPersistence() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ReadingEnhancementStore(defaults: defaults)
        store.bionicReadingEnabled = true
        store.bionicStrength = 0.60
        store.readingRulerEnabled = true
        store.readingRulerHeight = 140
        store.paperFoleyEnabled = true
        store.paperFoleyStyle = .vintageBook
        store.paperFoleyHeadphonesOnly = false
        store.paperFoleyVolume = 0.80
        store.paperHapticsEnabled = true
        store.rsvpWordsPerMinute = 780

        let reloaded = ReadingEnhancementStore(defaults: defaults)
        #expect(reloaded.bionicReadingEnabled == true)
        #expect(abs(reloaded.bionicStrength - 0.60) < 0.001)
        #expect(reloaded.readingRulerEnabled == true)
        #expect(abs(reloaded.readingRulerHeight - 140) < 0.001)
        #expect(reloaded.paperFoleyEnabled == true)
        #expect(reloaded.paperFoleyStyle == .vintageBook)
        #expect(reloaded.paperFoleyHeadphonesOnly == false)
        #expect(abs(reloaded.paperFoleyVolume - 0.80) < 0.001)
        #expect(reloaded.paperHapticsEnabled == true)
        #expect(reloaded.rsvpWordsPerMinute == 780)
    }

    // MARK: - 2. WorldbuildingCodexStore

    @Test("WorldbuildingCodexStore supports book-scoped CRUD, templates, and reload")
    @MainActor
    func worldbuildingCodexCRUDAndTemplates() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let bookA = UUID()
        let bookB = UUID()
        let store = WorldbuildingCodexStore(defaults: defaults)

        let entry = WorldbuildingEntry(
            bookID: bookA,
            category: .faction,
            name: "青云宗",
            summary: "正道大派"
        )
        store.add(entry)
        #expect(store.entries(for: bookA, category: .faction).count == 1)
        #expect(store.entries(for: bookB).isEmpty)

        // Duplicate name + category in same book should be ignored
        store.add(WorldbuildingEntry(bookID: bookA, category: .faction, name: "青云宗", summary: "重复"))
        #expect(store.entries(for: bookA, category: .faction).count == 1)

        // Apply starter realm ladder template
        let preset = WorldbuildingStarterTemplate.presets[0]
        let added = store.applyTemplate(preset, to: bookA)
        #expect(added == preset.entries.count)
        let realms = store.entries(for: bookA, category: .realm)
        #expect(realms.count == preset.entries.count)
        #expect(realms.first?.tierRank == 1)

        // Persist & reload
        let reloaded = WorldbuildingCodexStore(defaults: defaults)
        #expect(reloaded.entries(for: bookA).count == preset.entries.count + 1)

        reloaded.delete(id: entry.id)
        #expect(reloaded.entries(for: bookA, category: .faction).isEmpty)
    }

    // MARK: - 3. ChapterQualityInspector & ChapterDiffComparator

    @Test("ChapterQualityInspector catches garbled, anti-piracy, short, and duplicate chapters")
    func chapterQualityThresholds() {
        #expect(ChapterQualityInspector.inspect(chapterText: "   \n  ") == nil)

        let garbled = String(repeating: "正文内容", count: 60) + "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}"
        #expect(ChapterQualityInspector.inspect(chapterText: garbled)?.severity == .critical)

        let antiPiracy = String(repeating: "铺垫内容。", count: 50) + "本章为防盗章，正在手打中，请稍等片刻。"
        #expect(ChapterQualityInspector.inspect(chapterText: antiPiracy)?.severity == .critical)

        let shortText = "这是一段字数明显不足一百六十字的残缺章节。"
        #expect(ChapterQualityInspector.inspect(chapterText: shortText)?.severity == .warning)

        let repeatedPara = "这是一段超过二十四个字的重复测试段落，用于验证书源重复抓取检测逻辑是否准确触发。"
        let dupChapter = Array(repeating: repeatedPara, count: 6).joined(separator: "\n")
        #expect(ChapterQualityInspector.inspect(chapterText: dupChapter)?.severity == .warning)

        let cleanChapter = (1...8).map { "第\($0)段正常推进剧情，人物对话自然流畅，场景描写细腻完整，字数充足。" }.joined(separator: "\n")
        #expect(ChapterQualityInspector.inspect(chapterText: cleanChapter) == nil)
    }

    @Test("ChapterDiffComparator computes consistent paragraph-level LCS diffs")
    func chapterDiffConsistency() {
        let a = "第一段\n第二段旧版\n第三段"
        let b = "第一段\n第二段新版\n第三段\n第四段新增"
        let diff = ChapterDiffComparator.diffParagraphs(current: a, candidate: b)

        let unchanged = diff.filter { $0.kind == .unchanged }.map(\.text)
        let removed = diff.filter { $0.kind == .removed }.map(\.text)
        let added = diff.filter { $0.kind == .added }.map(\.text)

        #expect(unchanged == ["第一段", "第三段"])
        #expect(removed == ["第二段旧版"])
        #expect(added == ["第二段新版", "第四段新增"])
    }

    // MARK: - 4. PrivateBookshelfStore

    @Test("PrivateBookshelfStore persists hide, unhide, and removeDeletedBook states")
    @MainActor
    func privateBookshelfPersistence() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let bookID = UUID()
        let store = PrivateBookshelfStore(defaults: defaults)
        #expect(store.isPrivate(bookID) == false)

        store.hide(bookID)
        #expect(store.isPrivate(bookID) == true)
        #expect(store.count == 1)

        let reloaded = PrivateBookshelfStore(defaults: defaults)
        #expect(reloaded.isPrivate(bookID) == true)

        reloaded.unhide(bookID)
        #expect(reloaded.isPrivate(bookID) == false)

        reloaded.hide(bookID)
        reloaded.removeDeletedBook(bookID)
        #expect(reloaded.isPrivate(bookID) == false)
    }

    // MARK: - 5. TTSSleepFadeStore

    @Test("TTSSleepFadeStore consumes pending smart rewind exactly once for matching book")
    @MainActor
    func ttsSleepFadeSingleConsume() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let bookA = UUID()
        let bookB = UUID()
        let store = TTSSleepFadeStore(defaults: defaults)
        store.smartRewindSeconds = 75

        store.recordSleepTimerExpired(for: bookA)
        // Wrong book should not consume
        #expect(store.consumePendingSmartRewind(for: bookB) == 0)
        // Matching book consumes once
        #expect(store.consumePendingSmartRewind(for: bookA) == 75)
        // Second call returns 0
        #expect(store.consumePendingSmartRewind(for: bookA) == 0)
    }

    // MARK: - 6. HighlightRulePack & StoryPacingAnalyzer

    @Test("HighlightRulePack round-trips share codes and StoryPacingAnalyzer bounds scores to [0, 1]")
    func highlightRulePackAndStoryPacing() {
        let pack = HighlightRulePack.curatedGenrePacks[0]
        #expect(!pack.rules.isEmpty)
        let code = HighlightRulePack.exportShareCode(from: pack.rules)
        #expect(code?.hasPrefix(HighlightRulePack.sharePrefix) == true)

        let imported = HighlightRulePack.importRules(from: code ?? "")
        #expect(imported?.count == pack.rules.count)
        #expect(imported?.first?.pattern == pack.rules.first?.pattern)

        // Empty chapters safety
        #expect(StoryPacingAnalyzer.analyze(chapters: [], bookmarks: [], currentChapterIndex: 0).isEmpty)

        // Score bounds check
        let metas = [
            ChapterMeta(index: 0, title: "第一章 启程", url: ""),
            ChapterMeta(index: 1, title: "第二章 血战突破！", url: ""),
            ChapterMeta(index: 2, title: "第三章 大结局反转！", url: "")
        ]
        let points = StoryPacingAnalyzer.analyze(chapters: metas, bookmarks: [], currentChapterIndex: 1)
        #expect(points.count == 3)
        for pt in points {
            #expect(pt.heatScore >= 0.0 && pt.heatScore <= 1.0)
        }
    }
}
