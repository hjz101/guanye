import Foundation
import Observation

/// Records historical update events discovered by BookshelfUpdateRadar so Guanye can predict
/// each serial novel's usual update window, daily cadence, and hiatus warnings.
struct SerialUpdateEvent: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let addedChapters: Int
    let discoveredAt: Date

    init(id: UUID = UUID(), bookID: UUID, bookTitle: String, addedChapters: Int, discoveredAt: Date = .now) {
        self.id = id
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.addedChapters = addedChapters
        self.discoveredAt = discoveredAt
    }
}

struct BookCadencePrediction: Identifiable, Hashable, Sendable {
    let bookID: UUID
    let bookTitle: String
    let totalAddedLast14Days: Int
    let avgChaptersPerDay: Double
    let peakHourRangeLabel: String
    let lastUpdateAt: Date?
    let daysSinceLastUpdate: Int?

    var id: UUID { bookID }
    var isHiatus: Bool { (daysSinceLastUpdate ?? 0) >= 7 }
}

@Observable
@MainActor
final class UpdateCadenceStore {
    static let shared = UpdateCadenceStore()

    private enum Keys {
        static let events = "bookshelf.updateCadence.events.v1"
    }

    private let defaults: UserDefaults
    private(set) var events: [SerialUpdateEvent] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.events),
           let decoded = try? JSONDecoder().decode([SerialUpdateEvent].self, from: data) {
            self.events = decoded
        }
    }

    func recordUpdate(bookID: UUID, bookTitle: String, addedChapters: Int, at date: Date = .now) {
        guard addedChapters > 0 else { return }
        events.insert(
            SerialUpdateEvent(bookID: bookID, bookTitle: bookTitle, addedChapters: addedChapters, discoveredAt: date),
            at: 0
        )
        // Retain last 400 update records to keep UserDefaults compact.
        if events.count > 400 {
            events = Array(events.prefix(400))
        }
        persist()
    }

    /// Returns a 7-day update summary from oldest to today.
    func last7DaySummaries(now: Date = .now) -> [(date: Date, label: String, chapterCount: Int, bookTitles: [String])] {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

        return (0..<7).reversed().map { offset in
            let dayStart = cal.date(byAdding: .day, value: -offset, to: todayStart) ?? todayStart
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
            let dayEvents = events.filter { $0.discoveredAt >= dayStart && $0.discoveredAt < dayEnd }
            let chapters = dayEvents.reduce(0) { $0 + $1.addedChapters }
            var seen = Set<String>()
            let titles = dayEvents.compactMap { ev -> String? in
                guard !seen.contains(ev.bookTitle) else { return nil }
                seen.insert(ev.bookTitle)
                return ev.bookTitle
            }
            let weekday = cal.component(.weekday, from: dayStart)
            let label = offset == 0 ? "今" : "周\(weekdaySymbols[max(0, min(6, weekday - 1))])"
            return (dayStart, label, chapters, titles)
        }
    }

    /// Predicts cadence & likely update window for each serial book.
    func predictions(for books: [Book], now: Date = .now) -> [BookCadencePrediction] {
        let cal = Calendar.current
        let cutoff14 = cal.date(byAdding: .day, value: -14, to: now) ?? now.addingTimeInterval(-14 * 86400)

        return books
            .filter { $0.isInBookshelf && $0.isOnlineNovel }
            .map { book in
                let bookEvents = events.filter { $0.bookID == book.id }
                let recent14 = bookEvents.filter { $0.discoveredAt >= cutoff14 }
                let total14 = recent14.reduce(0) { $0 + $1.addedChapters }
                let avgPerDay = Double(total14) / 14.0

                let peakLabel: String = {
                    guard !bookEvents.isEmpty else { return "暂无规律（多查几次更即可预测）" }
                    var buckets = [Int: Int]()
                    for ev in bookEvents {
                        let hour = cal.component(.hour, from: ev.discoveredAt)
                        let slot = (hour / 2) * 2
                        buckets[slot, default: 0] += 1
                    }
                    if let bestSlot = buckets.max(by: { $0.value < $1.value })?.key {
                        let endSlot = (bestSlot + 2) % 24
                        return String(format: "常在 %02d:00–%02d:00 更新", bestSlot, endSlot)
                    }
                    return "暂无规律"
                }()

                let lastDate = bookEvents.first?.discoveredAt ?? book.lastUpdateCheckedAt
                let daysSince = lastDate.map { max(0, Int(now.timeIntervalSince($0) / 86400)) }

                return BookCadencePrediction(
                    bookID: book.id,
                    bookTitle: book.title,
                    totalAddedLast14Days: total14,
                    avgChaptersPerDay: avgPerDay,
                    peakHourRangeLabel: peakLabel,
                    lastUpdateAt: lastDate,
                    daysSinceLastUpdate: daysSince
                )
            }
            .sorted { lhs, rhs in
                if lhs.totalAddedLast14Days != rhs.totalAddedLast14Days {
                    return lhs.totalAddedLast14Days > rhs.totalAddedLast14Days
                }
                return lhs.bookTitle < rhs.bookTitle
            }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: Keys.events)
        }
    }
}
