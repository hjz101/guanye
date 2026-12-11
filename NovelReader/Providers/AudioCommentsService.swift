import Foundation

struct AudioCommentReply: Identifiable, Equatable, Sendable {
    let id: String
    let nickname: String
    let content: String
    let likes: Int
}

struct AudioCommentItem: Identifiable, Equatable, Sendable {
    let id: String
    let nickname: String
    let content: String
    let likes: Int
    let createdAt: Date?
    let replyCount: Int
    let isPinned: Bool
    let isHighQuality: Bool
    let anchorLiked: Bool
    let region: String?
    let score: Int?
    let replies: [AudioCommentReply]
}

struct AudioCommentTag: Identifiable, Equatable, Sendable {
    let id: String
    let tag: String
    let count: Int
}

struct AudioCommentsPage: Equatable, Sendable {
    let items: [AudioCommentItem]
    let totalCount: Int
    let currentPage: Int
    let maxPage: Int
    let albumScore: Double?
    let tags: [AudioCommentTag]
    let providerLabel: String

    var hasMore: Bool {
        currentPage < maxPage && !items.isEmpty
    }
}

enum AudioCommentScope: String, CaseIterable, Identifiable, Sendable {
    case episode = "本集评论"
    case album = "专辑书评"
    var id: String { rawValue }
}

enum AudioCommentSort: String, CaseIterable, Identifiable, Sendable {
    case hot = "最热"
    case latest = "最新"
    var id: String { rawValue }
}

struct AudioSourceIdentifiers: Equatable, Sendable {
    let albumID: String?
    let trackID: String?

    var hasAny: Bool { albumID != nil || trackID != nil }
}

/// Fetches audiobook episode & album comments:
/// 1. Tries the book source's own proxy comment endpoint first (e.g. `qdgo.qimo.host/api/xmly/comment?...` with Bearer Token)
/// 2. Automatically falls back to Ximalaya's public mobile/web comment APIs using extracted `trackId` / `albumId`.
enum AudioCommentsService {
    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    // MARK: - ID Extraction

    static func extractIdentifiers(
        bookURL: String,
        tocURL: String,
        chapterURL: String?,
        sourceIdentifier: String
    ) -> AudioSourceIdentifiers {
        let albumID = extractID(
            from: [bookURL, tocURL, chapterURL ?? ""],
            preferredQueryKeys: ["albumId", "album_id", "aid", "bookId", "book_id"],
            fallbackIDWhenPathMatches: ["album", "detail", "xmly", "yousheng"],
            pathPatterns: [
                #"/album/(\d{4,})"#,
                #"/youshengshu/(\d{4,})"#,
                #"/book/(\d{4,})"#
            ]
        )
        let trackID = extractID(
            from: [chapterURL ?? ""],
            preferredQueryKeys: ["trackId", "track_id", "soundId", "sound_id", "tid", "itemId", "item_id", "id"],
            fallbackIDWhenPathMatches: [],
            pathPatterns: [
                #"/sound/(\d{4,})"#,
                #"/track/(\d{4,})"#,
                #"/youshengshu/\d{4,}/(\d{4,})"#
            ]
        )
        // Avoid treating the album ID as a track ID if the episode URL happens to be the album URL.
        let resolvedTrackID = (trackID != nil && trackID != albumID) ? trackID : (
            chapterURL?.lowercased().contains("track") == true || chapterURL?.lowercased().contains("sound") == true
                ? trackID : nil
        )
        return AudioSourceIdentifiers(albumID: albumID, trackID: resolvedTrackID)
    }

    private static func extractID(
        from rawURLs: [String],
        preferredQueryKeys: [String],
        fallbackIDWhenPathMatches: [String],
        pathPatterns: [String]
    ) -> String? {
        for raw in rawURLs where !raw.isEmpty {
            let clean = raw.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
            if let comps = URLComponents(string: clean), let items = comps.queryItems {
                let lowerMap = Dictionary(
                    items.compactMap { item -> (String, String)? in
                        guard let v = item.value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
                        return (item.name.lowercased(), v)
                    },
                    uniquingKeysWith: { first, _ in first }
                )
                for key in preferredQueryKeys {
                    if let val = lowerMap[key.lowercased()], isLikelyNumericID(val) {
                        return val
                    }
                }
                if !fallbackIDWhenPathMatches.isEmpty,
                   let idVal = lowerMap["id"],
                   isLikelyNumericID(idVal) {
                    let pathLower = comps.path.lowercased()
                    if fallbackIDWhenPathMatches.contains(where: { pathLower.contains($0) }) {
                        return idVal
                    }
                }
            }

            for pattern in pathPatterns {
                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                   let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
                   match.numberOfRanges > 1,
                   let r = Range(match.range(at: 1), in: clean) {
                    let candidate = String(clean[r])
                    if isLikelyNumericID(candidate) { return candidate }
                }
            }
        }
        return nil
    }

    private static func isLikelyNumericID(_ value: String) -> Bool {
        value.count >= 4 && value.count <= 18 && value.allSatisfy(\.isNumber)
    }

