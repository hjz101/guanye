import Foundation
import Testing
@testable import NovelReader

@Suite("F1 养肥重开无剧透前情提要引擎")
struct ReadingRecapEngineTests {

    @Test("触发条件严格校验开关、章节下限与闲置天数边界")
    func triggerThresholds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sixPointNineDaysAgo = now.addingTimeInterval(-6.9 * 86_400)
        let sevenDaysAgo = now.addingTimeInterval(-7.0 * 86_400)

        #expect(!ReadingRecapEngine.shouldTrigger(lastReadAt: sixPointNineDaysAgo, currentChapterIndex: 5, now: now, isEnabled: true, thresholdDays: 7))
        #expect(ReadingRecapEngine.shouldTrigger(lastReadAt: sevenDaysAgo, currentChapterIndex: 2, now: now, isEnabled: true, thresholdDays: 7))
        #expect(!ReadingRecapEngine.shouldTrigger(lastReadAt: sevenDaysAgo, currentChapterIndex: 1, now: now, isEnabled: true, thresholdDays: 7))
        #expect(!ReadingRecapEngine.shouldTrigger(lastReadAt: sevenDaysAgo, currentChapterIndex: 10, now: now, isEnabled: false, thresholdDays: 7))
    }

    @Test("严格防剧透：绝不读取当前章及未来章节与未来伏笔")
    func strictSpoilerBoundary() {
        let bookID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let chapters: [ReadingRecapChapterSlice] = [
            ReadingRecapChapterSlice(index: 0, title: "第一章 初入宗门", body: "林墨踏入青云宗，拜见师尊。\n林墨在演武场拔剑练气。"),
            ReadingRecapChapterSlice(index: 1, title: "第二章 秘境开启", body: "林墨与苏婉同行进入秘境。\n两人在石碑前发现古老残卷。"),
            ReadingRecapChapterSlice(index: 2, title: "第三章 未来剧透章", body: "大反派最终身份竟是掌门，结局惊天反转。"),
            ReadingRecapChapterSlice(index: 3, title: "第四章 更远剧透章", body: "主角飞升仙界彻底完结。")
        ]
        let pastClue = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "青云录",
            chapterIndex: 1,
            chapterTitle: "第二章 秘境开启",
            excerpt: "石碑上的神秘纹路",
            note: "石碑暗藏阵法"
        )
        let futureClue = ForeshadowingClue(
            bookID: bookID,
            bookTitle: "青云录",
            chapterIndex: 2,
            chapterTitle: "第三章 未来剧透章",
            excerpt: "掌门真实身份",
            note: "掌门是最终反派"
        )

        let recap = ReadingRecapEngine.buildOfflineRecap(
            bookID: bookID,
            currentChapterIndex: 2,
            lastReadAt: now.addingTimeInterval(-10 * 86_400),
            now: now,
            chapters: chapters,
            knownCharacters: ["林墨", "苏婉", "掌门"],
            foreshadowings: [pastClue, futureClue],
            bookmarks: [
                (chapterIndex: 1, excerpt: "古老残卷微微发亮"),
                (chapterIndex: 3, excerpt: "未来书签绝不能出现")
            ]
        )

        #expect(recap.daysSinceLastRead == 10)
        #expect(recap.recentChapterTitles == ["第一章 初入宗门", "第二章 秘境开启"])
        #expect(!recap.trailingExcerpts.joined().contains("大反派"))
        #expect(recap.keyCharacters.contains("林墨"))
        #expect(!recap.keyCharacters.contains("掌门"))
        #expect(recap.pendingForeshadowings.count == 1)
        #expect(!recap.pendingForeshadowings.joined().contains("最终反派"))
        #expect(recap.recentBookmarkExcerpt == "古老残卷微微发亮")
    }

    @Test("磁盘缓存按 bookID 与 currentChapterIndex 准确读写与隔离")
    func diskCacheRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecapCacheTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bookID = UUID()
        let snap = ReadingRecapSnapshot(
            bookID: bookID,
            currentChapterIndex: 8,
            daysSinceLastRead: 9,
            recentChapterTitles: ["第6章", "第7章", "第8章"],
            trailingExcerpts: ["【第8章】雨夜长剑出鞘。"],
            keyCharacters: ["林墨"],
            codexHighlights: [],
            pendingForeshadowings: [],
            recentBookmarkExcerpt: nil,
            aiSummaryLines: ["林墨突破瓶颈。", "宗门大比即将开启。"],
            generatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        ReadingRecapDiskCache.save(snap, directory: tempDir)

        let loaded = ReadingRecapDiskCache.load(bookID: bookID, currentChapterIndex: 8, directory: tempDir)
        #expect(loaded == snap)
        let miss = ReadingRecapDiskCache.load(bookID: bookID, currentChapterIndex: 9, directory: tempDir)
        #expect(miss == nil)
    }
}
