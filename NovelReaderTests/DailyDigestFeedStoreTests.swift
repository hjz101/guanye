import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("F2 今日追更合刊连读队列与进度回写")
struct DailyDigestFeedStoreTests {

    @Test("多书合刊按置顶与最近更新时间排序，并按单书上限截断")
    @MainActor
    func buildEntriesSortingAndCap() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let ctx = container.mainContext

        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let pinnedBook = Book(title: "置顶神书", sourceType: .legadoSource, currentChapterIndex: 0, totalChapters: 5)
        pinnedBook.isPinned = true
        pinnedBook.lastChapterDiscoveredAt = now.addingTimeInterval(-3600)
        ctx.insert(pinnedBook)
        for i in 0..<5 {
            ctx.insert(Chapter(index: i, title: "置顶第\(i + 1)章", url: "ch://p/\(i)", cachedContent: "内容\(i)", book: pinnedBook))
        }

        let newerBook = Book(title: "刚更新热书", sourceType: .legadoSource, currentChapterIndex: 0, totalChapters: 4)
        newerBook.lastChapterDiscoveredAt = now
        ctx.insert(newerBook)
        for i in 0..<4 {
            ctx.insert(Chapter(index: i, title: "热书第\(i + 1)章", url: "ch://n/\(i)", cachedContent: "内容\(i)", book: newerBook))
        }
        try ctx.save()

        let entries = DailyDigestFeedStore.buildEntries(from: [newerBook, pinnedBook], maxPerBook: 2)
        #expect(entries.count == 4)
        // Pinned book appears first with 2 unread chapters (index 1, 2)
        #expect(entries[0].bookID == pinnedBook.id)
        #expect(entries[0].chapterIndex == 1)
        #expect(entries[1].bookID == pinnedBook.id)
        #expect(entries[1].chapterIndex == 2)
        // Then newer book with 2 unread chapters (index 1, 2)
        #expect(entries[2].bookID == newerBook.id)
        #expect(entries[2].chapterIndex == 1)
        #expect(entries[3].bookID == newerBook.id)
        #expect(entries[3].chapterIndex == 2)
    }

    @Test("合刊标记已读仅回写目标书目，不跨书污染")
    @MainActor
    func markEntryReadIsolatedToTargetBook() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let ctx = container.mainContext

        let bookA = Book(title: "书A", sourceType: .legadoSource, currentChapterIndex: 0, totalChapters: 3)
        let bookB = Book(title: "书B", sourceType: .legadoSource, currentChapterIndex: 0, totalChapters: 3)
        ctx.insert(bookA)
        ctx.insert(bookB)
        for i in 0..<3 {
            ctx.insert(Chapter(index: i, title: "A-\(i)", url: "ch://a/\(i)", book: bookA))
            ctx.insert(Chapter(index: i, title: "B-\(i)", url: "ch://b/\(i)", book: bookB))
        }
        try ctx.save()

        let entryA = DailyDigestEntry(bookID: bookA.id, bookTitle: "书A", chapterIndex: 2, chapterTitle: "A-2")
        let readTime = Date(timeIntervalSince1970: 1_800_005_000)
        let ok = DailyDigestFeedStore.markEntryRead(entryA, in: [bookA, bookB], modelContext: ctx, now: readTime)

        #expect(ok)
        #expect(bookA.currentChapterIndex == 2)
        #expect(bookA.lastReadAt == readTime)
        #expect(bookB.currentChapterIndex == 0)
    }
}
