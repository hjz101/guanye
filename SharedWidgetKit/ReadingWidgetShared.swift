import Foundation
import WidgetKit
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

enum WidgetAppGroup {
    static let suiteName = "group.com.novelreader.app"
    static let snapshotKey = "guanye.widget.recentBooks.v1"
    static let journalStatsKey = "guanye.widget.journalStats.v1"
    static let dailyQuoteKey = "guanye.widget.dailyQuote.v1"
    static let themePaletteKey = "guanye.widget.themePalette.v1"

    /// Resolves the active App Group `UserDefaults` across both canonical (`group.com.novelreader.app`)
    /// and re-signed wildcard/custom host bundle IDs (`group.<hostBundleID>`).
    static func sharedDefaults(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> UserDefaults {
        let fm = FileManager.default
        var candidates = [suiteName]
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            let parts = bundleIdentifier.split(separator: ".")
            let lastPart = parts.last?.lowercased() ?? ""
            let isExtensionTarget = lastPart.contains("widget") || lastPart.contains("extension") || lastPart.contains("share")
            let hostID = (isExtensionTarget && parts.count > 1)
                ? parts.dropLast().joined(separator: ".")
                : bundleIdentifier
            let derived = "group.\(hostID)"
            if !candidates.contains(derived) {
                candidates.append(derived)
            }
        }
        for groupID in candidates {
            if fm.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil,
               let store = UserDefaults(suiteName: groupID) {
                return store
            }
        }
        return UserDefaults(suiteName: suiteName) ?? .standard
    }
}

/// Active app theme colors mirrored into App Group so Home Screen & Lock Screen widgets
/// match the user's chosen theme pack automatically.
struct WidgetThemePaletteSnapshot: Codable, Hashable, Sendable {
    let lightCanvasHex: String
    let darkCanvasHex: String
    let lightInkPrimaryHex: String
    let darkInkPrimaryHex: String
    let lightInkMutedHex: String
    let darkInkMutedHex: String
    let lightAccentHex: String
    let darkAccentHex: String

    static let fallback = WidgetThemePaletteSnapshot(
        lightCanvasHex: "#F6F1E6",
        darkCanvasHex: "#1C1A17",
        lightInkPrimaryHex: "#2E241A",
        darkInkPrimaryHex: "#F0E8DB",
        lightInkMutedHex: "#806E59",
        darkInkMutedHex: "#A6998A",
        lightAccentHex: "#B83D2B",
        darkAccentHex: "#D9704D"
    )
}

enum WidgetHexColorParser {
    static func rgb(from raw: String) -> (r: Double, g: Double, b: Double)? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    #if canImport(SwiftUI)
    static func color(from raw: String, fallback: Color) -> Color {
        guard let rgb = rgb(from: raw) else { return fallback }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
    #endif
}

#if canImport(SwiftUI)
struct WidgetResolvedPalette {
    let canvasBg: Color
    let inkPrimary: Color
    let inkMuted: Color
    let accent: Color

    static func current(for colorScheme: ColorScheme) -> WidgetResolvedPalette {
        let t = WidgetThemePaletteStore.load()
        let isDark = (colorScheme == .dark)
        return WidgetResolvedPalette(
            canvasBg: isDark
                ? WidgetHexColorParser.color(from: t.darkCanvasHex, fallback: Color(red: 0.11, green: 0.10, blue: 0.09))
                : WidgetHexColorParser.color(from: t.lightCanvasHex, fallback: Color(red: 0.965, green: 0.945, blue: 0.90)),
            inkPrimary: isDark
                ? WidgetHexColorParser.color(from: t.darkInkPrimaryHex, fallback: Color(red: 0.94, green: 0.91, blue: 0.86))
                : WidgetHexColorParser.color(from: t.lightInkPrimaryHex, fallback: Color(red: 0.18, green: 0.14, blue: 0.10)),
            inkMuted: isDark
                ? WidgetHexColorParser.color(from: t.darkInkMutedHex, fallback: Color(red: 0.65, green: 0.60, blue: 0.54))
                : WidgetHexColorParser.color(from: t.lightInkMutedHex, fallback: Color(red: 0.50, green: 0.43, blue: 0.35)),
            accent: isDark
                ? WidgetHexColorParser.color(from: t.darkAccentHex, fallback: Color(red: 0.85, green: 0.44, blue: 0.30))
                : WidgetHexColorParser.color(from: t.lightAccentHex, fallback: Color(red: 0.72, green: 0.24, blue: 0.17))
        )
    }
}
#endif

enum WidgetThemePaletteStore {
    private static func sharedDefaults() -> UserDefaults {
        WidgetAppGroup.sharedDefaults()
    }

    @discardableResult
    static func save(
        _ palette: WidgetThemePaletteSnapshot,
        defaults: UserDefaults? = nil,
        reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) -> Bool {
        let store = defaults ?? sharedDefaults()
        if load(defaults: store) == palette { return false }
        guard let data = try? JSONEncoder().encode(palette) else { return false }
        store.set(data, forKey: WidgetAppGroup.themePaletteKey)
        reload()
        return true
    }

    static func load(defaults: UserDefaults? = nil) -> WidgetThemePaletteSnapshot {
        guard let data = (defaults ?? sharedDefaults()).data(forKey: WidgetAppGroup.themePaletteKey),
              let decoded = try? JSONDecoder().decode(WidgetThemePaletteSnapshot.self, from: data) else {
            return .fallback
        }
        return decoded
    }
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
        WidgetAppGroup.sharedDefaults()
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
        WidgetAppGroup.sharedDefaults()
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
        WidgetAppGroup.sharedDefaults()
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
            if let existing = activities.first,
               existing.attributes.bookID == bookID,
               existing.attributes.bookTitle == bookTitle,
               existing.attributes.author == author {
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
