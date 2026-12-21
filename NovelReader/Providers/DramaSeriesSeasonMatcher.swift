import Foundation

/// Parsed title components for multi-season short dramas and serial video works.
struct ParsedDramaTitle: Sendable, Equatable {
    let originalTitle: String
    let baseTitle: String
    let normalizedBaseKey: String
    let seasonNumber: Int?
    let extraTag: String?

    var hasExplicitSeasonSuffix: Bool {
        seasonNumber != nil || extraTag != nil
    }

    var shortSeasonLabel: String {
        if let n = seasonNumber { return "第\(n)季" }
        if let extra = extraTag, !extra.isEmpty { return extra }
        return "第1季"
    }
}

/// A single season entry displayed in `BookDetailView`'s series switcher strip.
struct DramaSeasonItem: Identifiable, Sendable, Equatable {
    let id: String
    let result: SearchBookResult
    let parsed: ParsedDramaTitle
    let isCurrent: Bool

    var displayLabel: String {
        if let n = parsed.seasonNumber { return "第\(n)季" }
        if let extra = parsed.extraTag, !extra.isEmpty { return extra }
        return "第1季"
    }
}

/// Pure, deterministic title parser & season matcher for multi-season short dramas
/// (e.g. `国师定大明第三季`, `蛮荒假千金:执掌部落(第二季)`, `临夏的陆凛第一季AI短剧`, `某某短剧2`).
enum DramaSeriesSeasonMatcher {
    private static let trailingNoiseRegex = try? NSRegularExpression(
        pattern: #"(?:[\s·\-_:：]*[\(\（\[【]?(?:AI短剧|AI漫剧|短剧版?|完整版|全集|高清版?|未删减版?|国语|竖屏版?|横屏版?|4K|HD)[\)\）\]】]?)+$"#,
        options: [.caseInsensitive]
    )

    private static let chineseOrArabicSeasonRegex = try? NSRegularExpression(
        pattern: #"[\s·\-_:：]*[\(\（\[【]?\s*第\s*([零一二两三四五六七八九十百\d]+)\s*[季部辑篇]\s*[\)\）\]】]?$"#,
        options: [.caseInsensitive]
    )

    private static let trailingNumberSeasonRegex = try? NSRegularExpression(
        pattern: #"(?:[\s·\-_:：]+|[\(\（\[【]\s*)(\d{1,2})\s*[\)\）\]】]?$"#,
        options: []
    )

    private static let trailingDirectDigitRegex = try? NSRegularExpression(
        pattern: #"([^\d\s])([2-9])$"#,
        options: []
    )

    private static let trailingRomanRegex = try? NSRegularExpression(
        pattern: #"[\s·\-_:：]*[\(\（]?\s*(II|III|IV|V|VI|Ⅱ|Ⅲ|Ⅳ|Ⅴ|Ⅵ)\s*[\)\）]?$"#,
        options: [.caseInsensitive]
    )

    private static let trailingPartRegex = try? NSRegularExpression(
        pattern: #"[\s·\-_:：]*[\(\（\[【]?\s*(上部|下部|上篇|下篇|续集|续篇|番外篇?|前传|特别篇|大结局)\s*[\)\）\]】]?$"#,
        options: []
    )

    static func parse(_ rawTitle: String) -> ParsedDramaTitle {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedDramaTitle(originalTitle: rawTitle, baseTitle: "", normalizedBaseKey: "", seasonNumber: nil, extraTag: nil)
        }

        // Strip trailing format noise like `AI短剧` / `全集` before looking for season suffixes
        var working = stripTrailingNoise(trimmed)
        var seasonNumber: Int?
        var extraTag: String?

