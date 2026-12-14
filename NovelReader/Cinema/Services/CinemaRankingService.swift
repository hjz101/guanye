import Foundation

enum DoubanRankingCategory: String, CaseIterable, Identifiable, Sendable {
    case movieShowing = "movie_showing"
    case movieHot = "movie_hot_gaia"
    case movieTop250 = "movie_top250"
    case tvHot = "tv_hot"
    case tvDomestic = "tv_domestic"
    case tvAmerican = "tv_american"
    case tvAnimation = "tv_animation"
    case showHot = "show_hot"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .movieShowing: return "热映电影"
        case .movieHot: return "热门电影"
        case .movieTop250: return "豆瓣 Top250"
        case .tvHot: return "热门剧集"
        case .tvDomestic: return "国产剧"
        case .tvAmerican: return "欧美剧"
        case .tvAnimation: return "热门动漫"
        case .showHot: return "热门综艺"
        }
    }

    var mediaType: CinemaMediaType {
        switch self {
        case .movieShowing, .movieHot, .movieTop250: return .movie
        case .tvHot, .tvDomestic, .tvAmerican: return .tv
        case .tvAnimation: return .anime
        case .showHot: return .variety
        }
    }
}

enum TMDBRankingCategory: String, CaseIterable, Identifiable, Sendable {
    case trendingWeek
    case moviePopular
    case movieTopRated
    case tvPopular
    case tvTopRated
    case movieNowPlaying

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trendingWeek: return "本周热门"
        case .moviePopular: return "热门电影"
        case .movieTopRated: return "高分电影"
        case .tvPopular: return "热门剧集"
        case .tvTopRated: return "高分剧集"
        case .movieNowPlaying: return "正在热映"
        }
    }

    var path: String {
        switch self {
        case .trendingWeek: return "/trending/all/week"
        case .moviePopular: return "/movie/popular"
        case .movieTopRated: return "/movie/top_rated"
        case .tvPopular: return "/tv/popular"
        case .tvTopRated: return "/tv/top_rated"
        case .movieNowPlaying: return "/movie/now_playing"
        }
    }

    var fallbackMediaType: CinemaMediaType {
        switch self {
        case .trendingWeek, .moviePopular, .movieTopRated, .movieNowPlaying: return .movie
        case .tvPopular, .tvTopRated: return .tv
        }
    }
}

enum CinemaRankingError: LocalizedError, Sendable {
    case tmdbKeyMissing
    case invalidURL
    case httpError(Int, String)
    case parseFailed

    var errorDescription: String? {
        switch self {
        case .tmdbKeyMissing:
            return "请先在「影院设置 → TMDB 配置」中填写 TMDB 密钥。"
        case .invalidURL:
            return "排行榜请求地址无效。"
        case .httpError(let code, let provider):
            return "\(provider) 接口返回异常（HTTP \(code)），请稍后重试或检查代理配置。"
        case .parseFailed:
            return "排行榜数据解析失败。"
        }
    }
}

struct TMDBConfig: Sendable {
    let apiKeyOrToken: String
    let apiBaseURL: String
    let imageBaseURL: String

    var isConfigured: Bool {
        !apiKeyOrToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isBearerToken: Bool {
        let trimmed = apiKeyOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 48 || trimmed.split(separator: ".").count == 3
    }
}

final class CinemaRankingService: @unchecked Sendable {
    static let shared = CinemaRankingService()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 16
        cfg.timeoutIntervalForResource = 24
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func fetchDoubanRanking(category: DoubanRankingCategory, page: Int = 1, count: Int = 24) async throws -> [CinemaItem] {
        let start = max(0, (page - 1) * count)
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "m.douban.com"
        comps.path = "/rexxar/api/v2/subject_collection/\(category.rawValue)/items"
        comps.queryItems = [
            URLQueryItem(name: "start", value: "\(start)"),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "items_only", value: "1")
        ]
        guard let url = comps.url else { throw CinemaRankingError.invalidURL }

        var req = URLRequest(url: url)
        req.setValue("https://m.douban.com/", forHTTPHeaderField: "Referer")
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw CinemaRankingError.httpError(http.statusCode, "豆瓣")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawItems = root["subject_collection_items"] as? [[String: Any]] else {
            throw CinemaRankingError.parseFailed
        }

        return rawItems.compactMap { dict in
            let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let doubanID = "\(dict["id"] ?? UUID().uuidString)"
            let ratingDict = dict["rating"] as? [String: Any]
            let rating = (ratingDict?["value"] as? Double) ?? (ratingDict?["value"] as? NSNumber)?.doubleValue
            let year = (dict["year"] as? String) ?? extractYear(from: dict["card_subtitle"] as? String)
            let picDict = dict["pic"] as? [String: Any]
            let coverDict = dict["cover"] as? [String: Any]
            let coverURL = (picDict?["large"] as? String)
                ?? (picDict?["normal"] as? String)
                ?? (coverDict?["url"] as? String)
            let subtitle = (dict["card_subtitle"] as? String) ?? (dict["info"] as? String) ?? ""
            let desc = (dict["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let overview = (desc?.isEmpty == false) ? desc! : subtitle
            let typeStr = (dict["type"] as? String)?.lowercased() ?? ""
            let mediaType: CinemaMediaType = {
                if category == .tvAnimation { return .anime }
                if category == .showHot { return .variety }
                if typeStr == "movie" { return .movie }
                if typeStr == "tv" { return .tv }
                return category.mediaType
            }()

            var genres: [String] = []
            if let subtitleParts = subtitle.components(separatedBy: "/").dropFirst().first {
                genres = subtitleParts
                    .split(separator: " ")
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }

            return CinemaItem(
                id: "douban:\(doubanID)",
                title: title,
                coverURL: coverURL,
                backdropURL: coverURL,
                rating: rating,
                year: year,
                mediaType: mediaType,
                overview: overview,
                genres: genres,
                originSource: .douban,
                doubanID: doubanID
            )
        }
    }

    func fetchTMDBRanking(category: TMDBRankingCategory, page: Int = 1, config: TMDBConfig) async throws -> [CinemaItem] {
        guard config.isConfigured else { throw CinemaRankingError.tmdbKeyMissing }
        let json = try await requestTMDB(
            path: category.path,
            queryItems: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: "\(max(1, page))")
            ],
            config: config
        )
        guard let results = json["results"] as? [[String: Any]] else {
            throw CinemaRankingError.parseFailed
        }
        return results.compactMap { parseTMDBItem($0, fallbackType: category.fallbackMediaType, config: config) }
    }

