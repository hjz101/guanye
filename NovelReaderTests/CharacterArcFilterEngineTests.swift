import Foundation
import Testing
@testable import NovelReader

@Suite("CharacterArcFilterEngine")
struct CharacterArcFilterEngineTests {
    @Test("Matches primary name and aliases while strictly enforcing spoiler boundary")
    func aliasMatchingAndSpoilerBoundary() {
        let chapters: [CharacterArcFilterEngine.ChapterInput] = [
            .init(index: 0, title: "第一章 初遇", text: "林渊踏入青云城，路人皆不知这位青衫客的来历。"),
            .init(index: 1, title: "第二章 客栈", text: "夜雨敲窗，掌柜独自拨弄算盘。"),
            .init(index: 2, title: "第三章 剑会", text: "青衫客拔剑出鞘，林渊之名顿时传遍四座。"),
            .init(index: 3, title: "第四章 终局剧透", text: "林渊揭开最后谜底，真相大白。")
        ]

        let spoilerSafe = CharacterArcFilterEngine.scanAppearances(
            keywords: ["林渊", "青衫客"],
            chapters: chapters,
            throughChapterIndex: 2
        )
        #expect(spoilerSafe.count == 2)
        #expect(spoilerSafe[0].chapterIndex == 0)
        #expect(spoilerSafe[0].mentionCount == 2)
        #expect(spoilerSafe[1].chapterIndex == 2)
        #expect(spoilerSafe[1].mentionCount == 2)
        #expect(spoilerSafe[1].snippet.contains("青衫客"))

        let fullBook = CharacterArcFilterEngine.scanAppearances(
            keywords: ["林渊", "青衫客"],
            chapters: chapters,
            throughChapterIndex: nil
        )
        #expect(fullBook.count == 3)
        #expect(fullBook.last?.chapterIndex == 3)
    }
}