    // MARK: - Fetch Pipeline (qimo Backend Proxy -> Ximalaya Public API Fallback)

    static func fetchComments(
        scope: AudioCommentScope,
        sort: AudioCommentSort,
        page: Int,
        identifiers: AudioSourceIdentifiers,
        sourceIdentifier: String,
        bearerToken: String?,
        session: URLSession = .shared
    ) async throws -> AudioCommentsPage {
        let safePage = max(1, page)

        // 1. Try source proxy comment endpoint first (e.g. qimo backend if exposed)
        if let proxyPage = await tryFetchSourceProxyComments(
            scope: scope,
            sort: sort,
            page: safePage,
            identifiers: identifiers,
            sourceIdentifier: sourceIdentifier,
            bearerToken: bearerToken,
            session: session
        ) {
            return proxyPage
        }

        // 2. Fallback to Ximalaya public mobile/web comment endpoints
        switch scope {
        case .episode:
            guard let trackID = identifiers.trackID else {
                throw NSError(
                    domain: "AudioCommentsService",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "当前单集链接不含喜马拉雅声音 ID，可切换到「专辑书评」查看"]
                )
            }
            return try await fetchXimalayaTrackComments(trackID: trackID, page: safePage, session: session)

        case .album:
            guard let albumID = identifiers.albumID else {
                throw NSError(
                    domain: "AudioCommentsService",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "当前作品链接不含喜马拉雅专辑 ID"]
                )
            }
            return try await fetchXimalayaAlbumComments(albumID: albumID, sort: sort, page: safePage, session: session)
        }
    }

    private static func tryFetchSourceProxyComments(
        scope: AudioCommentScope,
        sort: AudioCommentSort,
        page: Int,
        identifiers: AudioSourceIdentifiers,
        sourceIdentifier: String,
        bearerToken: String?,
        session: URLSession
    ) async -> AudioCommentsPage? {
        let trimmedBase = sourceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard trimmedBase.lowercased().hasPrefix("http://") || trimmedBase.lowercased().hasPrefix("https://"),
              let baseURL = URL(string: trimmedBase) else {
            return nil
        }

        var queryParts: [String] = ["page=\(page)", "pageId=\(page)", "pageSize=20"]
        switch scope {
        case .episode:
            guard let trackID = identifiers.trackID else { return nil }
            queryParts.append("trackId=\(trackID)")
            queryParts.append("id=\(trackID)")
        case .album:
            guard let albumID = identifiers.albumID else { return nil }
            queryParts.append("albumId=\(albumID)")
            queryParts.append("id=\(albumID)")
            queryParts.append("order=\(sort == .hot ? "hot" : "time")")
        }
        let query = queryParts.joined(separator: "&")

        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        comps.fragment = nil
        let cleanBasePath = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        comps.path = cleanBasePath.isEmpty ? "/comment" : "/\(cleanBasePath)/comment"
        comps.percentEncodedQuery = query
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if url.scheme?.lowercased() == "https",
           let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        guard let (data, response) = try? await session.data(for: req, delegate: SameOriginAuthRedirectDelegate()),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let parsed = parseGenericOrXimalayaPayload(data, page: page, providerLabel: "书源接口"),
              !parsed.items.isEmpty else {
            return nil
        }
        return parsed
    }

    private static func fetchXimalayaTrackComments(
        trackID: String,
        page: Int,
        session: URLSession
    ) async throws -> AudioCommentsPage {
        let primaryURL = URL(string: "https://mobile.ximalaya.com/mobile/track/comment?trackId=\(trackID)&pageId=\(page)&pageSize=20")!
        if let primary = try? await fetchJSONPage(url: primaryURL, page: page, providerLabel: "喜马拉雅单集", session: session) {
            if !primary.items.isEmpty || primary.totalCount == 0 {
                return primary
            }
        }

        let fallbackURL = URL(string: "https://www.ximalaya.com/revision/comment/queryComments?trackId=\(trackID)&page=\(page)&pageSize=20")!
        return try await fetchJSONPage(url: fallbackURL, page: page, providerLabel: "喜马拉雅单集", session: session)
    }

    private static func fetchXimalayaAlbumComments(
        albumID: String,
        sort: AudioCommentSort,
        page: Int,
        session: URLSession
    ) async throws -> AudioCommentsPage {
        let tsMs = Int64(Date().timeIntervalSince1970 * 1000)
        let order = (sort == .hot) ? "content-score-desc" : "time-desc"
        let url = URL(
            string: "https://mobile.ximalaya.com/album-comment-mobile/web/album/comment/list/query/\(tsMs)?albumId=\(albumID)&order=\(order)&pageId=\(page)&pageSize=20"
        )!
        return try await fetchJSONPage(url: url, page: page, providerLabel: "喜马拉雅专辑", session: session)
    }

    private static func fetchJSONPage(
        url: URL,
        page: Int,
        providerLabel: String,
        session: URLSession
    ) async throws -> AudioCommentsPage {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "AudioCommentsService",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "评论服务响应异常（HTTP \(code)）"]
            )
        }
        guard let parsed = parseGenericOrXimalayaPayload(data, page: page, providerLabel: providerLabel) else {
            throw NSError(
                domain: "AudioCommentsService",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "评论数据格式无法解析"]
            )
        }
        return parsed
    }

    // MARK: - Unified JSON Parser (Supports qimo, Ximalaya Album & Both Ximalaya Track Schemas)

    static func parseGenericOrXimalayaPayload(
        _ data: Data,
        page: Int,
        providerLabel: String
    ) -> AudioCommentsPage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // Reject explicit error payloads from proxy APIs
        if let err = root["error"] as? String, !err.isEmpty {
            return nil
        }

        let dataObj = (root["data"] as? [String: Any]) ?? root

        // Album comments wrap the array inside `data.comments.list`; track APIs use `list` or `data.comments`
        let commentsContainer = dataObj["comments"] as? [String: Any]
        let rawList: [[String: Any]] = {
            if let list = commentsContainer?["list"] as? [[String: Any]] { return list }
            if let list = dataObj["comments"] as? [[String: Any]] { return list }
            if let list = dataObj["list"] as? [[String: Any]] { return list }
            if let list = root["list"] as? [[String: Any]] { return list }
            return []
        }()

        let totalCount = intValue(
            commentsContainer?["totalCount"]
                ?? dataObj["allCommentsCount"]
                ?? dataObj["totalComment"]
                ?? dataObj["totalCount"]
                ?? root["totalCount"]
        ) ?? rawList.count

        let maxPage = max(
            1,
            intValue(
                commentsContainer?["maxPageId"]
                    ?? dataObj["totalPage"]
                    ?? dataObj["maxPageId"]
                    ?? root["maxPageId"]
            ) ?? (totalCount > 0 ? Int(ceil(Double(totalCount) / 20.0)) : 1)
        )

        let albumScore = doubleValue(dataObj["albumScore"])

        let tags: [AudioCommentTag] = (dataObj["labelList"] as? [[String: Any]] ?? []).compactMap { dict in
            guard let tag = (dict["tag"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty else {
                return nil
            }
            let count = intValue(dict["count"]) ?? 0
            let id = stringValue(dict["id"]) ?? tag
            return AudioCommentTag(id: id, tag: tag, count: count)
        }

        let items: [AudioCommentItem] = rawList.enumerated().compactMap { offset, dict in
            let rawContent = (dict["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawContent.isEmpty else { return nil }

            let id = stringValue(dict["commentId"] ?? dict["id"]) ?? "\(page)-\(offset)"
            let nickname = (dict["nickname"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let likes = intValue(dict["likes"] ?? dict["likeCount"]) ?? 0
            let replyCount = intValue(dict["replyCount"]) ?? 0
            let createdAt = dateValue(dict["createdAt"] ?? dict["createAt"])
            let isPinned = (dict["isTop"] as? Bool) ?? false
            let isHighQuality = ((dict["isHighQuality"] as? Bool) ?? false) || ((dict["quality"] as? Bool) ?? false)
            let anchorLiked = (dict["anchorLiked"] as? Bool) ?? false
            let region = (dict["region"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let score = intValue(dict["newAlbumScore"] ?? dict["albumScore"])

            let rawReplies = (dict["replies"] as? [[String: Any]]) ?? []
            let replies: [AudioCommentReply] = rawReplies.prefix(2).enumerated().compactMap { rIdx, rDict in
                let rText = (rDict["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rText.isEmpty else { return nil }
                let rID = stringValue(rDict["id"] ?? rDict["commentId"]) ?? "\(id)-r\(rIdx)"
                let rNick = (rDict["nickname"] as? String ?? "听友").trimmingCharacters(in: .whitespacesAndNewlines)
                let rLikes = intValue(rDict["likes"]) ?? 0
                return AudioCommentReply(id: rID, nickname: rNick.isEmpty ? "听友" : rNick, content: rText, likes: rLikes)
            }

            return AudioCommentItem(
                id: id,
                nickname: nickname.isEmpty ? "听友" : nickname,
                content: rawContent,
                likes: likes,
                createdAt: createdAt,
                replyCount: replyCount,
                isPinned: isPinned,
                isHighQuality: isHighQuality,
                anchorLiked: anchorLiked,
                region: (region?.isEmpty == false) ? region : nil,
                score: score,
                replies: replies
            )
        }

        return AudioCommentsPage(
            items: items,
            totalCount: max(totalCount, items.count),
            currentPage: page,
            maxPage: maxPage,
            albumScore: albumScore,
            tags: tags,
            providerLabel: providerLabel
        )
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double, d.isFinite { return d }
        if let n = raw as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = raw as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String, !s.isEmpty { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    private static func dateValue(_ raw: Any?) -> Date? {
        guard let num = doubleValue(raw), num > 1_000_000_000 else { return nil }
        let seconds = num > 10_000_000_000 ? num / 1000.0 : num
        return Date(timeIntervalSince1970: seconds)
    }
}
