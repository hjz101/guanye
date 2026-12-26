import Foundation
import Observation
import SwiftData

/// Pure value-type snapshot of a bookshelf book used to compute local taste weights.
struct TasteBookSample: Sendable, Hashable {
    let title: String
    let intro: String
    let tags: [String]
    let wordCountWan: Double?
    let readingStatus: BookReadingStatus
    let starRating: Int
    let readChapters: Int
    let readingMinutes: Double

    init(
        title: String,
        intro: String = "",
        tags: [String] = [],
        wordCountWan: Double? = nil,
        readingStatus: BookReadingStatus = .reading,
        starRating: Int = 0,
        readChapters: Int = 0,
        readingMinutes: Double = 0
    ) {
        self.title = title
        self.intro = intro
        self.tags = tags
        self.wordCountWan = wordCountWan
        self.readingStatus = readingStatus
        self.starRating = starRating
        self.readChapters = readChapters
        self.readingMinutes = readingMinutes
    }
}

struct TasteProfileConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = true
    var blockedKeywords: [String] = []
    /// 0 means no minimum word count limit; otherwise unit is "万字" (10,000 CJK chars).
    var minimumWordCountWan: Int = 0
}

enum TasteMatchVerdict: Equatable, Sendable {
    case blocked(reason: String)
    case matched(score: Double)
    case neutral

    var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    var isMatched: Bool {
        if case .matched = self { return true }
        return false
    }
}

/// 100% on-device taste profile & minefield filter engine.
enum TasteProfileEngine {
    nonisolated static let knownGenreKeywords: [String] = [
        "仙侠", "玄幻", "奇幻", "武侠", "都市", "历史", "科幻", "悬疑", "推理",
        "轻小说", "克苏鲁", "种田", "无限流", "群像", "古言", "现言", "游戏",
        "电竞", "军事", "末世", "赛博", "宫斗", "权谋", "修真", "诡异", "灵异",
        "美食", "日常", "治愈", "迪化", "幕后", "诸天"
    ]

    nonisolated static let suggestedBlockKeywords: [String] = [
        "后宫", "无脑", "系统", "圣母", "虐主", "退婚", "种马", "龙傲天", "绿帽"
    ]

