import Foundation
import Testing
@testable import NovelReader

@Suite("AggregatedSourceCompareTests")
struct AggregatedSourceCompareTests {

    private func makeResult(
        id: String,
        sourceID: String,
        sourceName: String,
        latest: String?
    ) -> SearchBookResult {
        SearchBookResult(
            id: id,
            title: "凡人修仙传",
            author: "忘语",
            intro: "一个普通山村穷小子",
            coverURL: nil,
            bookURL: "src://book/\(id)",
            tocURL: "src://toc/\(id)",
            latestChapter: latest,
            sourceName: sourceName,
            sourceIdentifier: sourceID,
            sourceType: .legadoSource,
            wordCount: "745万字",
            kind: "仙侠"
        )
    }

    @Test("提取中文与阿拉伯数字章节号")
    func extractChapterNumbers() {
        #expect(SourceComparisonRanker.extractChapterNumber(from: "第1234章 飞升灵界") == 1234)
        #expect(SourceComparisonRanker.extractChapterNumber(from: "第一千二百零八回 终战") == 1208)
        #expect(SourceComparisonRanker.extractChapterNumber(from: "Chapter 88 Awakening") == 88)
        #expect(SourceComparisonRanker.extractChapterNumber(from: "第十二节") == 12)
        #expect(SourceComparisonRanker.extractChapterNumber(from: "完本感言") == nil)
    }

    @Test("按最新章进度、延迟最速、健康分稳定排序")
    func sortModesOrderEntriesDeterministically() {
        let a = AggregatedSourceEntry(
            result: makeResult(id: "a", sourceID: "src://a", sourceName: "快源", latest: "第980章"),
            responseLatencyMs: 320,
            latestChapterTitle: "第980章",
            wordCount: "300万字",
            updatedHint: nil,
            supportsComments: false,
            healthScore: 88
        )
        let b = AggregatedSourceEntry(
            result: makeResult(id: "b", sourceID: "src://b", sourceName: "新章源", latest: "第1205章"),
            responseLatencyMs: 1400,
            latestChapterTitle: "第1205章",
            wordCount: "350万字",
            updatedHint: nil,
            supportsComments: true,
            healthScore: 76
        )
        let c = AggregatedSourceEntry(
            result: makeResult(id: "c", sourceID: "src://c", sourceName: "稳源", latest: "第1100章"),
            responseLatencyMs: 650,
            latestChapterTitle: "第1100章",
            wordCount: "320万字",
            updatedHint: nil,
            supportsComments: false,
            healthScore: 96
        )

        let byChapter = SourceComparisonRanker.sort([a, b, c], by: .latestChapter)
        #expect(byChapter.map(\.result.sourceName) == ["新章源", "稳源", "快源"])

        let byLatency = SourceComparisonRanker.sort([a, b, c], by: .fastestLatency)
        #expect(byLatency.map(\.result.sourceName) == ["快源", "稳源", "新章源"])

        let byHealth = SourceComparisonRanker.sort([a, b, c], by: .healthScore)
        #expect(byHealth.map(\.result.sourceName) == ["稳源", "快源", "新章源"])
    }

    @Test("聚合方法保留每个候选源的延迟与健康指标")
    func aggregateCarriesSourceMetrics() {
        let r1 = makeResult(id: "1", sourceID: "src://one", sourceName: "起点书源", latest: "第100章")
        let r2 = makeResult(id: "2", sourceID: "src://two", sourceName: "备用源", latest: "第120章")
        let metrics: [String: AggregatedSourceMetrics] = [
            "src://one": AggregatedSourceMetrics(responseLatencyMs: 410, supportsComments: true, healthScore: 95),
            "src://two": AggregatedSourceMetrics(responseLatencyMs: 920, supportsComments: false, healthScore: 72)
        ]

        let groups = AggregatedSearchBook.aggregate([r1, r2], keyword: "凡人修仙传", metricsBySourceID: metrics)
        #expect(groups.count == 1)
        #expect(groups[0].sourceEntries.count == 2)

        let one = groups[0].sourceEntries.first { $0.result.sourceIdentifier == "src://one" }
        #expect(one?.responseLatencyMs == 410)
        #expect(one?.supportsComments == true)
        #expect(one?.healthScore == 95)
    }
}
