import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewCharacterHistoryTests: XCTestCase {
    func testLaterCharacterDetailsAreHiddenWhenReturningToAnEarlierChapter() throws {
        let schema = Schema([BookCharacterEntry.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let bookID = UUID()
        XCTAssertEqual(try BookCharacterStore.merge(
            [AICharacterDraft(name: "阿青", summary: "初入门派的少年", aliases: [])],
            bookID: bookID, bookTitle: "测试书", chapterIndex: 1, into: context), 1)
        try context.save()
        XCTAssertEqual(try BookCharacterStore.merge(
            [AICharacterDraft(name: "阿青", summary: "第四十章揭晓的幕后真凶", aliases: ["黑衣主谋"])],
            bookID: bookID, bookTitle: "测试书", chapterIndex: 39, into: context), 0)
        try context.save()
        let late = BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 39, in: context)
        XCTAssertEqual(late.count, 1)
        XCTAssertTrue(late[0].summary.contains("幕后真凶"), "前置：后期档案确实更新成功")
        let early = BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 1, in: context)
        XCTAssertFalse(early.contains { $0.summary.contains("幕后真凶") || $0.aliasList.contains("黑衣主谋") },
            "回看第二章时，不得显示第四十章才写入的人物结局或别名")
        let prompt = BookCharacterStore.extractionPrompt(bookTitle: "测试书", throughChapterIndex: 1,
            contextExcerpt: "阿青初入门派。", existing: early)
        XCTAssertFalse(prompt.user.contains("幕后真凶"), "早期提取请求也不能被后期档案污染")
    }

    func testEarlierExtractionDoesNotOverwriteLaterKnowledgeOrLeakItsAliases() throws {
        let context = try makeContext()
        let bookID = UUID()
        try BookCharacterStore.merge([.init(name: "阿青", summary: "初入门派", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 1, into: context)
        try BookCharacterStore.merge([.init(name: "阿青", summary: "后期掌门", aliases: ["黑衣掌门"])],
            bookID: bookID, bookTitle: "书", chapterIndex: 39, into: context)
        try BookCharacterStore.merge([.init(name: "阿青", summary: "早期弟子", aliases: ["小青"])],
            bookID: bookID, bookTitle: "书", chapterIndex: 2, into: context)
        try context.save()
        let early = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 2, in: context).first)
        let late = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 39, in: context).first)
        XCTAssertEqual(early.summary, "早期弟子")
        XCTAssertEqual(early.aliasList, ["小青"])
        XCTAssertEqual(early.lastSeenChapterIndex, 2)
        XCTAssertEqual(late.summary, "后期掌门")
        XCTAssertEqual(Set(late.aliasList), ["小青", "黑衣掌门"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 1, "读取历史不得插入投影行")
        let persisted = try XCTUnwrap(try context.fetch(FetchDescriptor<BookCharacterEntry>()).first)
        XCTAssertEqual(persisted.summary, "后期掌门", "读取早期投影不得改写持久化最新信息")
    }

    func testLegacyEntryDoesNotPretendItsLatestSummaryWasKnownAtFirstAppearance() throws {
        let context = try makeContext()
        let bookID = UUID()
        context.insert(BookCharacterEntry(bookID: bookID, firstSeenChapterIndex: 1,
            lastSeenChapterIndex: 39, name: "后期真名", summary: "后期身份", aliases: "早期化名"))
        try context.save()
        let early = BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 1, in: context)
        XCTAssertTrue(early.isEmpty, "旧档案无法证明任何字段在早期已知，应暂不投影")
        let late = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 39, in: context).first)
        XCTAssertEqual(late.summary, "后期身份")
        XCTAssertEqual(late.aliasList, ["早期化名"])
        try BookCharacterStore.merge([.init(name: "早期化名", summary: "早期资料", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 2, into: context)
        let revised = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 2, in: context).first)
        XCTAssertEqual(revised.name, "早期化名", "补提取不能把旧档案的后期真名带入新版本")
        XCTAssertFalse(revised.aliasList.contains("后期真名"))
    }

    func testSameChapterRevisionPreservesEarlierNonemptySummaryAndAliases() throws {
        let context = try makeContext()
        let bookID = UUID()
        try BookCharacterStore.merge([.init(name: "阿青", summary: "少年", aliases: ["青衣"])],
            bookID: bookID, bookTitle: "书", chapterIndex: 3, into: context)
        try BookCharacterStore.merge([.init(name: "阿青", summary: "", aliases: ["小青"])],
            bookID: bookID, bookTitle: "书", chapterIndex: 3, into: context)
        let entry = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 3, in: context).first)
        XCTAssertEqual(entry.summary, "少年")
        XCTAssertEqual(Set(entry.aliasList), ["小青", "青衣"])
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([BookCharacterEntry.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        return ModelContext(container)
    }
}
