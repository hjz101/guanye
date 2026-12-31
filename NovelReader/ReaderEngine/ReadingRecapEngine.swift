import Foundation
import Observation

// MARK: - Models

struct ReadingRecapChapterSlice: Sendable, Equatable {
    let index: Int
    let title: String
    let body: String
}

struct ReadingRecapSnapshot: Codable, Sendable, Equatable {
    let bookID: UUID
    let currentChapterIndex: Int
    let daysSinceLastRead: Int
    let recentChapterTitles: [String]
    let trailingExcerpts: [String]
    let keyCharacters: [String]
    let codexHighlights: [String]
    let pendingForeshadowings: [String]
    let recentBookmarkExcerpt: String?
    var aiSummaryLines: [String]?
    let generatedAt: Date
}

// MARK: - Settings & Cache

@Observable
@MainActor
final class ReadingRecapSettingsStore {
    static let shared = ReadingRecapSettingsStore()

    nonisolated static let enabledKey = "reader.recap.enabled.v1"
    nonisolated static let thresholdDaysKey = "reader.recap.thresholdDays.v1"

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    var thresholdDays: Int {
        didSet {
            let clamped = min(max(thresholdDays, 1), 90)
            if thresholdDays != clamped {
                thresholdDays = clamped
                return
            }
            defaults.set(clamped, forKey: Self.thresholdDaysKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = true
        }
        let savedDays = defaults.integer(forKey: Self.thresholdDaysKey)
        self.thresholdDays = savedDays >= 1 ? min(savedDays, 90) : 7
    }
}

enum ReadingRecapDiskCache {
    nonisolated static func defaultCacheDirectory(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return caches.appendingPathComponent("ReadingRecap", isDirectory: true)
    }

    nonisolated static func cacheURL(
        bookID: UUID,
        currentChapterIndex: Int,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let dir = directory ?? defaultCacheDirectory(fileManager: fileManager)
        return dir.appendingPathComponent("\(bookID.uuidString)_ch\(max(0, currentChapterIndex)).json")
    }

    nonisolated static func load(
        bookID: UUID,
        currentChapterIndex: Int,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> ReadingRecapSnapshot? {
        let url = cacheURL(
            bookID: bookID,
            currentChapterIndex: currentChapterIndex,
            directory: directory,
            fileManager: fileManager
        )
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ReadingRecapSnapshot.self, from: data)
    }