    nonisolated static func extractTags(from rawKind: String?, intro: String, title: String) -> [String] {
        var tags: [String] = []
        var seen: Set<String> = []

        if let rawKind, !rawKind.isEmpty {
            let parts = rawKind
                .components(separatedBy: CharacterSet(charactersIn: ",，、/|· \t\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 2 && $0.count <= 10 }
            for p in parts where seen.insert(p).inserted {
                tags.append(p)
            }
        }

        let haystack = "\(title) \(intro)"
        for genre in knownGenreKeywords where haystack.contains(genre) {
            if seen.insert(genre).inserted {
                tags.append(genre)
            }
        }
        return tags
    }

    private nonisolated static let wordCountRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "([0-9]+(?:\\.[0-9]+)?)\\s*(万|w|W|千|k|K)?"
    )

    /// Parses strings like "120万字", "85.5万", "300000字" into units of 10,000 characters ("万字").
    nonisolated static func parseWordCountWan(from raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let regex = wordCountRegex,
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.numberOfRanges > 1,
              let numRange = Range(match.range(at: 1), in: trimmed),
              let value = Double(trimmed[numRange]) else {
            return nil
        }

        if match.numberOfRanges > 2, let unitRange = Range(match.range(at: 2), in: trimmed) {
            let unit = trimmed[unitRange].lowercased()
            if unit == "万" || unit == "w" {
                return value
            } else if unit == "千" || unit == "k" {
                return value / 10.0
            }
        }

        // Plain character count (e.g. "250000字" -> 25万字)
        return value >= 1000 ? value / 10_000.0 : value
    }

    nonisolated static func computeTagWeights(from samples: [TasteBookSample]) -> [String: Double] {
        guard !samples.isEmpty else { return [:] }
        var weights: [String: Double] = [:]

        for sample in samples {
            var delta: Double = 0
            switch sample.readingStatus {
            case .masterpiece: delta += 3.0
            case .finished: delta += 2.0
            case .dropped: delta -= 3.0
            case .reading, .fattening: delta += 0.5
            case .wantToRead: delta += 0.25
            }

            if sample.starRating >= 4 {
                delta += 2.0
            } else if sample.starRating == 1 {
                delta -= 1.5
            }

            // Reward genuine deep-reading engagement (chapters read / minutes spent) when not dropped.
            if sample.readingStatus != .dropped {
                if sample.readChapters >= 200 || sample.readingMinutes >= 300 {
                    delta += 2.5
                } else if sample.readChapters >= 80 || sample.readingMinutes >= 120 {
                    delta += 1.5
                } else if sample.readChapters >= 20 || sample.readingMinutes >= 30 {
                    delta += 0.6
                }
            }

            guard delta != 0 else { continue }
            let tags = sample.tags.isEmpty
                ? extractTags(from: nil, intro: sample.intro, title: sample.title)
                : sample.tags
            for tag in tags {
                weights[tag, default: 0] += delta
            }
        }
        return weights
    }

    nonisolated static func evaluate(
        title: String,
        intro: String,
        kind: String?,
        wordCount: String?,
        tagWeights: [String: Double],
        config: TasteProfileConfig
    ) -> TasteMatchVerdict {
        guard config.isEnabled else { return .neutral }

        let haystack = "\(title) \(kind ?? "") \(intro)".lowercased()
        for rawKeyword in config.blockedKeywords {
            let kw = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !kw.isEmpty else { continue }
            if haystack.contains(kw.lowercased()) {
                return .blocked(reason: "雷区词：\(kw)")
            }
        }

        if config.minimumWordCountWan > 0,
           let parsedWan = parseWordCountWan(from: wordCount),
           parsedWan < Double(config.minimumWordCountWan) {
            return .blocked(reason: "字数不足 \(config.minimumWordCountWan) 万")
        }

        guard !tagWeights.isEmpty else { return .neutral }
        let tags = extractTags(from: kind, intro: intro, title: title)
        let score = tags.reduce(0.0) { $0 + (tagWeights[$1] ?? 0) }
        if score >= 2.0 {
            return .matched(score: score)
        }
        return .neutral
    }
}

@Observable
@MainActor
final class TasteProfileStore {
    static let shared = TasteProfileStore()

    private let defaults: UserDefaults
    private let configKey: String
    private var lastRebuiltAt: Date?

    var config: TasteProfileConfig {
        didSet { persist() }
    }

    private(set) var tagWeights: [String: Double] = [:]
    private(set) var preferredWordCountRangeHint: String?

    init(
        defaults: UserDefaults = .standard,
        configKey: String = "discover.tasteProfile.config.v1"
    ) {
        self.defaults = defaults
        self.configKey = configKey
        if let data = defaults.data(forKey: configKey),
           let decoded = try? JSONDecoder().decode(TasteProfileConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = TasteProfileConfig()
        }
    }

    var topPreferredTags: [(tag: String, weight: Double)] {
        tagWeights
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(8)
            .map { (tag: $0.key, weight: $0.value) }
    }

