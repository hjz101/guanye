import Foundation

/// Deterministic quality & speed ranker for concurrent book-source switching candidates.
/// Balances exact title/author match, latest chapter completeness, and response latency.
enum SourceSwitchRanker {
    struct RankedEntry: Identifiable, Sendable {
        let item: SearchBookResult
        let latencyMs: Int
        let score: Int
        let isCurrent: Bool

        var id: String { "\(item.sourceIdentifier)|\(item.bookURL)" }
    }

    static func rank(
        candidates: [(item: SearchBookResult, latencyMs: Int)],
        targetTitle: String,
        targetAuthor: String,
        currentSourceURL: String,
        currentBookURL: String,
        prioritizeAlternatives: Bool = false,
        healthRecords: [String: BookSourceHealthRecord] = [:]
    ) -> [RankedEntry] {
        let entries = candidates.map { entry -> RankedEntry in
            let isCurrent = (entry.item.sourceIdentifier == currentSourceURL && entry.item.bookURL == currentBookURL)
            let s = score(
                candidate: entry.item,
                latencyMs: entry.latencyMs,
                targetTitle: targetTitle,
                targetAuthor: targetAuthor,
                isCurrent: isCurrent,
                healthRecord: healthRecords[entry.item.sourceIdentifier]
            )
            return RankedEntry(item: entry.item, latencyMs: entry.latencyMs, score: s, isCurrent: isCurrent)
        }

        return entries.sorted { lhs, rhs in
            if prioritizeAlternatives && lhs.isCurrent != rhs.isCurrent {
                return !lhs.isCurrent
            }
            if !prioritizeAlternatives && lhs.isCurrent != rhs.isCurrent {
                return lhs.isCurrent
            }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.latencyMs != rhs.latencyMs { return lhs.latencyMs < rhs.latencyMs }
            return lhs.item.sourceName < rhs.item.sourceName
        }
    }

    static func score(
        candidate: SearchBookResult,
        latencyMs: Int,
        targetTitle: String,
        targetAuthor: String,
        isCurrent: Bool,
        healthRecord: BookSourceHealthRecord? = nil
    ) -> Int {
        var total = 0
        let normTarget = AggregatedSearchBook.normalizeTitle(targetTitle)
        let normCandidate = AggregatedSearchBook.normalizeTitle(candidate.title)
        if !normTarget.isEmpty && normCandidate == normTarget {
            total += 40
        } else if !normTarget.isEmpty && (normCandidate.contains(normTarget) || normTarget.contains(normCandidate)) {
            total += 16
        }

        let normTargetAuthor = targetAuthor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normCandAuthor = candidate.author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normTargetAuthor.isEmpty && !normCandAuthor.isEmpty && normTargetAuthor != "未知作者" {
            if normCandAuthor == normTargetAuthor {
                total += 25
            } else if normCandAuthor.contains(normTargetAuthor) || normTargetAuthor.contains(normCandAuthor) {
                total += 12
            }
        }

        if let latest = candidate.latestChapter?.trimmingCharacters(in: .whitespacesAndNewlines), !latest.isEmpty {
            total += 16
            if let chapterNum = extractChapterNumber(from: latest) {
                total += min(12, max(1, chapterNum / 100))
            }
        }

        if latencyMs <= 600 {
            total += 24
        } else if latencyMs <= 1200 {
            total += 16
        } else if latencyMs <= 2200 {
            total += 8
        }

        if let record = healthRecord {
            switch record.tier {
            case .fast: total += 10
            case .normal: total += 4
            case .slow: total -= 8
            case .failed: total -= 22
            }
        }

        if isCurrent {
            total -= 5
        }
        return total
    }

    /// Picks the strongest non-current alternative when auto-recovering from a broken chapter load.
    static func bestAutoRecoveryCandidate(in ranked: [RankedEntry]) -> RankedEntry? {
        guard let top = ranked.first(where: { !$0.isCurrent }) else { return nil }
        guard top.score >= 55 else { return nil }
        return top
    }

    static func extractChapterNumber(from title: String) -> Int? {
        let pattern = #"第?\s*(\d{1,5})\s*[章回话集节]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: title) else {
            return nil
        }
        return Int(title[range])
    }
}
