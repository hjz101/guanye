import Foundation
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

enum WidgetAppGroup {
    static let suiteName = "group.com.novelreader.app"
    static let snapshotKey = "guanye.widget.recentBooks.v1"
    static let journalStatsKey = "guanye.widget.journalStats.v1"
    static let dailyQuoteKey = "guanye.widget.dailyQuote.v1"
}

/// Daily highlight quote snapshot shared with `DailyQuoteWidget` on Home Screen & Lock Screen.
struct WidgetDailyQuoteSnapshot: Codable, Hashable, Sendable {
    let quoteText: String
    let noteText: String
    let bookID: String
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    let paragraphIndex: Int
    let inkHex: String
    let dayKey: String

    var deepLinkURL: URL? {
        guard !bookID.isEmpty else { return nil }
        return URL(string: "guanye://open?bookId=\(bookID)&chapter=\(max(0, chapterIndex))&paragraph=\(max(0, paragraphIndex))")
    }
}

enum DailyQuoteWidgetStore {
    private static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: WidgetAppGroup.suiteName) ?? .standard
    }

    static func save(
        _ quote: WidgetDailyQuoteSnapshot?,
        defaults: UserDefaults? = nil,
        reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        let store = defaults ?? sharedDefaults()
        if let quote, let data = try? JSONEncoder().encode(quote) {
            store.set(data, forKey: WidgetAppGroup.dailyQuoteKey)
        } else {
            store.removeObject(forKey: WidgetAppGroup.dailyQuoteKey)
        }
        reload()
    }

    static func load(defaults: UserDefaults? = nil) -> WidgetDailyQuoteSnapshot? {
        guard let data = (defaults ?? sharedDefaults()).data(forKey: WidgetAppGroup.dailyQuoteKey),
              let decoded = try? JSONDecoder().decode(WidgetDailyQuoteSnapshot.self, from: data) else {
            return nil
        }
        return decoded
    }
}

/// Shared reading-goal & 28-day heatmap snapshot for Lock Screen and Large Home Screen widgets.
struct WidgetJournalStatsSnapshot: Codable, Hashable, Sendable {
    let todayReadingMinutes: Int
    let dailyGoalMinutes: Int
    let streakDays: Int
    let monthTotalMinutes: Int
    /// Chronological oldest -> today (28 days) daily reading minutes for heatmap intensity rendering.
    let recent28DayMinutes: [Int]
    let updatedAt: Date

    var goalProgress: Double {
        guard dailyGoalMinutes > 0 else { return todayReadingMinutes > 0 ? 1.0 : 0.0 }
        return min(max(Double(todayReadingMinutes) / Double(dailyGoalMinutes), 0), 1)
    }

    static let empty = WidgetJournalStatsSnapshot(
        todayReadingMinutes: 0,
        dailyGoalMinutes: 30,
        streakDays: 0,
        monthTotalMinutes: 0,
        recent28DayMinutes: Array(repeating: 0, count: 28),
        updatedAt: .now
    )
}

enum ReadingJournalWidgetStore {
    private static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: WidgetAppGroup.suiteName) ?? .standard
    }

    static func save(
        _ snapshot: WidgetJournalStatsSnapshot,
        defaults: UserDefaults? = nil,
        reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        (defaults ?? sharedDefaults()).set(data, forKey: WidgetAppGroup.journalStatsKey)
        reload()
    }

    static func load(defaults: UserDefaults? = nil) -> WidgetJournalStatsSnapshot {
        guard let data = (defaults ?? sharedDefaults()).data(forKey: WidgetAppGroup.journalStatsKey),
              let decoded = try? JSONDecoder().decode(WidgetJournalStatsSnapshot.self, from: data) else {
            return .empty
        }
        return decoded
    }
}

/// Lightweight snapshot shared between the main `NovelReader` app and `NovelReaderWidgets`.
struct WidgetBookSnapshot: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let author: String
    let chapterTitle: String
    let progress: Double
    let isAudio: Bool
    let updatedAt: Date
    /// Optional small downsampled JPEG cover thumbnail (<40 KB) so WidgetKit renders without disk path headaches.
    let coverJPEGData: Data?
}

enum ReadingWidgetSnapshotStore {
    private static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: WidgetAppGroup.suiteName) ?? .standard
    }

    static func save(
        _ books: [WidgetBookSnapshot],
        defaults: UserDefaults? = nil,
        reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        let limited = Array(books.prefix(3))
        guard let data = try? JSONEncoder().encode(limited) else { return }
        (defaults ?? sharedDefaults()).set(data, forKey: WidgetAppGroup.snapshotKey)
        reload()
    }

    static func load(defaults: UserDefaults? = nil) -> [WidgetBookSnapshot] {
        guard let data = (defaults ?? sharedDefaults()).data(forKey: WidgetAppGroup.snapshotKey),
              let decoded = try? JSONDecoder().decode([WidgetBookSnapshot].self, from: data) else {
            return []
        }
        return decoded
    }
}

#if canImport(ActivityKit)
struct AudiobookActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var chapterTitle: String
        var isPlaying: Bool
        var progress: Double
        var sleepTimerLabel: String
    }

    var bookID: String
    var bookTitle: String
    var author: String
}

/// Manages Live Activity lifecycle for audiobook & TTS listening sessions in the Dynamic Island & Lock Screen.
@MainActor
enum AudiobookLiveActivityController {
    static func startOrUpdate(
        bookID: String,
        bookTitle: String,
        author: String,
        chapterTitle: String,
        isPlaying: Bool,
        progress: Double,
        sleepTimerLabel: String
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let clampedProgress = min(max(progress, 0), 1)
        let state = AudiobookActivityAttributes.ContentState(
            chapterTitle: chapterTitle.isEmpty ? "正在收听" : chapterTitle,
            isPlaying: isPlaying,
            progress: clampedProgress,
            sleepTimerLabel: sleepTimerLabel
        )

        Task {
            let activities = Activity<AudiobookActivityAttributes>.activities
            if let existing = activities.first, existing.attributes.bookID == bookID {
                await existing.update(ActivityContent(state: state, staleDate: nil))
                return
            }
            for old in activities {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            let attrs = AudiobookActivityAttributes(
                bookID: bookID,
                bookTitle: bookTitle,
                author: author
            )
            _ = try? Activity<AudiobookActivityAttributes>.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        }
    }

    static func endAll() {
        Task {
            for activity in Activity<AudiobookActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
#endif
