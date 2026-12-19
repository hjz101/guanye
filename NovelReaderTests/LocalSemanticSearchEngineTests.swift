import Foundation
import Testing
@testable import NovelReader

@Suite("LocalSemanticSearchEngine")
struct LocalSemanticSearchEngineTests {
    @Test("Retrieves relevant fuzzy Chinese paragraphs via BM25 and respects spoiler boundary")
    func fuzzySearchAndSpoilerLimit() {
        let chapters: [LocalSemanticSearchEngine.ChapterInput] = [
            .init(
                index: 0,
                title: "第一章 山洞奇遇",
                content: "少年避雨闯入幽暗的山洞，在石壁缝隙里意外发现了一本泛黄的古旧秘籍。\n洞外雨声淅沥，他小心翼翼收好竹简。"
            ),
            .init(
                index: 1,
                title: "第二章 客栈风波",
                content: "长街客栈里人声鼎沸，几名江湖客围坐饮酒谈论武林大会。"
            ),
            .init(
                index: 2,
                title: "第三章 终极剧透",
                content: "山洞秘籍的真正主人竟是失踪多年的老宗主，最终揭晓全部秘密。"
            )
        ]

        let hits = LocalSemanticSearchEngine.search(
            query: "山洞里发现古旧秘籍",
            chapters: chapters,
            maxChapterIndex: 1,
            limit: 10
        )
        #expect(!hits.isEmpty)
        #expect(hits.first?.chapterIndex == 0)
        #expect(hits.allSatisfy { $0.chapterIndex <= 1 })
    }

    @Test("Empty query returns empty result set cleanly")
    func emptyQuery() {
        let hits = LocalSemanticSearchEngine.search(
            query: "   ",
            chapters: [.init(index: 0, title: "第一章", content: "测试正文内容足够长的一段话。")]
        )
        #expect(hits.isEmpty)
    }
}
