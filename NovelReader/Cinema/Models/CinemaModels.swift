import Foundation
import Observation

// MARK: - Dual Workspace Mode

enum AppWorkspaceMode: String, Codable, CaseIterable, Sendable {
    case reading
    case cinema

    var displayName: String {
        switch self {
        case .reading: return "阅读"
        case .cinema: return "影院"
        }
    }

    var toggled: AppWorkspaceMode {
        self == .reading ? .cinema : .reading
    }
}

@Observable
@MainActor
final class AppWorkspaceStore {
    static let shared = AppWorkspaceStore()

    private enum Keys {
        static let lastMode = "workspace.lastMode"
        static let resetToReadingOnColdLaunch = "workspace.resetToReadingOnColdLaunch"
    }

    var mode: AppWorkspaceMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.lastMode)
        }
    }

    var resetToReadingOnColdLaunch: Bool {
        didSet {
            UserDefaults.standard.set(resetToReadingOnColdLaunch, forKey: Keys.resetToReadingOnColdLaunch)
        }
    }

    private init() {
        let reset = UserDefaults.standard.object(forKey: Keys.resetToReadingOnColdLaunch) as? Bool ?? true
        self.resetToReadingOnColdLaunch = reset
        if reset {
            self.mode = .reading
        } else if let raw = UserDefaults.standard.string(forKey: Keys.lastMode),
                  let saved = AppWorkspaceMode(rawValue: raw) {
            self.mode = saved
        } else {
            self.mode = .reading
        }
    }

    func toggleMode() {
        mode = mode.toggled
    }
}

// MARK: - Media & Source Types

enum CinemaMediaType: String, Codable, CaseIterable, Identifiable, Sendable {
    case movie
    case tv
    case anime
    case variety
    case shortDrama
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .movie: return "电影"
        case .tv: return "剧集"
        case .anime: return "动漫"
        case .variety: return "综艺"
        case .shortDrama: return "短剧"
        case .other: return "影视"
        }
    }

    var rexTypeString: String {
        switch self {
        case .movie: return "movie"
        case .tv, .anime, .variety, .shortDrama: return "tv"
        case .other: return "movie"
        }
    }
}

enum CinemaOriginSource: Codable, Hashable, Sendable {
    case tmdb
    case douban
    case jsPlugin(pluginID: String, pluginName: String)

    var badgeName: String {
        switch self {
        case .tmdb: return "TMDB"
        case .douban: return "豆瓣"
        case .jsPlugin(_, let name): return name
        }
    }

    var pluginID: String? {
        if case .jsPlugin(let id, _) = self { return id }
        return nil
    }
}

// MARK: - ForwardWidget / Rex JS Plugin Metadata

enum CinemaPluginKind: String, Codable, Sendable {
    case catalogAndStream
    case streamOnly

    var displayName: String {
        switch self {
        case .catalogAndStream: return "片源 + 解析"
        case .streamOnly: return "纯线路解析"
        }
    }
}

struct CinemaPluginParamOption: Codable, Hashable, Identifiable, Sendable {
    var title: String
    var value: String
    var id: String { "\(value)-\(title)" }
}

struct CinemaPluginParam: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var title: String
    var type: String
    var value: String
    var options: [CinemaPluginParamOption]

    var id: String { name }
}

struct CinemaPluginModule: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var description: String
    var functionName: String
    var params: [CinemaPluginParam]
}

struct CinemaPluginMetadata: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var description: String
    var author: String
    var version: String
    var type: String
    var modules: [CinemaPluginModule]
    var hasSearchVideos: Bool
    var hasLoadDetail: Bool
    var hasLoadResource: Bool

    var inferredKind: CinemaPluginKind {
        let lowerType = type.lowercased()
        if lowerType == "stream" { return .streamOnly }
        let hasListModule = modules.contains { mod in
            let fn = mod.functionName.lowercased()
            return fn != "loadresource" && fn != "searchvideos" && !fn.isEmpty
        }
        if !hasListModule && !hasSearchVideos && hasLoadResource {
            return .streamOnly
        }
        return .catalogAndStream
    }
}

struct CinemaPluginRecord: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var author: String
    var version: String
    var kind: CinemaPluginKind
    var scriptContent: String
    var sourceURL: String?
    var enabled: Bool
    var modules: [CinemaPluginModule]
    var hasSearchVideos: Bool
    var hasLoadDetail: Bool
    var hasLoadResource: Bool
    var updatedAt: Date
    var lastError: String?

    var listModules: [CinemaPluginModule] {
        modules.filter { mod in
            let fn = mod.functionName.lowercased()
            return !fn.isEmpty && fn != "loadresource" && fn != "searchvideos"
        }
    }
}

// MARK: - Unified Cinema Item / Episode / Stream

