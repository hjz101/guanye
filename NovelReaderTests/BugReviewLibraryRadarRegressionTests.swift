import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewLibraryRadarRegressionTests: XCTestCase {
    func testDirectoryRenumberingDoesNotShowThePreviousChaptersCachedBody() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "目录插章", sourceType: .customAPI, sourceIdentifier: "real", totalChapters: 2)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "甲章", url: "https://book.test/a", cachedContent: "甲章独有的正文", book: book))
        context.insert(Chapter(index: 1, title: "乙章", url: "https://book.test/b", cachedContent: "乙章独有的正文", book: book))
        try context.save()
        book.mergeOnlineDirectory([
            ChapterMeta(index: 0, title: "新公告", url: "https://book.test/notice"),
            ChapterMeta(index: 1, title: "甲章", url: "https://book.test/a"),
            ChapterMeta(index: 2, title: "乙章", url: "https://book.test/b")
        ], in: context, discoveredAt: Date())
        book.sortedChapters[0].cachedContent = "全新公告正文"
        try context.save()
        XCTAssertEqual(book.sortedChapters.map(\.title), ["新公告", "甲章", "乙章"])
        XCTAssertEqual(book.sortedChapters[0].url, "https://book.test/notice")
        let suite = "review2.renumber." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults),
            apiConfigSnapshot: .init(baseURL: "https://book.test", bearerToken: "", isEnabled: true))
        defer { vm.setPrivacyLocked(true) }
        await vm.loadChapter(at: 0)
        XCTAssertEqual(vm.currentChapterTitle, "新公告", "前置：实际加载了更新后的目录项")
        XCTAssertFalse(vm.currentChapterText.contains("甲章独有的正文"), "新公告不能展示旧索引甲章的缓存")
        XCTAssertNotEqual(book.sortedChapters[1].cachedContent, "乙章独有的正文", "URL 身份已变，旧正文必须迁移或失效")
    }

    func testLateRadarDirectoryCannotReplaceTheNewSourcesDirectory() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeOnlineBook(in: context)
        try context.save()
        let gate = Review2RadarGate()
        let radar = BookshelfUpdateRadar()
        radar.start(jobs: [.init(book: book, provider: Review2RadarProvider(gate: gate))], context: context)
        try await waitUntil { await gate.hasDirectoryRequest }
        try replaceSource(of: book, in: context)
        await gate.finishDirectory([ChapterMeta(index: 0, title: "旧源返回的第一章", url: "https://old.test/c0")])
        try await waitUntil { !radar.isRunning }
        XCTAssertEqual(book.sourceIdentifier, "https://new.test", "前置：换源已成功")
        XCTAssertEqual(book.sortedChapters.map(\.title), ["新源第一章", "新源第二章"], "旧请求迟到不得覆盖新源目录或删除新源章节")
        XCTAssertEqual(book.sortedChapters.first?.url, "https://new.test/c0")
    }

    func testLateRadarPrecacheCannotWriteIntoTheNewSourcesSameIndexChapter() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeOnlineBook(in: context)
        try context.save()
        let gate = Review2RadarGate()
        let radar = BookshelfUpdateRadar()
        radar.start(jobs: [.init(book: book, provider: Review2RadarProvider(gate: gate))], context: context, precacheLatestChapter: true)
        try await waitUntil { await gate.hasDirectoryRequest }
        await gate.finishDirectory([
            ChapterMeta(index: 0, title: "旧源第一章", url: "https://old.test/c0"),
            ChapterMeta(index: 1, title: "旧源第二章", url: "https://old.test/c1")
        ])
        try await waitUntil { await gate.hasBodyRequest }
        XCTAssertEqual(radar.entries.first?.state, .caching(1))
        try replaceSource(of: book, in: context)
        await gate.finishBody("只有旧源才有的正文")
        try await waitUntil { !radar.isRunning }
        XCTAssertEqual(book.sourceIdentifier, "https://new.test")
        XCTAssertEqual(book.sortedChapters[1].title, "新源第二章")
        XCTAssertNil(book.sortedChapters[1].cachedContent, "旧源预缓存不能写入换源后同索引的新 Chapter")
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self,
            ReadingSession.self, LocalReaderNote.self, PendingTXTRecovery.self, BookCharacterEntry.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    private func makeOnlineBook(in context: ModelContext) -> Book {
        let book = Book(title: "换源测试", sourceType: .legadoSource, sourceIdentifier: "https://old.test",
            bookURL: "https://old.test/book", tocURL: "https://old.test/toc", totalChapters: 1)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "旧源第一章", url: "https://old.test/c0", book: book))
        return book
    }

    private func replaceSource(of book: Book, in context: ModelContext) throws {
        for chapter in book.chapters { context.delete(chapter) }
        book.chapters.removeAll()
        book.sourceIdentifier = "https://new.test"
        book.bookURL = "https://new.test/book"
        book.tocURL = "https://new.test/toc"
        book.totalChapters = 2
        for index in 0..<2 {
            context.insert(Chapter(index: index, title: index == 0 ? "新源第一章" : "新源第二章", url: "https://new.test/c\(index)", book: book))
        }
        try context.save()
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("审查前置状态未在4秒内到达")
        throw URLError(.timedOut)
    }
}

private struct Review2RadarProvider: BookContentProvider {
    let gate: Review2RadarGate
    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] { await gate.directory() }
    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { await gate.body() }
}

private actor Review2RadarGate {
    var directoryContinuation: CheckedContinuation<[ChapterMeta], Never>?
    var bodyContinuation: CheckedContinuation<String, Never>?
    var hasDirectoryRequest: Bool { directoryContinuation != nil }
    var hasBodyRequest: Bool { bodyContinuation != nil }
    func directory() async -> [ChapterMeta] { await withCheckedContinuation { directoryContinuation = $0 } }
    func body() async -> String { await withCheckedContinuation { bodyContinuation = $0 } }
    func finishDirectory(_ chapters: [ChapterMeta]) { directoryContinuation?.resume(returning: chapters); directoryContinuation = nil }
    func finishBody(_ text: String) { bodyContinuation?.resume(returning: text); bodyContinuation = nil }
}
