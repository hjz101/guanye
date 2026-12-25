import Foundation
import Testing
@testable import NovelReader

@Suite("剧情脑图构建与防剧透约束")
struct PlotMindMapAndEntityLookupTests {

    @Test("PlotMindMapBuilder 严格遵循防剧透章节上限并按四大分支组装节点")
    func mindMapBuilderEnforcesSpoilerCeilingAndBuildsBranches() {
        let bookID = UUID()
        let digest1 = AICompanionPlotDigest(
            startChapterIndex: 0,
            endChapterIndex: 4,
            summary: "主角踏入宗门，初识师尊。"
        )
        let futureDigest = AICompanionPlotDigest(
            startChapterIndex: 20,
            endChapterIndex: 25,
            summary: "未来剧透章节，不应出现。"
        )
        let charVisible = BookCharacterEntry(
            bookID: bookID,
            bookTitle: "凡人测试",
            firstSeenChapterIndex: 1,
            lastSeenChapterIndex: 5,
            name: "韩立",
            summary: "谨慎稳健的散修",
            aliases: "韩跑跑"
        )
        let charSpoiler = BookCharacterEntry(
            bookID: bookID,
            bookTitle: "凡人测试",
            firstSeenChapterIndex: 30,
            lastSeenChapterIndex: 35,
            name: "未来Boss",
            summary: "后期反派"
        )
        let clueVisible = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "凡人测试",
            chapterIndex: 2,
            chapterTitle: "第三章",
            excerpt: "掌天瓶微微发热",
            note: "神秘绿液的真正来历",
            category: .foreshadowing
        )
        let clueSpoiler = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "凡人测试",
            chapterIndex: 40,
            chapterTitle: "第四十一章",
            excerpt: "剧透",
            note: "不应出现在第 8 章脑图",
            category: .foreshadowing
        )
        let lore = WorldbuildingEntry(
            bookID: bookID,
            category: .faction,
            name: "七玄门",
            summary: "江湖帮派"
        )

        let tree = PlotMindMapBuilder.build(
            bookTitle: "凡人测试",
            digests: [digest1, futureDigest],
            characters: [charVisible, charSpoiler],
            clues: [clueVisible, clueSpoiler],
            worldbuilding: [lore],
            ceilingChapterIndex: 8
        )

        #expect(tree.rootTitle == "凡人测试")
        #expect(tree.totalLeafCount == 4)
        let plotBranch = tree.branches.first(where: { $0.kind == .plotArcs })
        #expect(plotBranch?.nodes.count == 1)
        let charBranch = tree.branches.first(where: { $0.kind == .characters })
        #expect(charBranch?.nodes.map(\.title) == ["韩立"])
        let clueBranch = tree.branches.first(where: { $0.kind == .clues })
        #expect(clueBranch?.nodes.count == 1)
        let loreBranch = tree.branches.first(where: { $0.kind == .worldbuilding })
        #expect(loreBranch?.nodes.map(\.title) == ["七玄门"])
    }
}
