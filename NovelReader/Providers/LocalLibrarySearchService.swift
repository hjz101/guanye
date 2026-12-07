import Foundation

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
    /// Byte/paragraph anchor for jumping into the reader.
    let paragraphIndex: Int

    init(
        kind: Kind, bookID: UUID, bookTitle: String, chapterIndex: Int,
        chapterTitle: String, snippet: String, highlightRange: Range<Int>, paragraphIndex: Int,
        id: String? = nil
    ) {
        self.kind = kind
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.snippet = snippet
        self.highlightRange = highlightRange
        self.paragraphIndex = paragraphIndex
        self.id = id ?? "\(kind.rawValue)-\(bookID.uuidString)-\(chapterIndex)-\(paragraphIndex)-\(highlightRange.lowerBound)"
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
        let foldedNeedle = folded(needle)
        guard !foldedNeedle.isEmpty else { return [] }
        let foldedText = folded(text)

        var results: [Range<Int>] = []
        var searchStart = foldedText.startIndex
        while results.count < limit, searchStart < foldedText.endIndex {
            let found = foldedText.range(of: foldedNeedle, range: searchStart..<foldedText.endIndex)
            guard let foldedRange = found else { break }
            // Folding preserves UTF-16 length for CJK/Latin; map back through the original string.
            let lower = foldedText.utf16.distance(from: foldedText.startIndex, to: foldedRange.lowerBound)
            let upper = foldedText.utf16.distance(from: foldedText.startIndex, to: foldedRange.upperBound)
            results.append(lower..<upper)
            searchStart = foldedRange.upperBound
        }
        return results
    }

    /// A short snippet around a UTF-16 range, with the matched keyword's UTF-16 range in the snippet.
    static func snippet(in text: String, around match: Range<Int>) -> (text: String, highlight: Range<Int>) {
        let utf16 = Array(text.utf16)
        let lower = max(0, match.lowerBound - snippetRadius)
        let upper = min(utf16.count, match.upperBound + snippetRadius)
        let prefix = lower > 0 ? "…" : ""
        let suffix = upper < utf16.count ? "…" : ""
        // Decode by scalars so a snippet never ends inside a surrogate pair.
        var piece = ""
        var cursor = 0
        for scalar in text.unicodeScalars {
            let next = cursor + scalar.utf16.count
            if cursor >= lower, next <= upper { piece.unicodeScalars.append(scalar) }
            cursor = next
            if cursor >= upper { break }
        }
        let highlightStart = prefix.utf16.count + (match.lowerBound - lower)
        let highlightEnd = highlightStart + (match.upperBound - match.lowerBound)
        return (prefix + piece + suffix, highlightStart..<highlightEnd)
    }

    private static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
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
