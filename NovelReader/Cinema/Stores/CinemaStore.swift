import Foundation
import Observation

struct CinemaDailyWatchPoint: Identifiable, Sendable {
    let dayKey: String
    let shortLabel: String
    let minutes: Int
    var id: String { dayKey }
}

struct CinemaTitleWatchRank: Identifiable, Sendable {
    let itemID: String
    let title: String
    let coverURL: String?
    let minutes: Int
    var id: String { itemID }
}

struct CinemaHeatmapDay: Identifiable, Sendable {
    let dayKey: String
    let minutes: Int
    let level: Int // 0...4
    var id: String { dayKey }
}

/// Centralized, isolated state & JSON persistence store for the Cinema workspace:
/// - ForwardWidget / Rex JS plugins
/// - Cinema shelf (favorites & continue-watching progress)
/// - Watch journal sessions & analytics
/// - TMDB & playback preferences
@Observable
@MainActor
final class CinemaStore {
    static let shared = CinemaStore()

    var plugins: [CinemaPluginRecord] = []
    var library: [CinemaLibraryEntry] = []
    var watchSessions: [CinemaWatchSession] = []

    // TMDB & Cinema preferences
    var tmdbAPIKey: String {
        didSet { UserDefaults.standard.set(tmdbAPIKey, forKey: Keys.tmdbAPIKey) }
    }
    var tmdbBaseURL: String {
        didSet { UserDefaults.standard.set(tmdbBaseURL, forKey: Keys.tmdbBaseURL) }
    }
    var tmdbImageBaseURL: String {
        didSet { UserDefaults.standard.set(tmdbImageBaseURL, forKey: Keys.tmdbImageBaseURL) }
    }
    var defaultPlaybackRate: Float {
        didSet { UserDefaults.standard.set(defaultPlaybackRate, forKey: Keys.defaultPlaybackRate) }
    }
    var autoPlayNextEpisode: Bool {
        didSet { UserDefaults.standard.set(autoPlayNextEpisode, forKey: Keys.autoPlayNextEpisode) }
    }
    var dailyWatchGoalMinutes: Int {
        didSet { UserDefaults.standard.set(dailyWatchGoalMinutes, forKey: Keys.dailyWatchGoalMinutes) }
    }

    private enum Keys {
        static let tmdbAPIKey = "cinema.tmdb.apiKey"
        static let tmdbBaseURL = "cinema.tmdb.baseURL"
        static let tmdbImageBaseURL = "cinema.tmdb.imageBaseURL"
        static let defaultPlaybackRate = "cinema.player.defaultRate"
        static let autoPlayNextEpisode = "cinema.player.autoPlayNext"
        static let dailyWatchGoalMinutes = "cinema.journal.dailyGoalMinutes"
    }

    private let storageDirectory: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.applicationSupportDirectory
        self.storageDirectory = appSupport.appendingPathComponent("CinemaWorkspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        self.tmdbAPIKey = UserDefaults.standard.string(forKey: Keys.tmdbAPIKey) ?? ""
        self.tmdbBaseURL = UserDefaults.standard.string(forKey: Keys.tmdbBaseURL) ?? "https://api.themoviedb.org/3"
        self.tmdbImageBaseURL = UserDefaults.standard.string(forKey: Keys.tmdbImageBaseURL) ?? "https://image.tmdb.org/t/p/w500"
        let savedRate = UserDefaults.standard.float(forKey: Keys.defaultPlaybackRate)
        self.defaultPlaybackRate = (savedRate >= 0.5 && savedRate <= 3.0) ? savedRate : 1.0
        self.autoPlayNextEpisode = UserDefaults.standard.object(forKey: Keys.autoPlayNextEpisode) as? Bool ?? true
        let savedGoal = UserDefaults.standard.integer(forKey: Keys.dailyWatchGoalMinutes)
        self.dailyWatchGoalMinutes = savedGoal >= 10 ? savedGoal : 45

        loadAll()
    }

    var tmdbConfig: TMDBConfig {
        TMDBConfig(
            apiKeyOrToken: tmdbAPIKey,
            apiBaseURL: tmdbBaseURL,
            imageBaseURL: tmdbImageBaseURL
        )
    }

    var enabledPlugins: [CinemaPluginRecord] {
        plugins.filter(\.enabled)
    }

    var enabledCatalogPlugins: [CinemaPluginRecord] {
        plugins.filter { $0.enabled && $0.kind == .catalogAndStream && !$0.listModules.isEmpty }
    }

    var enabledSearchPlugins: [CinemaPluginRecord] {
        plugins.filter { $0.enabled && $0.hasSearchVideos }
    }

    var enabledStreamPlugins: [CinemaPluginRecord] {
        plugins.filter { $0.enabled && $0.hasLoadResource }
    }

    // MARK: - Plugin Management

