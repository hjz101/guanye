import Foundation

/// Preserves one search result's chapter identity and the coordinate system of its location.
struct LocalLibraryReadingTarget: Equatable, Sendable {
    enum Position: Equatable, Sendable {
        case searchMatch(InBookSearchMatch)
        case paragraph(Int)
        case bookmark(UUID)
    }

    let chapterID: UUID?
    /// Fallback array position for legacy notes whose chapter no longer has a persistent identity.
    let chapterIndex: Int
    let position: Position
    var chapterMeta: ChapterMeta? = nil

    var id: String {
        let chapter = chapterID?.uuidString ?? String(chapterIndex)
        switch position {
        case .searchMatch(let match):
            return "\(chapter)-\(match.bodyParagraphIndex)-\(match.localHitRange.location)-\(match.localHitRange.length)"
        case .paragraph(let index): return "\(chapter)-paragraph-\(index)"
        case .bookmark(let id): return "\(chapter)-bookmark-\(id.uuidString)"
        }
    }
}

/// One hit in the local library search: body text, a bookmark, or a reader note.
struct LocalLibraryHit: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case content
        case bookmark
        case note
    }

    let id: String
    let kind: Kind
    let bookID: UUID
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    /// Snippet with the keyword highlighted by the UI using `highlightRange`.
    let snippet: String
    /// UTF-16 range of the keyword inside `snippet`.
    let highlightRange: Range<Int>
    /// Body paragraph used for the result's context and accessibility metadata.
    let paragraphIndex: Int
    let readingTarget: LocalLibraryReadingTarget

    init(
        kind: Kind, bookID: UUID, bookTitle: String, chapterIndex: Int,
        chapterTitle: String, snippet: String, highlightRange: Range<Int>, paragraphIndex: Int,
        id: String? = nil, readingTarget: LocalLibraryReadingTarget? = nil
    ) {
        self.kind = kind
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.snippet = snippet
        self.highlightRange = highlightRange
        self.paragraphIndex = paragraphIndex
        let target = readingTarget ?? LocalLibraryReadingTarget(chapterID: nil, chapterIndex: chapterIndex, position: .paragraph(paragraphIndex))
        self.readingTarget = target
        self.id = id ?? "\(kind.rawValue)-\(bookID.uuidString)-\(target.id)"
    }
}

/// Bounded, case/diacritic-insensitive scanning over text with per-book and per-chapter limits.
///
/// Kept pure so large-library behaviour (limits, overlapping, snippet extraction) is unit-testable
/// without loading SwiftData. The async coordinator below feeds it one chapter at a time so no
/// million-character book is ever fully materialized on the main thread at once.
enum LocalLibraryMatcher {
    /// At most this many hits per book and per chapter, so one prolific book can't flood the UI.
    static let maximumHitsPerBook = 20
    static let maximumHitsPerChapter = 5
    static let snippetRadius = 36

    /// All keyword ranges in `text`, non-overlapping, bounded by `limit`.
    static func ranges(of keyword: String, in text: String, limit: Int) -> [Range<Int>] {
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var results: [Range<Int>] = []
        var searchStart = text.startIndex
        while results.count < limit, searchStart < text.endIndex {
            guard let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                                         range: searchStart..<text.endIndex, locale: .current), !found.isEmpty else { break }
            let lower = found.lowerBound.utf16Offset(in: text)
            let upper = found.upperBound.utf16Offset(in: text)
            results.append(lower..<upper)
            searchStart = found.upperBound
        }
        return results
    }

    /// A short snippet around a UTF-16 range, with the matched keyword's UTF-16 range in the snippet.
    static func snippet(in text: String, around match: Range<Int>) -> (text: String, highlight: Range<Int>) {
        let source = text as NSString
        let lower = max(0, match.lowerBound - snippetRadius)
        let upper = min(source.length, match.upperBound + snippetRadius)
        let range = source.rangeOfComposedCharacterSequences(for: NSRange(location: lower, length: upper - lower))
        let prefix = range.location > 0 ? "…" : ""
        let suffix = NSMaxRange(range) < source.length ? "…" : ""
        let piece = source.substring(with: range)
        let highlightStart = prefix.utf16.count + (match.lowerBound - range.location)
        let highlightEnd = highlightStart + (match.upperBound - match.lowerBound)
        return (prefix + piece + suffix, highlightStart..<highlightEnd)
    }

    /// Converts a UTF-16 range to a String.Index range for safe AttributedString highlighting.
    static func stringRange(for utf16Range: Range<Int>, in text: String) -> Range<String.Index>? {
        let length = text.utf16.count
        guard utf16Range.lowerBound >= 0, utf16Range.upperBound <= length,
              utf16Range.lowerBound <= utf16Range.upperBound else { return nil }
        let start = String.Index(utf16Offset: utf16Range.lowerBound, in: text)
        let end = String.Index(utf16Offset: utf16Range.upperBound, in: text)
        return start..<end
    }
}
