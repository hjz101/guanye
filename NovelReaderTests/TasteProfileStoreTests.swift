import Foundation
import Testing
@testable import NovelReader

@Suite("TasteProfileStoreTests")
struct TasteProfileStoreTests {

    @Test("封神、已读完、高评分与弃坑权重打分正确")
    func tagWeightScoring() {
        let samples: [TasteBookSample] = [
            TasteBookSample(title: "诡秘之主", intro: "克苏鲁 奇幻 蒸汽", readingStatus: .masterpiece, starRating: 5),
            TasteBookSample(title: "道诡异仙", intro: "克苏鲁 诡异 仙侠", readingStatus: .finished, starRating: 4),
            TasteBookSample(title: "某无脑爽文", intro: "都市 系统", tags: ["都市", "系统"], readingStatus: .dropped, starRating: 1)
        ]

        let weights = TasteProfileEngine.computeTagWeights(from: samples)
        // 克苏鲁: masterpiece(3)+rating(2) + finished(2)+rating(2) = 9.0
        #expect((weights["克苏鲁"] ?? 0) == 9.0)
        // 都市: dropped(-3) + star1(-1.5) = -4.5
        #expect((weights["都市"] ?? 0) == -4.5)
    }

    @Test("雷区关键词与最小字数门槛正确折叠屏蔽")
    func minefieldAndWordCountFiltering() {
        let config = TasteProfileConfig(
            isEnabled: true,
            blockedKeywords: ["后宫", "无脑"],
            minimumWordCountWan: 50
        )
        let weights = ["仙侠": 5.0]

        let blockedByKeyword = TasteProfileEngine.evaluate(
            title: "最强后宫修仙录",
            intro: "仙侠故事",
            kind: "仙侠",
            wordCount: "120万字",
            tagWeights: weights,
            config: config
        )
        #expect(blockedByKeyword.isBlocked)

        let blockedByLength = TasteProfileEngine.evaluate(
            title: "新书试读",
            intro: "仙侠",
            kind: "仙侠",
            wordCount: "18万字",
            tagWeights: weights,
            config: config
        )
        #expect(blockedByLength.isBlocked)

        let matched = TasteProfileEngine.evaluate(
            title: "青云问道",
            intro: "凡人仙侠慢热长篇",
            kind: "仙侠",
            wordCount: "180万字",
            tagWeights: weights,
            config: config
        )
        #expect(matched.isMatched)
    }

    @Test("空书架冷启动不报错且返回中性结果")
    func emptyShelfColdStart() {
        let weights = TasteProfileEngine.computeTagWeights(from: [])
        #expect(weights.isEmpty)

        let verdict = TasteProfileEngine.evaluate(
            title: "任意书名",
            intro: "任意简介",
            kind: nil,
            wordCount: nil,
            tagWeights: weights,
            config: TasteProfileConfig()
        )
        #expect(verdict == .neutral)
    }

    @Test("未读新书不误计为已读 1 章")
    @MainActor
    func unreadBookDoesNotInflateTasteWeights() {
        let suite = "TasteUnread.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let unread = Book(
            title: "未读玄幻测试",
            author: "作者A",
            intro: "系统修真长生飞升",
            sourceType: .legadoSource,
            sourceIdentifier: "src",
            bookURL: "https://example.com/1",
            totalChapters: 200
        )
        #expect(TasteProfileStore.effectiveReadChapters(for: unread, readingMinutes: 0) == 0)

        let store = TasteProfileStore(defaults: defaults, configKey: "test.taste.unread")
        store.rebuild(from: [unread], sessions: [])
        let unreadWeight = store.tagWeights["修真"] ?? 0

        unread.currentChapterIndex = 25
        #expect(TasteProfileStore.effectiveReadChapters(for: unread, readingMinutes: 0) == 26)
        store.rebuild(from: [unread], sessions: [])
        let readWeight = store.tagWeights["修真"] ?? 0

        #expect(readWeight > unreadWeight)
    }
}
