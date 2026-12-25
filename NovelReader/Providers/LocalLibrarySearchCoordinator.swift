import Foundation
import SwiftData

/// Scans the user's cached books, bookmarks and notes for a keyword.
///
/// The scan runs on a background `ModelContext` and yields batches, so the UI can present early hits
/// without waiting for the whole library and a cancellation stops work promptly. Pure matching and
/// snippet logic lives in `LocalLibraryMatcher` and is unit-tested separately.
@MainActor
final class LocalLibrarySearchService {
    /// Hard ceiling across the whole library. Prevents a common keyword from producing millions of hits.
    static let maximumTotalHits = 200

    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
    }

    /// Streams batches of hits. `onBatch` is called on the MainActor; `onFinish` always fires once.
    @discardableResult
    func search(
        keyword: String,
        in context: ModelContext,
        onBatch: @escaping @MainActor ([LocalLibraryHit]) -> Void,
        onFinish: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        cancel()
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { onFinish(); return Task {} }

        let task = Task { [weak self] in
            defer { onFinish() }
            do {
                try await self?.scan(keyword: trimmed, in: context, onBatch: onBatch)
            } catch is CancellationError {
                // Expected on dismissal or a new query; no UI error needed.
            } catch {
                // A damaged store should not take down search: the batches already delivered remain.
            }
        }
        self.task = task
        return task
    }

    private func scan(
        keyword: String,
        in context: ModelContext,
        onBatch: @escaping @MainActor ([LocalLibraryHit]) -> Void
    ) async throws {
        let books = ((try? context.fetch(FetchDescriptor<Book>(sortBy: [SortDescriptor(\.lastReadAt, order: .reverse)]))) ?? [])
            .filter { $0.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate($0.id) }
        let notes = ((try? context.fetch(FetchDescriptor<LocalReaderNote>())) ?? [])
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        let bookmarks = ((try? context.fetch(FetchDescriptor<Bookmark>())) ?? [])
            .filter { mark in mark.book.map { !PrivateBookshelfStore.shared.isPrivate($0.id) } ?? false }

        // Pre-group notes and bookmarks by bookID once to avoid O(books * records) scans.
        let notesByBook = Dictionary(grouping: notes, by: \.bookID)
        var bookmarksByBook: [UUID: [Bookmark]] = [:]
        for mark in bookmarks {
            if let bookID = mark.book?.id {
                bookmarksByBook[bookID, default: []].append(mark)
            }
        }
        let txtProvider = LocalTXTProvider()
        let epubProvider = LocalEPUBProvider()

        var delivered = 0
        var pending: [LocalLibraryHit] = []

        func emitIfNeeded(force: Bool = false) async throws {
            guard pending.count >= 12 || (force && !pending.isEmpty) else { return }
            try Task.checkCancellation()
            let batch = pending
            pending.removeAll()
            delivered += batch.count
            onBatch(batch)
            if delivered >= Self.maximumTotalHits {
                pending.removeAll()
                throw CancellationError()
            }
        }

        for book in books {
            try Task.checkCancellation()
            var perBook = 0
            let chapters = book.sortedChapters
            let descriptor = BookDescriptor(book: book)
            var skippedSinceYield = 0

            // Body text: one chapter at a time, never holding a whole book's text in memory.
            for (chapterPosition, chapter) in chapters.enumerated() {
                try Task.checkCancellation()
                var body = chapter.cachedContent ?? ""
                if body.isEmpty {
                    // Local files are not cached into chapters; read them one chapter at a time.
                    switch book.sourceType {
                    case .localTXT: body = (try? await txtProvider.fetchContent(for: descriptor, chapter: chapter.meta)) ?? ""
                    case .localEPUB: body = (try? await epubProvider.fetchContent(for: descriptor, chapter: chapter.meta)) ?? ""
                    default: break
                    }
                }
                guard !body.isEmpty else {
                    skippedSinceYield += 1
                    if skippedSinceYield >= 32 {
                        skippedSinceYield = 0
                        await Task.yield()
                    }
                    continue
                }
                skippedSinceYield = 0
                await Task.yield()
                let text = body
                let title = chapter.title
                let matches = ChapterBodyText.searchMatches(
                    chapterIndex: chapterPosition, chapterTitle: title, content: text, needle: keyword,
                    limit: min(LocalLibraryMatcher.maximumHitsPerChapter,
                               LocalLibraryMatcher.maximumHitsPerBook - perBook)
                )
                for match in matches {
                    let range = match.localHitRange.location..<NSMaxRange(match.localHitRange)
                    let snippet = LocalLibraryMatcher.snippet(in: match.paragraphText, around: range)
                    pending.append(LocalLibraryHit(
                        kind: .content, bookID: book.id, bookTitle: book.title,
                        chapterIndex: chapter.index, chapterTitle: title,
                        snippet: snippet.text, highlightRange: snippet.highlight,
                        paragraphIndex: match.bodyParagraphIndex,
                        readingTarget: LocalLibraryReadingTarget(chapterID: chapter.id, chapterIndex: chapterPosition, position: .searchMatch(match), chapterMeta: chapter.meta)
                    ))
                    perBook += 1
                }
                try await emitIfNeeded()
                if perBook >= LocalLibraryMatcher.maximumHitsPerBook { break }
            }

            let bookNotes = notesByBook[book.id] ?? []
            let bookBookmarks = bookmarksByBook[book.id] ?? []
            guard !bookNotes.isEmpty || !bookBookmarks.isEmpty else {
                try await emitIfNeeded(force: true)
                continue
            }
            let chaptersByIndex = Dictionary(
                chapters.map { ($0.index, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            // Notes for this book.
            for note in bookNotes {
                let haystack = [note.paragraphExcerpt, note.content].filter { !$0.isEmpty }.joined(separator: "：")
                guard let range = LocalLibraryMatcher.ranges(of: keyword, in: haystack, limit: 1).first else { continue }
                let snippet = LocalLibraryMatcher.snippet(in: haystack, around: range)
                let matchedChapter = chaptersByIndex[note.chapterIndex]
                pending.append(LocalLibraryHit(
                    kind: .note, bookID: book.id, bookTitle: book.title,
                    chapterIndex: note.chapterIndex, chapterTitle: note.chapterTitle,
                    snippet: snippet.text, highlightRange: snippet.highlight,
                    paragraphIndex: max(0, note.paragraphIndex),
                    id: "note-\(note.id.uuidString)",
                    readingTarget: LocalLibraryReadingTarget(
                        chapterID: matchedChapter?.id,
                        chapterIndex: note.chapterIndex, position: .paragraph(max(0, note.paragraphIndex)),
                        chapterMeta: matchedChapter?.meta)
                ))
                perBook += 1
                try await emitIfNeeded()
            }

            // Bookmarks for this book.
            for mark in bookBookmarks {
                let haystack = [mark.excerpt, mark.note].filter { !$0.isEmpty }.joined(separator: "：")
                guard let range = LocalLibraryMatcher.ranges(of: keyword, in: haystack, limit: 1).first else { continue }
                let snippet = LocalLibraryMatcher.snippet(in: haystack, around: range)
                let matchedChapter = chaptersByIndex[mark.chapterIndex]
                pending.append(LocalLibraryHit(
                    kind: .bookmark, bookID: book.id, bookTitle: book.title,
                    chapterIndex: mark.chapterIndex, chapterTitle: mark.chapterTitle,
                    snippet: snippet.text, highlightRange: snippet.highlight,
                    paragraphIndex: 0,
                    id: "bookmark-\(mark.id.uuidString)",
                    readingTarget: LocalLibraryReadingTarget(
                        chapterID: matchedChapter?.id,
                        chapterIndex: mark.chapterIndex, position: .bookmark(mark.id),
                        chapterMeta: matchedChapter?.meta)
                ))
                perBook += 1
                try await emitIfNeeded()
            }

            try await emitIfNeeded(force: true)
        }
        try await emitIfNeeded(force: true)
    }
}