    func searchTMDB(keyword: String, page: Int = 1, config: TMDBConfig) async throws -> [CinemaItem] {
        guard config.isConfigured else { return [] }
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let json = try await requestTMDB(
            path: "/search/multi",
            queryItems: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "query", value: trimmed),
                URLQueryItem(name: "page", value: "\(max(1, page))"),
                URLQueryItem(name: "include_adult", value: "false")
            ],
            config: config
        )
        guard let results = json["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { dict in
            let mt = (dict["media_type"] as? String)?.lowercased() ?? ""
            if mt == "person" { return nil }
            return parseTMDBItem(dict, fallbackType: mt == "tv" ? .tv : .movie, config: config)
        }
    }

    func fetchTMDBSeasonEpisodes(tmdbID: Int, season: Int = 1, config: TMDBConfig) async throws -> [CinemaEpisode] {
        guard config.isConfigured else { return [] }
        let json = try await requestTMDB(
            path: "/tv/\(tmdbID)/season/\(max(1, season))",
            queryItems: [URLQueryItem(name: "language", value: "zh-CN")],
            config: config
        )
        guard let rawEpisodes = json["episodes"] as? [[String: Any]] else { return [] }
        return rawEpisodes.enumerated().map { idx, ep in
            let epNum = (ep["episode_number"] as? Int) ?? (idx + 1)
            let name = (ep["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (name?.isEmpty == false) ? "第\(epNum)集 · \(name!)" : "第 \(epNum) 集"
            return CinemaEpisode(
                index: idx,
                title: title,
                season: season,
                episodeNumber: epNum
            )
        }
    }

    func fetchTMDBTVSeasonCount(tmdbID: Int, config: TMDBConfig) async throws -> Int {
        guard config.isConfigured else { return 1 }
        let json = try await requestTMDB(
            path: "/tv/\(tmdbID)",
            queryItems: [URLQueryItem(name: "language", value: "zh-CN")],
            config: config
        )
        return max(1, (json["number_of_seasons"] as? Int) ?? 1)
    }

    private func requestTMDB(
        path: String,
        queryItems: [URLQueryItem],
        config: TMDBConfig
    ) async throws -> [String: Any] {
        let base = config.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullBase = base.isEmpty ? "https://api.themoviedb.org/3" : base
        guard var comps = URLComponents(string: fullBase + path) else {
            throw CinemaRankingError.invalidURL
        }
        var items = queryItems
        let key = config.apiKeyOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !config.isBearerToken {
            items.append(URLQueryItem(name: "api_key", value: key))
        }
        comps.queryItems = items
        guard let url = comps.url else { throw CinemaRankingError.invalidURL }

        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if config.isBearerToken {
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw CinemaRankingError.httpError(http.statusCode, "TMDB")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CinemaRankingError.parseFailed
        }
        return root
    }

    private func parseTMDBItem(
        _ dict: [String: Any],
        fallbackType: CinemaMediaType,
        config: TMDBConfig
    ) -> CinemaItem? {
        guard let tmdbID = dict["id"] as? Int else { return nil }
        let title = ((dict["title"] as? String) ?? (dict["name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let originalTitle = (dict["original_title"] as? String) ?? (dict["original_name"] as? String)
        let imgBase = config.imageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let resolvedImgBase = imgBase.isEmpty ? "https://image.tmdb.org/t/p/w500" : imgBase

        let posterPath = dict["poster_path"] as? String
        let backdropPath = dict["backdrop_path"] as? String
        let coverURL = posterPath.map { resolvedImgBase + $0 }
        let backdropURL = backdropPath.map { resolvedImgBase.replacingOccurrences(of: "/w500", with: "/w780") + $0 } ?? coverURL

        let dateStr = (dict["release_date"] as? String) ?? (dict["first_air_date"] as? String)
        let year = dateStr.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil }
        let rating = (dict["vote_average"] as? Double) ?? (dict["vote_average"] as? NSNumber)?.doubleValue
        let overview = (dict["overview"] as? String) ?? ""

        let rawMediaType = (dict["media_type"] as? String)?.lowercased()
        let genreIDs = (dict["genre_ids"] as? [Int]) ?? []
        let mediaType: CinemaMediaType = {
            if genreIDs.contains(16) { return .anime }
            if rawMediaType == "tv" { return .tv }
            if rawMediaType == "movie" { return .movie }
            return fallbackType
        }()

        return CinemaItem(
            id: "tmdb:\(mediaType.rexTypeString):\(tmdbID)",
            title: title,
            originalTitle: originalTitle,
            coverURL: coverURL,
            backdropURL: backdropURL,
            rating: rating,
            year: year,
            mediaType: mediaType,
            overview: overview,
            originSource: .tmdb,
            tmdbID: tmdbID
        )
    }

    private func extractYear(from text: String?) -> String? {
        guard let text else { return nil }
        if let match = text.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) {
            return String(text[match])
        }
        return nil
    }
}
