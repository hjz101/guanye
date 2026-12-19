import Foundation

struct CharacterArcAppearance: Identifiable, Equatable, Sendable {
    let chapterIndex: Int
    let chapterTitle: String
    let mentionCount: Int
    let snippet: String
    let firstMatchOffset: Int

    var id: Int { chapterIndex }
}

/// Scans chapters for occurrences of a character (including aliases) or clue keyword,
/// enforcing an optional spoiler boundary (`throughChapterIndex`).
enum CharacterArcFilterEngine {
    struct ChapterInput: Sendable {
        let index: Int
        let title: String
        let text: String
    }

    nonisolated static func scanAppearances(
        keywords: [String],
        chapters: [ChapterInput],
        throughChapterIndex: Int? = nil
    ) -> [CharacterArcAppearance] {
        let cleanKeywords = Array(
            Set(
                keywords
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        guard !cleanKeywords.isEmpty else { return [] }

        var results: [CharacterArcAppearance] = []
        for chapter in chapters {
            if let limit = throughChapterIndex, chapter.index > limit {
                continue
            }
            guard !chapter.text.isEmpty else { continue }
            var totalHits = 0
            var earliestRange: Range<String.Index>? = nil

            for kw in cleanKeywords {
                var searchStart = chapter.text.startIndex
                while searchStart < chapter.text.endIndex,
                      let range = chapter.text.range(of: kw, options: .caseInsensitive, range: searchStart..<chapter.text.endIndex) {
                    totalHits += 1
                    if earliestRange == nil || range.lowerBound < earliestRange!.lowerBound {
                        earliestRange = range
                    }
                    searchStart = range.upperBound
                }
            }

            if totalHits > 0, let firstRange = earliestRange {
                let offset = chapter.text.utf16.distance(from: chapter.text.startIndex, to: firstRange.lowerBound)
                let snippet = buildSnippet(in: chapter.text, around: firstRange, radius: 42)
                results.append(CharacterArcAppearance(
                    chapterIndex: chapter.index,
                    chapterTitle: chapter.title,
                    mentionCount: totalHits,
                    snippet: snippet,
                    firstMatchOffset: offset
                ))
            }
        }
        return results.sorted { $0.chapterIndex < $1.chapterIndex }
    }

    private nonisolated static func buildSnippet(in text: String, around range: Range<String.Index>, radius: Int) -> String {
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        let raw = String(text[start..<end])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = start > text.startIndex ? "…" : ""
        let suffix = end < text.endIndex ? "…" : ""
        return "\(prefix)\(raw)\(suffix)"
    }
}
