import Foundation
import SwiftData

enum GlobalFullTextMatchKind: String, CaseIterable, Identifiable, Sendable {
    case chapterContent
    case readerNote
    case foreshadowing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chapterContent: return "缓存正文"
        case .readerNote: return "划线批注"
        case .foreshadowing: return "伏笔线索"
        }
    }

    var systemImage: String {
        switch self {
        case .chapterContent: return "doc.text.magnifyingglass"
        case .readerNote: return "highlighter"
        case .foreshadowing: return "sparkle.magnifyingglass"
        }
    }
}

struct GlobalFullTextHit: Identifiable, Sendable {
    let id = UUID()
    let bookID: UUID
    let bookTitle: String
    let author: String
    let chapterIndex: Int
    let chapterTitle: String
    let kind: GlobalFullTextMatchKind
    let snippet: String
    let charOffset: Int
}

struct GlobalFullTextSearchCorpus: Sendable {
    struct CachedChapterSnapshot: Sendable {
        let bookID: UUID
        let bookTitle: String
        let author: String
        let chapterIndex: Int
        let chapterTitle: String
        let text: String
    }

    struct NoteSnapshot: Sendable {
        let bookID: UUID
        let bookTitle: String
        let author: String
        let chapterIndex: Int
        let chapterTitle: String
        let text: String
    }

    struct ClueSnapshot: Sendable {
        let bookID: UUID
        let bookTitle: String
        let author: String
        let chapterIndex: Int
        let chapterTitle: String
        let text: String
    }

    let chapters: [CachedChapterSnapshot]
    let notes: [NoteSnapshot]
    let clues: [ClueSnapshot]
}

enum GlobalFullTextSearchService {
    @MainActor
    static func buildCorpus(
        books: [Book],
        notes: [LocalReaderNote],
        clues: [ForeshadowingClue]
    ) -> GlobalFullTextSearchCorpus {
        let bookMap = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })

        var chapterSnapshots: [GlobalFullTextSearchCorpus.CachedChapterSnapshot] = []
        for book in books {
            for chapter in book.sortedChapters {
                guard let content = chapter.cachedContent, !content.isEmpty else { continue }
                chapterSnapshots.append(.init(
                    bookID: book.id,
                    bookTitle: book.title,
                    author: book.author,
                    chapterIndex: chapter.index,
                    chapterTitle: chapter.title,
                    text: content
                ))
            }
        }

        let noteSnapshots: [GlobalFullTextSearchCorpus.NoteSnapshot] = notes.compactMap { note in
            let combined = [note.paragraphExcerpt, note.content]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ｜ 批注：")
            guard !combined.isEmpty else { return nil }
            let book = bookMap[note.bookID]
            return .init(
                bookID: note.bookID,
                bookTitle: note.bookTitle.isEmpty ? (book?.title ?? "未命名书籍") : note.bookTitle,
                author: book?.author ?? "",
                chapterIndex: note.chapterIndex,
                chapterTitle: note.chapterTitle,
                text: combined
            )
        }

        let clueSnapshots: [GlobalFullTextSearchCorpus.ClueSnapshot] = clues.compactMap { clue in
            let combined = [clue.excerpt, clue.note, clue.resolvedNote]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ｜ ")
            guard !combined.isEmpty else { return nil }
            let book = bookMap[clue.bookID]
            return .init(
                bookID: clue.bookID,
                bookTitle: clue.bookTitle.isEmpty ? (book?.title ?? "未命名书籍") : clue.bookTitle,
                author: book?.author ?? "",
                chapterIndex: clue.chapterIndex,
                chapterTitle: clue.chapterTitle,
                text: combined
            )
        }

        return GlobalFullTextSearchCorpus(
            chapters: chapterSnapshots,
            notes: noteSnapshots,
            clues: clueSnapshots
        )
    }

    nonisolated static func search(
        query rawQuery: String,
        in corpus: GlobalFullTextSearchCorpus,
        scope: GlobalFullTextMatchKind? = nil,
        maxTotalHits: Int = 120
    ) -> [GlobalFullTextHit] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        var hits: [GlobalFullTextHit] = []
        hits.reserveCapacity(min(maxTotalHits, 48))

        if scope == nil || scope == .readerNote {
            for note in corpus.notes {
                if hits.count >= maxTotalHits { break }
                if let range = note.text.range(of: query, options: .caseInsensitive) {
                    hits.append(GlobalFullTextHit(
                        bookID: note.bookID,
                        bookTitle: note.bookTitle,
                        author: note.author,
                        chapterIndex: note.chapterIndex,
                        chapterTitle: note.chapterTitle.isEmpty ? "第 \(note.chapterIndex + 1) 章" : note.chapterTitle,
                        kind: .readerNote,
                        snippet: makeSnippet(from: note.text, around: range),
                        charOffset: 0
                    ))
                }
            }
        }

        if scope == nil || scope == .foreshadowing {
            for clue in corpus.clues {
                if hits.count >= maxTotalHits { break }
                if let range = clue.text.range(of: query, options: .caseInsensitive) {
                    hits.append(GlobalFullTextHit(
                        bookID: clue.bookID,
                        bookTitle: clue.bookTitle,
                        author: clue.author,
                        chapterIndex: clue.chapterIndex,
                        chapterTitle: clue.chapterTitle.isEmpty ? "第 \(clue.chapterIndex + 1) 章" : clue.chapterTitle,
                        kind: .foreshadowing,
                        snippet: makeSnippet(from: clue.text, around: range),
                        charOffset: 0
                    ))
                }
            }
        }

        if scope == nil || scope == .chapterContent {
            for chapter in corpus.chapters {
                if hits.count >= maxTotalHits { break }
                var searchStart = chapter.text.startIndex
                var chapterHits = 0
                while chapterHits < 3, hits.count < maxTotalHits,
                      let range = chapter.text.range(of: query, options: .caseInsensitive, range: searchStart..<chapter.text.endIndex) {
                    let offset = chapter.text.distance(from: chapter.text.startIndex, to: range.lowerBound)
                    hits.append(GlobalFullTextHit(
                        bookID: chapter.bookID,
                        bookTitle: chapter.bookTitle,
                        author: chapter.author,
                        chapterIndex: chapter.chapterIndex,
                        chapterTitle: chapter.chapterTitle.isEmpty ? "第 \(chapter.chapterIndex + 1) 章" : chapter.chapterTitle,
                        kind: .chapterContent,
                        snippet: makeSnippet(from: chapter.text, around: range),
                        charOffset: offset
                    ))
                    chapterHits += 1
                    searchStart = range.upperBound
                }
            }
        }

        return hits
    }

    nonisolated private static func makeSnippet(from text: String, around range: Range<String.Index>, radius: Int = 36) -> String {
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        var piece = String(text[start..<end])
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if start > text.startIndex { piece = "…" + piece }
        if end < text.endIndex { piece += "…" }
        return piece
    }
}
