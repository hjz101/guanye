import Foundation
import Observation
import SwiftData

/// A single unread serial chapter entry included in the "今日追更合刊" continuous feed.
struct DailyDigestEntry: Identifiable, Sendable, Equatable {
    let id: String
    let bookID: UUID
    let bookTitle: String
    let author: String
    /// Position index in `book.sortedChapters`.
    let chapterIndex: Int
    let chapterTitle: String
    var bodyText: String?
    var isRead: Bool

    init(
        bookID: UUID,
        bookTitle: String,
        author: String = "",
        chapterIndex: Int,
        chapterTitle: String,
        bodyText: String? = nil,
        isRead: Bool = false
    ) {
        self.id = "\(bookID.uuidString)_\(chapterIndex)"
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.author = author
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.bodyText = bodyText
        self.isRead = isRead
    }
}

/// Builds and manages the continuous "今日追更合刊" reading feed from updated online serials.
@Observable
@MainActor
final class DailyDigestFeedStore {
    static let shared = DailyDigestFeedStore()

    nonisolated static let maxPerBookKey = "bookshelf.dailyDigest.maxPerBook.v1"

    private let defaults: UserDefaults

    var maxChaptersPerBook: Int {
        didSet {
            let clamped = min(max(maxChaptersPerBook, 1), 10)
            if maxChaptersPerBook != clamped {
                maxChaptersPerBook = clamped
                return
            }
            defaults.set(clamped, forKey: Self.maxPerBookKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.integer(forKey: Self.maxPerBookKey)
        self.maxChaptersPerBook = saved >= 1 ? min(saved, 10) : 3
    }

    /// Counts how many bookshelf online serials currently have unread newer chapters using scalar metadata only
    /// (zero SwiftData `chapters` faulting on `BookshelfView.body` passes).
    static func updatedBooksCount(in books: [Book]) -> Int {
        var count = 0
        for book in books {
            guard book.isInBookshelf, book.isOnlineNovel else { continue }
            if book.unreadUpdateCount > 0 {
                count += 1
                continue
            }
            let nextPosition = max(0, book.currentChapterIndex + 1)
            if book.totalChapters > nextPosition {
                count += 1
            }
        }
        return count
    }

    /// Returns eligible updated online serials sorted by pinned status then most recent update time.
    static func eligibleUpdatedBooks(from books: [Book]) -> [Book] {
        books
            .filter { book in
                guard book.isInBookshelf, book.isOnlineNovel else { return false }
                let nextPosition = max(0, book.currentChapterIndex + 1)
                if book.unreadUpdateCount > 0 || book.totalChapters > nextPosition {
                    return true
                }
                if book.totalChapters == 0 {
                    return book.chapters.count > nextPosition
                }
                return false
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return Book.recentlyUpdatedBefore(lhs, rhs)
            }
    }

    /// Collects up to `maxPerBook` unread chapters per updated online book into a continuous digest.
    static func buildEntries(from books: [Book], maxPerBook: Int = 3) -> [DailyDigestEntry] {
        let cap = min(max(maxPerBook, 1), 10)
        let sorted = eligibleUpdatedBooks(from: books)
        var entries: [DailyDigestEntry] = []

        for book in sorted {
            let ordered = book.sortedChapters
            guard !ordered.isEmpty else { continue }
            let startPos: Int
            if let lastFinished = book.lastFinishedChapterIndex,
               let firstUnreadIdx = ordered.firstIndex(where: { $0.index > lastFinished }) {
                startPos = firstUnreadIdx
            } else {
                startPos = min(max(0, book.currentChapterIndex + 1), ordered.count)
            }
            guard startPos < ordered.count else { continue }
            let endPos = min(ordered.count, startPos + cap)
            for pos in startPos..<endPos {
                let ch = ordered[pos]
                entries.append(
                    DailyDigestEntry(
                        bookID: book.id,
                        bookTitle: book.title,
                        author: book.author,
                        chapterIndex: pos,
                        chapterTitle: ch.title,
                        bodyText: ch.cachedContent,
                        isRead: false
                    )
                )
            }
        }
        return entries
    }

    /// Writes back progress strictly to the book matching `entry.bookID` without affecting other books.
    @discardableResult
    static func markEntryRead(
        _ entry: DailyDigestEntry,
        in books: [Book],
        modelContext: ModelContext,
        now: Date = .now
    ) -> Bool {
        guard let target = books.first(where: { $0.id == entry.bookID }) else { return false }
        let ordered = target.sortedChapters
        if entry.chapterIndex > target.currentChapterIndex {
            target.currentChapterIndex = entry.chapterIndex
            target.currentCharOffset = 0
        }
        target.lastReadAt = now
        target.updateUnreadProgress(position: entry.chapterIndex, finishedChapter: true, orderedChapters: ordered)
        try? modelContext.save()
        return true
    }
}
