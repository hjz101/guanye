import Foundation
import SwiftData

/// A single chapter-scoped appearance of a word, character, or foreshadowing term
/// strictly within `[0 ... ceilingChapterIndex]` (never leaks future chapters).
struct SpoilerFreeRecallHit: Identifiable, Hashable, Sendable {
    let id: String
    let chapterIndex: Int
    let chapterTitle: String
    let occurrenceCount: Int
    let snippet: String
    let charOffset: Int
}

/// One milestone in a character's spoiler-capped appearance timeline.
struct CharacterTimelineMilestone: Identifiable, Hashable, Sendable {
    let chapterIndex: Int
    let name: String
    let summary: String
    let aliases: [String]

    var id: Int { chapterIndex }
}

struct SpoilerFreeRecallResult: Sendable {
    let query: String
    let ceilingChapterIndex: Int
    let scannedChapterCount: Int
    let totalMatchedChapters: Int
    let totalOccurrences: Int
    let firstAppearance: SpoilerFreeRecallHit?
    let hits: [SpoilerFreeRecallHit]
}

/// Searches strictly within already-read chapters (`0...ceilingChapterIndex`) to locate
/// first appearances and chronological mentions without ever spoiling future chapters.
enum SpoilerFreeRecallService {
    struct ChapterInput: Sendable {
        let position: Int
        let meta: ChapterMeta
        let cachedContent: String?
    }

    static func search(
        query rawQuery: String,
        ceilingChapterIndex: Int,
        bookDescriptor: BookDescriptor,
        chapters: [ChapterInput],
        scriptMode: ChineseScriptMode = .original,
        maxHits: Int = 20,
        currentChapterVisibleText: String? = nil
    ) async -> SpoilerFreeRecallResult {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedCeiling = max(0, ceilingChapterIndex)
        guard !query.isEmpty, !chapters.isEmpty else {
            return SpoilerFreeRecallResult(
                query: query,
                ceilingChapterIndex: clampedCeiling,
                scannedChapterCount: 0,
                totalMatchedChapters: 0,
                totalOccurrences: 0,
                firstAppearance: nil,
                hits: []
            )
        }

        let eligible = chapters.filter { $0.position >= 0 && $0.position <= clampedCeiling }
            .sorted { $0.position < $1.position }

        return await Task.detached(priority: .userInitiated) {
            let txtProvider = LocalTXTProvider()
            let epubProvider = LocalEPUBProvider()
            let needle = scriptMode.convert(query)
            var hits: [SpoilerFreeRecallHit] = []
            var scanned = 0
            var matchedChapters = 0
            var totalOccurrences = 0

            for entry in eligible {
                if Task.isCancelled { break }
                let rawBody: String?
                if entry.position == clampedCeiling, let visibleText = currentChapterVisibleText {
                    let trimmedVisible = visibleText.trimmingCharacters(in: .whitespacesAndNewlines)
                    rawBody = trimmedVisible.isEmpty ? nil : visibleText
                } else if let cached = entry.cachedContent, !cached.isEmpty {
                    rawBody = cached
                } else if bookDescriptor.sourceType == .localTXT {
                    rawBody = try? await txtProvider.fetchContent(for: bookDescriptor, chapter: entry.meta)
                } else if bookDescriptor.sourceType == .localEPUB {
                    rawBody = try? await epubProvider.fetchContent(for: bookDescriptor, chapter: entry.meta)
                } else {
                    rawBody = nil
                }
                guard let rawBody, !rawBody.isEmpty else { continue }
                scanned += 1

                let text = scriptMode.convert(rawBody)
                var countInChapter = 0
                var firstRange: Range<String.Index>? = nil
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let found = text.range(of: needle, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
                    if firstRange == nil { firstRange = found }
                    countInChapter += 1
                    searchStart = found.upperBound
                }

                if countInChapter > 0, let firstRange {
                    matchedChapters += 1
                    totalOccurrences += countInChapter
                    if hits.count < maxHits {
                        let snippet = buildSnippet(in: text, around: firstRange)
                        let utf16Offset = text.utf16.distance(from: text.startIndex, to: firstRange.lowerBound)
                        hits.append(SpoilerFreeRecallHit(
                            id: "\(entry.position)-\(utf16Offset)",
                            chapterIndex: entry.position,
                            chapterTitle: scriptMode.convert(entry.meta.title),
                            occurrenceCount: countInChapter,
                            snippet: snippet,
                            charOffset: utf16Offset
                        ))
                    }
                }
            }

            return SpoilerFreeRecallResult(
                query: query,
                ceilingChapterIndex: clampedCeiling,
                scannedChapterCount: scanned,
                totalMatchedChapters: matchedChapters,
                totalOccurrences: totalOccurrences,
                firstAppearance: hits.first,
                hits: hits
            )
        }.value
    }

    private static func buildSnippet(in text: String, around range: Range<String.Index>) -> String {
        let start = text.index(range.lowerBound, offsetBy: -26, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
        let raw = String(text[start..<end])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = start > text.startIndex ? "…" : ""
        let suffix = end < text.endIndex ? "…" : ""
        return "\(prefix)\(raw)\(suffix)"
    }
}
