import Foundation
import Observation

enum ReadingActivityKind: String, Codable, Sendable, CaseIterable { case reading, listening }

struct DailyReadingGoal: Codable, Equatable, Sendable {
    let dayKey: String
    let readingSeconds: Int?
    let listeningSeconds: Int?
}

/// A separate local file deliberately excluded from WebDAV. The stored date keys
/// are historical facts; loading never reinterprets them in a new time zone.
@Observable @MainActor final class ReadingGoalStore {
    static let shared: ReadingGoalStore = {
        #if DEBUG
        if FeatureUITestFixture.enabled {
            return ReadingGoalStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("ui-goals-" + UUID().uuidString + ".json"))
        }
        #endif
        return ReadingGoalStore()
    }()
    private(set) var history: [DailyReadingGoal] = []
    private(set) var loadError: String?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("Guanye/reading-goals.json")) {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                history = try JSONDecoder().decode([DailyReadingGoal].self, from: Data(contentsOf: url)).sorted { $0.dayKey < $1.dayKey }
            } catch { loadError = "目标历史暂时无法读取：" + error.localizedDescription }
        }
    }

    func goal(on dayKey: String) -> DailyReadingGoal? { history.last { $0.dayKey <= dayKey } }

    func save(readingMinutes: Int?, listeningMinutes: Int?, dayKey: String = ReadingStatsCalculator.dayKey(for: .now)) throws {
        if let loadError { throw BookProviderError.parseError(loadError) }
        for minutes in [readingMinutes, listeningMinutes].compactMap({ $0 }) {
            guard (5...240).contains(minutes), minutes.isMultiple(of: 5) else {
                throw BookProviderError.parseError("每日目标须为 5～240 分钟，按 5 分钟调整")
            }
        }
        guard dayKey.count == 10, dayKey == String(dayKey.prefix(10)), dayKey.utf8.allSatisfy({ (48...57).contains($0) || $0 == 45 }) else {
            throw BookProviderError.parseError("目标日期无效")
        }
        var candidate = history.filter { $0.dayKey != dayKey }
        candidate.append(DailyReadingGoal(dayKey: dayKey, readingSeconds: readingMinutes.map { $0 * 60 }, listeningSeconds: listeningMinutes.map { $0 * 60 }))
        candidate.sort { $0.dayKey < $1.dayKey }
        let data = try JSONEncoder().encode(candidate)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        history = candidate
    }
}

enum ReadingGoalStatus: Equatable, Sendable {
    case notConfigured, disabled, future, incomplete, achieved
    var label: String {
        switch self {
        case .notConfigured: "未设置目标"
        case .disabled: "目标已关闭"
        case .future: "未来日期"
        case .incomplete: "尚未达标"
        case .achieved: "已达标"
        }
    }
}

struct ReadingGoalDay: Identifiable, Sendable {
    var id: String { dayKey }
    let dayKey: String
    let readingSeconds: Int
    let listeningSeconds: Int
    let unknownSeconds: Int
    let bookTitles: [String]
    let readingStatus: ReadingGoalStatus
    let listeningStatus: ReadingGoalStatus
}

enum ReadingGoalCalculator {
    static func day(_ key: String, sessions: [ReadingSessionSnapshot], goal: DailyReadingGoal?, today: String) -> ReadingGoalDay {
        var reading = 0, listening = 0, unknown = 0
        var titles = Set<String>()
        for session in sessions where session.dayKey == key {
            let seconds = max(0, session.durationSeconds)
            switch session.activityKind {
            case .reading: reading += seconds
            case .listening: listening += seconds
            case nil: unknown += seconds
            }
            if seconds > 0 { titles.insert(session.bookTitle) }
        }
        func status(_ seconds: Int, _ target: Int?) -> ReadingGoalStatus {
            if key > today { return .future }
            if goal == nil { return .notConfigured }
            guard let target else { return .disabled }
            return seconds >= target ? .achieved : .incomplete
        }
        return ReadingGoalDay(dayKey: key, readingSeconds: reading, listeningSeconds: listening, unknownSeconds: unknown,
            bookTitles: titles.sorted(), readingStatus: status(reading, goal?.readingSeconds), listeningStatus: status(listening, goal?.listeningSeconds))
    }

    static func dayKeys(year: Int, month: Int, calendar: Calendar = .current) -> [String] {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: date) else { return [] }
        return days.map { String(format: "%04d-%02d-%02d", year, month, $0) }
    }
}
