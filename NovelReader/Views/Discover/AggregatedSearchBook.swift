import SwiftUI

/// Aggregated search entry merging the same book (`title + author`) across multiple book sources.
struct AggregatedSearchBook: Identifiable, Sendable {
    let id: String
    let primary: SearchBookResult
    let sources: [SearchBookResult]

    var title: String { primary.title }
    var author: String { primary.author }
    var intro: String {
        sources.map(\.intro).max(by: { $0.count < $1.count }) ?? primary.intro
    }
    var coverSource: SearchBookResult? {
        sources.first {
            guard let c = $0.coverURL else { return false }
            return !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    var coverURL: String? {
        coverSource?.coverURL
    }
    var coverReferer: String? {
        coverSource?.sourceIdentifier
    }
    var latestChapter: String? {
        sources.compactMap(\.latestChapter).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }
    var sourceCount: Int { sources.count }

    static func normalizeTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .lowercased()
    }

    static func normalizeAuthor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["作者：", "作者:", "著：", "著:", "文/", "by ", "By "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Deduplicates same-book results across multiple sources and ranks by keyword relevance.
    static func aggregate(_ rawItems: [SearchBookResult], keyword: String) -> [AggregatedSearchBook] {
        var buckets: [String: [SearchBookResult]] = [:]
        var keyOrder: [String] = []

        for item in rawItems {
            let normTitle = normalizeTitle(item.title)
            guard !normTitle.isEmpty else { continue }
            let normAuthor = normalizeAuthor(item.author)
            let key = "\(normTitle)|\(normAuthor)"

            if var existing = buckets[key] {
                let duplicate = existing.contains {
                    $0.sourceIdentifier == item.sourceIdentifier && $0.bookURL == item.bookURL
                }
                if !duplicate {
                    existing.append(item)
                    buckets[key] = existing
                }
            } else {
                buckets[key] = [item]
                keyOrder.append(key)
            }
        }

        let normKeyword = normalizeTitle(keyword)

        func itemQualityScore(_ r: SearchBookResult) -> Int {
            var score = 0
            if let cover = r.coverURL, !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 4 }
            if !r.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 2 }
            if let latest = r.latestChapter, !latest.isEmpty { score += 2 }
            return score
        }

        let groups: [AggregatedSearchBook] = keyOrder.compactMap { key in
            guard let list = buckets[key], !list.isEmpty else { return nil }
            let sortedSources = list.sorted { itemQualityScore($0) > itemQualityScore($1) }
            guard let best = sortedSources.first else { return nil }
            return AggregatedSearchBook(id: key, primary: best, sources: sortedSources)
        }

        guard !normKeyword.isEmpty else {
            return groups.sorted { lhs, rhs in
                if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
                return lhs.title < rhs.title
            }
        }

        func relevanceTier(_ book: AggregatedSearchBook) -> Int {
            let t = normalizeTitle(book.title)
            let a = normalizeAuthor(book.author)
            if t == normKeyword { return 0 }
            if t.hasPrefix(normKeyword) { return 1 }
            if a == normKeyword { return 2 }
            if t.contains(normKeyword) { return 3 }
            if a.contains(normKeyword) { return 4 }
            return 5
        }

        return groups.sorted { lhs, rhs in
            let lt = relevanceTier(lhs)
            let rt = relevanceTier(rhs)
            if lt != rt { return lt < rt }
            if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
            let lc = lhs.coverURL != nil
            let rc = rhs.coverURL != nil
            if lc != rc { return lc }
            return lhs.title < rhs.title
        }
    }
}

struct AggregatedSearchRow: View {
    let group: AggregatedSearchBook
    let palette: AppSkinPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DiscoverHardcoverThumb(
                title: group.title,
                author: group.author,
                coverURL: group.coverURL,
                referer: group.coverReferer,
                badge: group.sourceCount > 1 ? "\(group.sourceCount)源" : nil,
                palette: palette,
                compact: true
            )
            .frame(width: 60, height: 84)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(group.title)
                        .font(.bookSerif(size: 16.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(group.sourceCount > 1 ? "已聚合 \(group.sourceCount) 源" : group.primary.sourceName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }

                Text(group.author.isEmpty ? "佚名" : group.author)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !group.intro.isEmpty {
                    Text(group.intro)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                        .lineSpacing(2)
                }

                if let latest = group.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18)
    }
}
