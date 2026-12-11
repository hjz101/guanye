import Foundation
import Observation

/// Lightweight value snapshot of a `LocalReaderNote` used by Daily Quote & Spaced Repetition Review.
struct DailyQuoteEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    let paragraphIndex: Int
    let quoteText: String
    let noteText: String
    let inkHex: String
    let createdAt: Date

    var displayQuote: String {
        let q = quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return q }
        return noteText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var citationText: String {
        let title = bookTitle.isEmpty ? "观页书摘" : "《\(bookTitle)》"
        let ch = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return ch.isEmpty ? title : "\(title) · \(ch)"
    }
}

/// Persisted Leitner / Ebbinghaus spaced-repetition progress for one quote.
struct QuoteReviewSchedule: Codable, Equatable, Sendable {
    var stage: Int
    var nextDueAt: Date
    var reviewCount: Int
    var lastReviewedAt: Date
}

/// Manages deterministic Daily Quote ("每日一签"), spaced-repetition quote review queue,
/// and App Group widget publishing.
@Observable
@MainActor
final class DailyQuoteReviewStore {
    static let shared = DailyQuoteReviewStore()

    /// Spaced-repetition intervals in days (stage 0 -> 1d, 1 -> 3d, 2 -> 7d, 3 -> 14d, 4+ -> 30d).
    static let intervalDays: [Int] = [1, 3, 7, 14, 30]

    private enum Keys {
        static let schedules = "journal.quoteReview.schedules.v1"
        static let dailyShuffleOffset = "journal.dailyQuote.shuffleOffset.v1"
        static let dailyShuffleDayKey = "journal.dailyQuote.shuffleDayKey.v1"
    }

    private let defaults: UserDefaults
    private(set) var schedules: [String: QuoteReviewSchedule] = [:]
    var shuffleOffset: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.schedules),
           let decoded = try? JSONDecoder().decode([String: QuoteReviewSchedule].self, from: data) {
            self.schedules = decoded
        }
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        if defaults.string(forKey: Keys.dailyShuffleDayKey) == todayKey {
            self.shuffleOffset = max(0, defaults.integer(forKey: Keys.dailyShuffleOffset))
        } else {
            self.shuffleOffset = 0
        }
    }

    static func entries(from notes: [LocalReaderNote]) -> [DailyQuoteEntry] {
        notes.compactMap { note in
            let q = note.paragraphExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            let c = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty || !c.isEmpty else { return nil }
            return DailyQuoteEntry(
                id: note.id,
                bookID: note.bookID,
                bookTitle: note.bookTitle,
                chapterIndex: note.chapterIndex,
                chapterTitle: note.chapterTitle,
                paragraphIndex: max(0, note.paragraphIndex),
                quoteText: q,
                noteText: c == q ? "" : c,
                inkHex: note.highlightColorHex.isEmpty ? HighlightInkColor.cinnabar.hex : note.highlightColorHex,
                createdAt: note.createdAt
            )
        }
    }

    /// Deterministically picks one quote for `dayKey` (shifted by `shuffleOffset` when user taps "换一签").
    func dailyQuote(
        from entries: [DailyQuoteEntry],
        dayKey: String = ReadingStatsCalculator.dayKey(for: .now),
        offset: Int? = nil
    ) -> DailyQuoteEntry? {
        guard !entries.isEmpty else { return nil }
        let sorted = entries.sorted { $0.id.uuidString < $1.id.uuidString }
        let seed = Self.stableHash(dayKey)
        let shift = max(0, offset ?? shuffleOffset)
        let idx = Int((seed &+ UInt64(shift)) % UInt64(sorted.count))
        return sorted[idx]
    }

    func shuffleDailyQuote(dayKey: String = ReadingStatsCalculator.dayKey(for: .now)) {
        shuffleOffset += 1
        defaults.set(dayKey, forKey: Keys.dailyShuffleDayKey)
        defaults.set(shuffleOffset, forKey: Keys.dailyShuffleOffset)
    }

    /// Returns up to `limit` due highlights for today's spaced-repetition session.
    func dueReviewEntries(
        from entries: [DailyQuoteEntry],
        now: Date = .now,
        limit: Int = 5
    ) -> [DailyQuoteEntry] {
        guard !entries.isEmpty, limit > 0 else { return [] }
        let due = entries.filter { entry in
            if let sched = schedules[entry.id.uuidString] {
                return sched.nextDueAt <= now
            }
            return true
        }
        let ordered = due.sorted { lhs, rhs in
            let lSched = schedules[lhs.id.uuidString]
            let rSched = schedules[rhs.id.uuidString]
            switch (lSched, rSched) {
            case (nil, .some):
                return true
            case (.some, nil):
                return false
            case (.some(let a), .some(let b)):
                return a.nextDueAt < b.nextDueAt
            case (nil, nil):
                return lhs.createdAt < rhs.createdAt
            }
        }
        return Array(ordered.prefix(limit))
    }

    @discardableResult
    func recordReview(noteID: UUID, remembered: Bool, now: Date = .now) -> QuoteReviewSchedule {
        let key = noteID.uuidString
        let current = schedules[key]
        let nextStage: Int
        if remembered {
            let baseStage = current.map { $0.stage + 1 } ?? 1
            nextStage = min(baseStage, Self.intervalDays.count - 1)
        } else {
            nextStage = 0
        }
        let days = Self.intervalDays[nextStage]
        let nextDue = Calendar.current.date(byAdding: .day, value: days, to: now)
            ?? now.addingTimeInterval(TimeInterval(days * 86_400))
        let updated = QuoteReviewSchedule(
            stage: nextStage,
            nextDueAt: nextDue,
            reviewCount: (current?.reviewCount ?? 0) + 1,
            lastReviewedAt: now
        )
        schedules[key] = updated
        persistSchedules()
        return updated
    }

    func nextIntervalLabel(for noteID: UUID) -> String {
        let currentStage = schedules[noteID.uuidString]?.stage ?? 0
        let nextStage = min(currentStage + 1, Self.intervalDays.count - 1)
        return "\(Self.intervalDays[nextStage]) 天后复习"
    }

    func publishDailyQuoteToWidget(
        from notes: [LocalReaderNote],
        isPrivacyLocked: Bool,
        dayKey: String = ReadingStatsCalculator.dayKey(for: .now)
    ) {
        if isPrivacyLocked {
            DailyQuoteWidgetStore.save(nil)
            return
        }
        let items = Self.entries(from: notes)
        guard let picked = dailyQuote(from: items, dayKey: dayKey) else {
            DailyQuoteWidgetStore.save(nil)
            return
        }
        let snapshot = WidgetDailyQuoteSnapshot(
            quoteText: String(picked.displayQuote.prefix(160)),
            noteText: String(picked.noteText.prefix(80)),
            bookID: picked.bookID.uuidString,
            bookTitle: picked.bookTitle,
            chapterIndex: picked.chapterIndex,
            chapterTitle: picked.chapterTitle,
            paragraphIndex: picked.paragraphIndex,
            inkHex: picked.inkHex,
            dayKey: dayKey
        )
        DailyQuoteWidgetStore.save(snapshot)
    }

    private func persistSchedules() {
        if let data = try? JSONEncoder().encode(schedules) {
            defaults.set(data, forKey: Keys.schedules)
        }
    }

    private static func stableHash(_ string: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }
}