        // 1. `第一季` / `第2季` / `(第二季)` / `第3部`
        if let regex = chineseOrArabicSeasonRegex,
           let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let fullRange = Range(match.range, in: working),
           let numRange = Range(match.range(at: 1), in: working),
           let parsedNum = parseSeasonNumber(String(working[numRange])) {
            let candidateBase = String(working[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidateBase.count >= 2 {
                working = candidateBase
                seasonNumber = parsedNum
            }
        }

        // 2. `上部` / `下部` / `续集` / `番外` / `前传`
        if seasonNumber == nil,
           let regex = trailingPartRegex,
           let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let fullRange = Range(match.range, in: working),
           let tagRange = Range(match.range(at: 1), in: working) {
            let candidateBase = String(working[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidateBase.count >= 2 {
                let tag = String(working[tagRange])
                working = candidateBase
                switch tag {
                case "上部", "上篇": seasonNumber = 1
                case "下部", "下篇", "续集", "续篇": seasonNumber = 2
                default: extraTag = tag
                }
            }
        }

        // 3. Roman numerals `Ⅱ` / `Ⅲ` / `II` / `III`
        if seasonNumber == nil && extraTag == nil,
           let regex = trailingRomanRegex,
           let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let fullRange = Range(match.range, in: working),
           let romanRange = Range(match.range(at: 1), in: working),
           let parsedNum = parseRomanNumeral(String(working[romanRange])) {
            let candidateBase = String(working[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidateBase.count >= 2 {
                working = candidateBase
                seasonNumber = parsedNum
            }
        }

        // 4. Separated trailing number ` 2` / `(2)` / `（3）`
        if seasonNumber == nil && extraTag == nil,
           let regex = trailingNumberSeasonRegex,
           let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let fullRange = Range(match.range, in: working),
           let numRange = Range(match.range(at: 1), in: working),
           let parsedNum = Int(working[numRange]), (1...20).contains(parsedNum) {
            let candidateBase = String(working[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidateBase.count >= 2 {
                working = candidateBase
                seasonNumber = parsedNum
            }
        }

        // 5. Directly attached trailing digit `短剧名2` / `短剧名3` (exclude `3D` etc. since regex checks end-of-string)
        if seasonNumber == nil && extraTag == nil,
           let regex = trailingDirectDigitRegex,
           let match = regex.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let numRange = Range(match.range(at: 2), in: working),
           let parsedNum = Int(working[numRange]) {
            let candidateBase = String(working[..<numRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidateBase.count >= 2 {
                working = candidateBase
                seasonNumber = parsedNum
            }
        }

        let cleanBase = stripTrailingNoise(working)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n·-_—:：()（）[]【】"))
        let finalBase = cleanBase.isEmpty ? trimmed : cleanBase
        return ParsedDramaTitle(
            originalTitle: trimmed,
            baseTitle: finalBase,
            normalizedBaseKey: normalizeKey(finalBase),
            seasonNumber: seasonNumber,
            extraTag: extraTag
        )
    }

    /// Extracts and orders all seasons belonging to the same series as `current`.
    /// Returns an empty array when fewer than 2 distinct seasons/entries exist.
    static func extractRelatedSeasons(
        for current: SearchBookResult,
        from candidates: [SearchBookResult]
    ) -> [DramaSeasonItem] {
        let currentParsed = parse(current.title)
        guard currentParsed.normalizedBaseKey.count >= 2 else { return [] }

        var all = [current]
        all.append(contentsOf: candidates)

        // Match by normalized base title, preferring same source and deduplicating identical bookURL or season slot.
        struct BucketEntry {
            let result: SearchBookResult
            let parsed: ParsedDramaTitle
            let isCurrent: Bool
        }
        var seenURLs = Set<String>()
        var buckets: [String: BucketEntry] = [:]

        for item in all {
            let isCurrent = (item.sourceIdentifier == current.sourceIdentifier && item.bookURL == current.bookURL)
                || item.id == current.id
            let urlKey = "\(item.sourceIdentifier)|\(item.bookURL)"
            if !isCurrent && !seenURLs.insert(urlKey).inserted { continue }
            if isCurrent { seenURLs.insert(urlKey) }

            let parsed = parse(item.title)
            guard parsed.normalizedBaseKey == currentParsed.normalizedBaseKey else { continue }

            let slotKey: String = {
                if let n = parsed.seasonNumber { return "S:\(n)" }
                if let extra = parsed.extraTag { return "E:\(extra)" }
                return "S:0"
            }()

            if let existing = buckets[slotKey] {
                if isCurrent {
                    buckets[slotKey] = BucketEntry(result: item, parsed: parsed, isCurrent: true)
                } else if !existing.isCurrent,
                          existing.result.sourceIdentifier != current.sourceIdentifier,
                          item.sourceIdentifier == current.sourceIdentifier {
                    buckets[slotKey] = BucketEntry(result: item, parsed: parsed, isCurrent: false)
                }
            } else {
                buckets[slotKey] = BucketEntry(result: item, parsed: parsed, isCurrent: isCurrent)
            }
        }

        // Collapse duplicate "base title without season number" + explicit "第1季" only if same URL;
        // otherwise keep both so user can see e.g. `原版/第1季`, `第2季`, `第3季`.
        guard buckets.count >= 2 else { return [] }

        let sorted = buckets.values.sorted { lhs, rhs in
            let lOrder = sortRank(lhs.parsed)
            let rOrder = sortRank(rhs.parsed)
            if lOrder != rOrder { return lOrder < rOrder }
            return lhs.result.title.localizedStandardCompare(rhs.result.title) == .orderedAscending
        }

        return sorted.map { entry in
            DramaSeasonItem(
                id: "\(entry.result.sourceIdentifier)|\(entry.result.bookURL)",
                result: entry.result,
                parsed: entry.parsed,
                isCurrent: entry.isCurrent
            )
        }
    }

    private static func sortRank(_ parsed: ParsedDramaTitle) -> Int {
        if let n = parsed.seasonNumber { return n * 10 }
        if parsed.extraTag != nil { return 900 }
        return 5 // Unnumbered base season sorts right before or as Season 1
    }

    private static func stripTrailingNoise(_ text: String) -> String {
        guard let regex = trailingNoiseRegex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeKey(_ text: String) -> String {
        let folded = text.lowercased()
        let allowed = CharacterSet.alphanumerics
        return String(folded.unicodeScalars.filter { allowed.contains($0) })
    }

    private static func parseSeasonNumber(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(trimmed), (1...99).contains(n) { return n }
        let digits: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        var total = 0
        var current = 0
        var recognized = false
        for ch in trimmed {
            if let d = digits[ch] {
                current = d
                recognized = true
            } else if ch == "十" {
                total += (current == 0 ? 1 : current) * 10
                current = 0
                recognized = true
            } else if ch == "百" {
                total += (current == 0 ? 1 : current) * 100
                current = 0
                recognized = true
            } else {
                return nil
            }
        }
        total += current
        return recognized && (1...99).contains(total) ? total : nil
    }

    private static func parseRomanNumeral(_ raw: String) -> Int? {
        switch raw.uppercased() {
        case "II", "Ⅱ": return 2
        case "III", "Ⅲ": return 3
        case "IV", "Ⅳ": return 4
        case "V", "Ⅴ": return 5
        case "VI", "Ⅵ": return 6
        default: return nil
        }
    }
}