struct CinemaEpisode: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var index: Int
    var title: String
    var season: Int
    var episodeNumber: Int
    var link: String?
    var directVideoURL: String?

    init(
        id: String? = nil,
        index: Int,
        title: String,
        season: Int = 1,
        episodeNumber: Int? = nil,
        link: String? = nil,
        directVideoURL: String? = nil
    ) {
        self.id = id ?? "ep-\(season)-\(episodeNumber ?? (index + 1))-\(index)"
        self.index = index
        self.title = title
        self.season = season
        self.episodeNumber = episodeNumber ?? (index + 1)
        self.link = link
        self.directVideoURL = directVideoURL
    }
}

struct CinemaStreamOption: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var url: String
    var headers: [String: String]
    var sourcePluginID: String
    var sourcePluginName: String

    init(
        id: String = UUID().uuidString,
        name: String,
        description: String = "",
        url: String,
        headers: [String: String] = [:],
        sourcePluginID: String,
        sourcePluginName: String
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.url = url
        self.headers = headers
        self.sourcePluginID = sourcePluginID
        self.sourcePluginName = sourcePluginName
    }
}

struct CinemaItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var originalTitle: String?
    var coverURL: String?
    var backdropURL: String?
    var rating: Double?
    var year: String?
    var mediaType: CinemaMediaType
    var overview: String
    var genres: [String]
    var originSource: CinemaOriginSource
    var tmdbID: Int?
    var doubanID: String?
    var pluginLink: String?
    var directVideoURL: String?
    var episodes: [CinemaEpisode]
    var totalSeasons: Int?

    init(
        id: String,
        title: String,
        originalTitle: String? = nil,
        coverURL: String? = nil,
        backdropURL: String? = nil,
        rating: Double? = nil,
        year: String? = nil,
        mediaType: CinemaMediaType = .movie,
        overview: String = "",
        genres: [String] = [],
        originSource: CinemaOriginSource,
        tmdbID: Int? = nil,
        doubanID: String? = nil,
        pluginLink: String? = nil,
        directVideoURL: String? = nil,
        episodes: [CinemaEpisode] = [],
        totalSeasons: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.originalTitle = originalTitle
        self.coverURL = coverURL
        self.backdropURL = backdropURL
        self.rating = rating
        self.year = year
        self.mediaType = mediaType
        self.overview = overview
        self.genres = genres
        self.originSource = originSource
        self.tmdbID = tmdbID
        self.doubanID = doubanID
        self.pluginLink = pluginLink
        self.directVideoURL = directVideoURL
        self.episodes = episodes
        self.totalSeasons = totalSeasons
    }

    var ratingText: String? {
        guard let rating, rating > 0 else { return nil }
        return String(format: "%.1f", rating)
    }

    var subtitleMeta: String {
        var parts: [String] = []
        if let year, !year.isEmpty { parts.append(year) }
        parts.append(mediaType.displayName)
        if let ratingText { parts.append("★ \(ratingText)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Shelf Entry & Watch Journal Session

struct CinemaLibraryEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String { item.id }
    var item: CinemaItem
    var isFavorited: Bool
    var addedAt: Date
    var lastWatchedAt: Date?
    var lastEpisodeIndex: Int
    var lastEpisodeTitle: String?
    var lastPositionSeconds: Double
    var durationSeconds: Double

    var progressRatio: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(1.0, max(0.0, lastPositionSeconds / durationSeconds))
    }

    var hasWatchProgress: Bool {
        lastWatchedAt != nil && (lastPositionSeconds > 3 || lastEpisodeIndex > 0)
    }
}

struct CinemaWatchSession: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var itemID: String
    var title: String
    var coverURL: String?
    var episodeTitle: String?
    var mediaType: CinemaMediaType
    var dayKey: String
    var startedAt: Date
    var durationSeconds: Int

    init(
        id: UUID = UUID(),
        itemID: String,
        title: String,
        coverURL: String? = nil,
        episodeTitle: String? = nil,
        mediaType: CinemaMediaType = .movie,
        dayKey: String,
        startedAt: Date = .now,
        durationSeconds: Int
    ) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.coverURL = coverURL
        self.episodeTitle = episodeTitle
        self.mediaType = mediaType
        self.dayKey = dayKey
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
    }
}

// MARK: - Playback Request

struct CinemaPlaybackRequest: Identifiable, Hashable, Sendable {
    let id = UUID()
    let item: CinemaItem
    let episodes: [CinemaEpisode]
    let initialEpisodeIndex: Int
    let initialStreams: [CinemaStreamOption]
    let initialStreamIndex: Int
    let startPositionSeconds: Double

    init(
        item: CinemaItem,
        episodes: [CinemaEpisode],
        initialEpisodeIndex: Int = 0,
        initialStreams: [CinemaStreamOption],
        initialStreamIndex: Int = 0,
        startPositionSeconds: Double = 0
    ) {
        self.item = item
        self.episodes = episodes
        self.initialEpisodeIndex = initialEpisodeIndex
        self.initialStreams = initialStreams
        self.initialStreamIndex = initialStreamIndex
        self.startPositionSeconds = startPositionSeconds
    }
}