    nonisolated static func save(
        _ snapshot: ReadingRecapSnapshot,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let dir = directory ?? defaultCacheDirectory(fileManager: fileManager)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = cacheURL(
            bookID: snapshot.bookID,
            currentChapterIndex: snapshot.currentChapterIndex,
            directory: dir,
            fileManager: fileManager
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Spoiler-Free Recap Engine

enum ReadingRecapEngine {
    /// Returns true only when recap is enabled, the reader is at chapter >= 2, and idle time meets `thresholdDays`.
    nonisolated static func shouldTrigger(
        lastReadAt: Date,
        currentChapterIndex: Int,
        now: Date = .now,
        isEnabled: Bool = true,
        thresholdDays: Int = 7
    ) -> Bool {
        guard isEnabled, currentChapterIndex >= 2 else { return false }
        let minSeconds = Double(max(1, thresholdDays)) * 86_400
        return now.timeIntervalSince(lastReadAt) >= minSeconds
    }

    /// Pure offline 0ms spoiler-free recap builder.
    /// Strictly filters to chapters `0..<currentChapterIndex` (never inspects current or future chapters).
    nonisolated static func buildOfflineRecap(
        bookID: UUID,
        currentChapterIndex: Int,
        lastReadAt: Date,
        now: Date = .now,
        chapters: [ReadingRecapChapterSlice],
        knownCharacters: [String] = [],
        codexEntries: [WorldbuildingEntry] = [],
        foreshadowings: [ForeshadowingClue] = [],
        bookmarks: [(chapterIndex: Int, excerpt: String)] = []
    ) -> ReadingRecapSnapshot {
        let ceiling = max(0, currentChapterIndex - 1)
        let safeChapters = chapters
            .filter { $0.index >= 0 && $0.index <= ceiling }
            .sorted { $0.index < $1.index }
        let recentThree = Array(safeChapters.suffix(3))

        let recentTitles = recentThree.map(\.title)
        let trailingExcerpts: [String] = recentThree.compactMap { slice in
            let paragraphs = slice.body
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 10 }
            guard let tail = paragraphs.last else { return nil }
            let clipped = tail.count > 90 ? String(tail.prefix(90)) + "…" : tail
            return "【\(slice.title)】\(clipped)"
        }

        // Count character frequencies strictly within the safe trailing chapters
        let combinedSafeText = recentThree.map(\.body).joined(separator: "\n")
        var rankedCharacters: [(name: String, count: Int)] = []
        for name in Set(knownCharacters) where name.count >= 2 {
            let count = countOccurrences(of: name, in: combinedSafeText)
            if count > 0 {
                rankedCharacters.append((name, count))
            }
        }
        rankedCharacters.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name < rhs.name
        }
        let topCharacters = Array(rankedCharacters.prefix(5).map(\.name))

        let codexHighlights = Array(
            codexEntries
                .filter { $0.bookID == bookID && ($0.firstSeenChapterIndex ?? 0) <= ceiling }
                .prefix(4)
                .map { "\($0.name)：\($0.summary)" }
        )

        // Strictly exclude clues recorded at or after `currentChapterIndex`
        let safePendingClues = foreshadowings
            .filter { $0.bookID == bookID && $0.status == .pending && $0.chapterIndex <= ceiling }
            .sorted { $0.chapterIndex > $1.chapterIndex }
            .prefix(3)
            .map { clue -> String in
                let desc = clue.note.isEmpty ? clue.excerpt : clue.note
                return "第\(clue.chapterIndex + 1)章 · \(String(desc.prefix(48)))"
            }

        let recentBookmark = bookmarks
            .filter { $0.chapterIndex >= 0 && $0.chapterIndex <= ceiling && !$0.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.chapterIndex > $1.chapterIndex }
            .first
            .map { String($0.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }

        let days = max(0, Int(now.timeIntervalSince(lastReadAt) / 86_400))

        return ReadingRecapSnapshot(
            bookID: bookID,
            currentChapterIndex: currentChapterIndex,
            daysSinceLastRead: days,
            recentChapterTitles: recentTitles,
            trailingExcerpts: trailingExcerpts,
            keyCharacters: topCharacters,
            codexHighlights: codexHighlights,
            pendingForeshadowings: Array(safePendingClues),
            recentBookmarkExcerpt: recentBookmark,
            aiSummaryLines: nil,
            generatedAt: now
        )
    }

    /// Generates 3 spoiler-free recap sentences via `AIReadingCompanionStore` (routed to `.fast` tier) and caches the updated snapshot.
    @MainActor
    static func refineWithAI(
        bookTitle: String,
        snapshot: ReadingRecapSnapshot,
        aiStore: AIReadingCompanionStore = .shared,
        cacheDirectory: URL? = nil
    ) async throws -> ReadingRecapSnapshot {
        let digests = AICompanionMemoryStore.shared
            .digests(for: snapshot.bookID, throughChapterIndex: max(0, snapshot.currentChapterIndex - 1))
            .suffix(2)
            .map { "[\($0.rangeLabel)] \($0.summary)" }
        let contextParts: [String] = [
            "书名：《\(bookTitle)》",
            "最近读过的章节：" + snapshot.recentChapterTitles.joined(separator: " → "),
            digests.isEmpty ? "" : "前期阶段记忆：\n" + digests.joined(separator: "\n"),
            snapshot.keyCharacters.isEmpty ? "" : "活跃人物：" + snapshot.keyCharacters.joined(separator: "、"),
            snapshot.pendingForeshadowings.isEmpty ? "" : "未收束伏笔：" + snapshot.pendingForeshadowings.joined(separator: "；"),
            "最近章节尾段摘录：\n" + snapshot.trailingExcerpts.joined(separator: "\n")
        ].filter { !$0.isEmpty }

        let systemPrompt = "你是严谨的小说无剧透阅读助手。请仅根据用户提供的已读章节片段与阶段记忆，用 3 句简洁中文概括前情提要（每句一行，不超过 45 字），严禁推测或剧透后续剧情。"
        let rawReply = try await aiStore.askWithPrompt(
            systemPrompt: systemPrompt,
            userPrompt: contextParts.joined(separator: "\n\n"),
            maxTokens: 280,
            tier: .fast,
            usageContext: AICompanionUsageContext(bookID: snapshot.bookID, bookTitle: bookTitle, taskTag: "回归前情提要")
        )

        let lines = rawReply
            .components(separatedBy: .newlines)
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"^[\d\-\*\•\.\、\s]+"#, with: "", options: .regularExpression)
            }
            .filter { !$0.isEmpty }
        let capped = Array(lines.prefix(3))

        var updated = snapshot
        updated.aiSummaryLines = capped.isEmpty ? [rawReply.trimmingCharacters(in: .whitespacesAndNewlines)] : capped
        ReadingRecapDiskCache.save(updated, directory: cacheDirectory)
        return updated
    }

    private nonisolated static func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        var count = 0
        var start = haystack.startIndex
        while start < haystack.endIndex,
              let range = haystack.range(of: needle, range: start..<haystack.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }
}