    @discardableResult
    func importPlugin(script: String, sourceURL: String? = nil) throws -> CinemaPluginRecord {
        let meta = try ForwardWidgetRuntime.shared.parseMetadata(script: script)
        let record = CinemaPluginRecord(
            id: meta.id,
            name: meta.title,
            description: meta.description,
            author: meta.author,
            version: meta.version,
            kind: meta.inferredKind,
            scriptContent: script,
            sourceURL: sourceURL,
            enabled: true,
            modules: meta.modules,
            hasSearchVideos: meta.hasSearchVideos,
            hasLoadDetail: meta.hasLoadDetail,
            hasLoadResource: meta.hasLoadResource,
            updatedAt: .now,
            lastError: nil
        )
        if let idx = plugins.firstIndex(where: { $0.id == record.id }) {
            plugins[idx] = record
        } else {
            plugins.insert(record, at: 0)
        }
        savePlugins()
        return record
    }

    @discardableResult
    func importPlugin(fromRemoteURL urlString: String) async throws -> CinemaPluginRecord {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw ForwardWidgetError.invalidScript("请输入有效的 http/https 订阅地址")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ForwardWidgetError.invalidScript("下载失败（HTTP \(http.statusCode)）")
        }
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw ForwardWidgetError.invalidScript("远程脚本内容为空或编码无效")
        }
        return try importPlugin(script: script, sourceURL: trimmed)
    }

    func togglePlugin(id: String) {
        guard let idx = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[idx].enabled.toggle()
        savePlugins()
    }

    func deletePlugin(id: String) {
        plugins.removeAll { $0.id == id }
        savePlugins()
    }

    func plugin(for id: String) -> CinemaPluginRecord? {
        plugins.first { $0.id == id }
    }

    // MARK: - Shelf / Favorites & Playback Progress

    var continueWatchingEntries: [CinemaLibraryEntry] {
        library
            .filter(\.hasWatchProgress)
            .sorted { ($0.lastWatchedAt ?? .distantPast) > ($1.lastWatchedAt ?? .distantPast) }
    }

    var favoritedEntries: [CinemaLibraryEntry] {
        library
            .filter(\.isFavorited)
            .sorted { ($0.lastWatchedAt ?? $0.addedAt) > ($1.lastWatchedAt ?? $1.addedAt) }
    }

    func isFavorited(_ itemID: String) -> Bool {
        library.first(where: { $0.id == itemID })?.isFavorited ?? false
    }

    func entry(for itemID: String) -> CinemaLibraryEntry? {
        library.first { $0.id == itemID }
    }

    func toggleFavorite(for item: CinemaItem) {
        if let idx = library.firstIndex(where: { $0.id == item.id }) {
            library[idx].isFavorited.toggle()
            library[idx].item = item
            if !library[idx].isFavorited && !library[idx].hasWatchProgress {
                library.remove(at: idx)
            }
        } else {
            library.insert(
                CinemaLibraryEntry(
                    item: item,
                    isFavorited: true,
                    addedAt: .now,
                    lastWatchedAt: nil,
                    lastEpisodeIndex: 0,
                    lastEpisodeTitle: nil,
                    lastPositionSeconds: 0,
                    durationSeconds: 0
                ),
                at: 0
            )
        }
        saveLibrary()
    }

    func updateWatchProgress(
        item: CinemaItem,
        episodeIndex: Int,
        episodeTitle: String?,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        if let idx = library.firstIndex(where: { $0.id == item.id }) {
            library[idx].item = item
            library[idx].lastWatchedAt = .now
            library[idx].lastEpisodeIndex = episodeIndex
            library[idx].lastEpisodeTitle = episodeTitle
            library[idx].lastPositionSeconds = max(0, positionSeconds)
            if durationSeconds > 1 {
                library[idx].durationSeconds = durationSeconds
            }
        } else {
            library.insert(
                CinemaLibraryEntry(
                    item: item,
                    isFavorited: false,
                    addedAt: .now,
                    lastWatchedAt: .now,
                    lastEpisodeIndex: episodeIndex,
                    lastEpisodeTitle: episodeTitle,
                    lastPositionSeconds: max(0, positionSeconds),
                    durationSeconds: max(0, durationSeconds)
                ),
                at: 0
            )
        }
        saveLibrary()
    }

    func removeFromLibrary(itemID: String) {
        library.removeAll { $0.id == itemID }
        saveLibrary()
    }

    // MARK: - Watch Journal Recording & Analytics

    func recordWatchSession(
        item: CinemaItem,
        episodeTitle: String?,
        durationSeconds: Int,
        startedAt: Date = .now
    ) {
        guard durationSeconds >= 5 else { return }
        let session = CinemaWatchSession(
            itemID: item.id,
            title: item.title,
            coverURL: item.coverURL,
            episodeTitle: episodeTitle,
            mediaType: item.mediaType,
            dayKey: Self.dayKey(for: startedAt),
            startedAt: startedAt,
            durationSeconds: durationSeconds
        )
        watchSessions.insert(session, at: 0)
        saveWatchSessions()
    }

    func clearWatchHistory() {
        watchSessions.removeAll()
        for idx in library.indices {
            library[idx].lastWatchedAt = nil
            library[idx].lastPositionSeconds = 0
            library[idx].durationSeconds = 0
        }
        library.removeAll { !$0.isFavorited }
        saveWatchSessions()
        saveLibrary()
    }

    static func dayKey(for date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    var todayWatchMinutes: Int {
        let today = Self.dayKey(for: .now)
        let secs = watchSessions.filter { $0.dayKey == today }.reduce(0) { $0 + $1.durationSeconds }
        return secs / 60
    }

    var totalWatchMinutes: Int {
        watchSessions.reduce(0) { $0 + $1.durationSeconds } / 60
    }

    var watchStreakDays: Int {
        let activeDays = Set(watchSessions.filter { $0.durationSeconds >= 60 }.map(\.dayKey))
        guard !activeDays.isEmpty else { return 0 }
        let cal = Calendar.current
        var streak = 0
        var cursor = Date()
        if !activeDays.contains(Self.dayKey(for: cursor)) {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor),
                  activeDays.contains(Self.dayKey(for: yesterday)) else {
                return 0
            }
            cursor = yesterday
        }
        while activeDays.contains(Self.dayKey(for: cursor)) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    var last7DaysPoints: [CinemaDailyWatchPoint] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let grouped = Dictionary(grouping: watchSessions, by: \.dayKey)
            .mapValues { $0.reduce(0) { $0 + $1.durationSeconds } / 60 }
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

        return (0..<7).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(for: date)
            let label: String = {
                if offset == 0 { return "今" }
                let wd = cal.component(.weekday, from: date)
                return weekdaySymbols[max(0, min(6, wd - 1))]
            }()
            return CinemaDailyWatchPoint(dayKey: key, shortLabel: label, minutes: grouped[key] ?? 0)
        }
    }

    var heatmap28Days: [CinemaHeatmapDay] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let grouped = Dictionary(grouping: watchSessions, by: \.dayKey)
            .mapValues { $0.reduce(0) { $0 + $1.durationSeconds } / 60 }

        return (0..<28).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(for: date)
            let mins = grouped[key] ?? 0
            let level: Int = {
                switch mins {
                case 0: return 0
                case 1..<20: return 1
                case 20..<45: return 2
                case 45..<90: return 3
                default: return 4
                }
            }()
            return CinemaHeatmapDay(dayKey: key, minutes: mins, level: level)
        }
    }

    var topWatchedTitles: [CinemaTitleWatchRank] {
        let grouped = Dictionary(grouping: watchSessions, by: \.itemID)
        return grouped.compactMap { itemID, list -> CinemaTitleWatchRank? in
            guard let first = list.first else { return nil }
            let totalSecs = list.reduce(0) { $0 + $1.durationSeconds }
            return CinemaTitleWatchRank(
                itemID: itemID,
                title: first.title,
                coverURL: first.coverURL,
                minutes: max(1, totalSecs / 60)
            )
        }
        .sorted { $0.minutes > $1.minutes }
    }

    var mediaTypeBreakdown: [(type: CinemaMediaType, minutes: Int, share: Double)] {
        let total = max(1, watchSessions.reduce(0) { $0 + $1.durationSeconds })
        let grouped = Dictionary(grouping: watchSessions, by: \.mediaType)
        return grouped.map { type, list in
            let secs = list.reduce(0) { $0 + $1.durationSeconds }
            return (type: type, minutes: max(1, secs / 60), share: Double(secs) / Double(total))
        }
        .sorted { $0.minutes > $1.minutes }
    }

    // MARK: - Persistence

    private var pluginsURL: URL { storageDirectory.appendingPathComponent("plugins.json") }
    private var libraryURL: URL { storageDirectory.appendingPathComponent("library.json") }
    private var sessionsURL: URL { storageDirectory.appendingPathComponent("watch_sessions.json") }

    private func loadAll() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: pluginsURL),
           let decoded = try? decoder.decode([CinemaPluginRecord].self, from: data) {
            self.plugins = decoded
        }
        if let data = try? Data(contentsOf: libraryURL),
           let decoded = try? decoder.decode([CinemaLibraryEntry].self, from: data) {
            self.library = decoded
        }
        if let data = try? Data(contentsOf: sessionsURL),
           let decoded = try? decoder.decode([CinemaWatchSession].self, from: data) {
            self.watchSessions = decoded
        }
    }

    private func savePlugins() {
        saveEncodable(plugins, to: pluginsURL)
    }

    private func saveLibrary() {
        saveEncodable(library, to: libraryURL)
    }

    private func saveWatchSessions() {
        saveEncodable(watchSessions, to: sessionsURL)
    }

    private func saveEncodable<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