    var topAvoidedTags: [(tag: String, weight: Double)] {
        tagWeights
            .filter { $0.value < 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value < rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(5)
            .map { (tag: $0.key, weight: $0.value) }
    }

    static func effectiveReadChapters(for book: Book, readingMinutes: Double) -> Int {
        let hasReadingProgress = book.currentChapterIndex > 0
            || book.currentCharOffset > 0
            || book.lastFinishedChapterIndex != nil
            || readingMinutes > 0
            || book.readingStatus == .finished
            || book.readingStatus == .masterpiece
        return hasReadingProgress ? max(1, book.currentChapterIndex + 1) : 0
    }

    func rebuild(
        from books: [Book],
        sessions: [ReadingSession] = [],
        reviewStore: BookReviewMetaStore = .shared
    ) {
        let shelfBooks = books.filter(\.isInBookshelf)
        guard !shelfBooks.isEmpty else {
            tagWeights = [:]
            preferredWordCountRangeHint = nil
            lastRebuiltAt = Date()
            return
        }

        var minutesByBook: [UUID: Double] = [:]
        for session in sessions {
            minutesByBook[session.bookID, default: 0] += Double(max(0, session.durationSeconds)) / 60.0
        }

        let samples: [TasteBookSample] = shelfBooks.map { book in
            let meta = reviewStore.meta(for: book.id)
            let tags = TasteProfileEngine.extractTags(
                from: book.shelfGroup,
                intro: book.intro,
                title: book.title
            )
            let readMins = minutesByBook[book.id] ?? 0
            return TasteBookSample(
                title: book.title,
                intro: book.intro,
                tags: tags,
                wordCountWan: book.totalChapters > 0 ? Double(book.totalChapters) * 0.3 : nil,
                readingStatus: book.readingStatus,
                starRating: meta.starRating,
                readChapters: Self.effectiveReadChapters(for: book, readingMinutes: readMins),
                readingMinutes: readMins
            )
        }
        rebuild(fromSamples: samples)
    }

    /// Rebuilds taste weights from persisted SwiftData books & reading sessions so Discover
    /// and AI Companion recommendations automatically learn from real reading depth.
    func rebuildIfNeeded(modelContext: ModelContext, force: Bool = false) {
        if !force, let updated = lastRebuiltAt, Date().timeIntervalSince(updated) < 120 {
            return
        }
        let books = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let sessions = (try? modelContext.fetch(FetchDescriptor<ReadingSession>())) ?? []
        rebuild(from: books, sessions: sessions)
    }

    func rebuild(fromSamples samples: [TasteBookSample]) {
        lastRebuiltAt = Date()
        let nextWeights = TasteProfileEngine.computeTagWeights(from: samples)
        let likedWordCounts = samples
            .filter { $0.readingStatus == .masterpiece || $0.readingStatus == .finished || $0.starRating >= 4 }
            .compactMap(\.wordCountWan)
        let nextHint: String?
        if !likedWordCounts.isEmpty {
            let avg = likedWordCounts.reduce(0, +) / Double(likedWordCounts.count)
            if avg >= 150 {
                nextHint = "偏爱大长篇（均约 \(Int(avg.rounded())) 万字）"
            } else if avg >= 50 {
                nextHint = "偏爱中长篇（均约 \(Int(avg.rounded())) 万字）"
            } else {
                nextHint = "偏爱精悍短中篇（均约 \(max(10, Int(avg.rounded()))) 万字）"
            }
        } else {
            nextHint = nil
        }
        if tagWeights != nextWeights {
            tagWeights = nextWeights
        }
        if preferredWordCountRangeHint != nextHint {
            preferredWordCountRangeHint = nextHint
        }
    }

    func addBlockedKeyword(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !config.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return
        }
        config.blockedKeywords.append(trimmed)
    }

    func removeBlockedKeyword(_ keyword: String) {
        config.blockedKeywords.removeAll { $0 == keyword }
    }

    func evaluate(_ result: SearchBookResult) -> TasteMatchVerdict {
        TasteProfileEngine.evaluate(
            title: result.title,
            intro: result.intro,
            kind: result.kind,
            wordCount: result.wordCount,
            tagWeights: tagWeights,
            config: config
        )
    }

    func evaluate(_ group: AggregatedSearchBook) -> TasteMatchVerdict {
        TasteProfileEngine.evaluate(
            title: group.title,
            intro: group.intro,
            kind: group.primary.kind,
            wordCount: group.primary.wordCount,
            tagWeights: tagWeights,
            config: config
        )
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: configKey)
        }
    }
}
