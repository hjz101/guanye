import Foundation

/// Standard REST JSON DTOs for a self-hosted novel backend.
struct APIBookDTO: Codable, Sendable {
    let id: String
    let title: String
    let author: String?
    let intro: String?
    let coverUrl: String?
    let latestChapter: String?
}

struct APIChapterDTO: Codable, Sendable {
    let id: String
    let index: Int?
    let title: String
    let contentUrl: String?
}

struct APIChapterContentDTO: Codable, Sendable {
    let content: String
}

private struct APIListEnvelope<T: Codable>: Codable {
    let items: [T]?
    let data: [T]?
}

/// REST JSON adapter for user's own novel backend API.
/// Expected endpoints (supports either bare JSON arrays or {"items":[...]} / {"data":[...]} envelopes):
/// - GET {baseURL}/api/v1/books/search?q={keyword}
/// - GET {baseURL}/api/v1/books/{bookID}/chapters
/// - GET {baseURL}/api/v1/chapters/{chapterID}/content (or explicit chapter.url)
struct CustomAPIProvider: BookContentProvider, Sendable {
    let config: CustomAPISettingsSnapshot
    let session: URLSession

    init(config: CustomAPISettingsSnapshot, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    func search(keyword: String) async throws -> [SearchBookResult] {
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("请先在「设置 → 自有后端 API」配置有效的接口地址。")
        }

        var components = URLComponents(url: base.appendingPathComponent("api/v1/books/search"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "q", value: keyword)]
        guard let url = components?.url else {
            throw BookProviderError.networkError("搜索 URL 无效")
        }

        let data = try await sendGET(url: url)
        let books = try Self.decodeList(APIBookDTO.self, from: data)

        return books.map { dto in
            SearchBookResult(
                id: "api:\(dto.id)",
                title: dto.title,
                author: dto.author ?? "未知作者",
                intro: dto.intro ?? "",
                coverURL: dto.coverUrl,
                bookURL: dto.id,
                tocURL: dto.id,
                latestChapter: dto.latestChapter,
                sourceName: "自有 API",
                sourceIdentifier: dto.id,
                sourceType: .customAPI
            )
        }
    }

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("未配置自有后端 API 地址")
        }
        let bookID = book.sourceIdentifier.isEmpty ? book.bookURL : book.sourceIdentifier
        let url = base.appendingPathComponent("api/v1/books/\(bookID)/chapters")
        let data = try await sendGET(url: url)
        let dtos = try Self.decodeList(APIChapterDTO.self, from: data)

        return dtos.enumerated().map { offset, dto in
            let chapterURL = dto.contentUrl?.isEmpty == false ? dto.contentUrl! : dto.id
            return ChapterMeta(
                index: dto.index ?? offset,
                title: dto.title,
                url: chapterURL
            )
        }
    }

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("未配置自有后端 API 地址")
        }

        let url: URL
        if chapter.url.lowercased().hasPrefix("http://") || chapter.url.lowercased().hasPrefix("https://"),
           let absolute = URL(string: chapter.url) {
            url = absolute
        } else {
            url = base.appendingPathComponent("api/v1/chapters/\(chapter.url)/content")
        }

        let data = try await sendGET(url: url)
        if let dto = try? JSONDecoder().decode(APIChapterContentDTO.self, from: data) {
            return dto.content
        }
        if let plain = String(data: data, encoding: .utf8), !plain.isEmpty {
            return plain
        }
        throw BookProviderError.parseError("章节正文响应格式无法解析")
    }

    func fetchComments(for book: BookDescriptor, chapter: ChapterMeta) async -> ChapterCommentsBundle {
        guard let base = normalizedBaseURL, !chapter.url.isEmpty else {
            return .empty
        }
        let url: URL
        if chapter.url.lowercased().hasPrefix("http://") || chapter.url.lowercased().hasPrefix("https://"),
           let absolute = URL(string: chapter.url + "/comments") {
            url = absolute
        } else {
            url = base.appendingPathComponent("api/v1/chapters/\(chapter.url)/comments")
        }
        guard let data = try? await sendGET(url: url),
              let bundle = try? JSONDecoder().decode(ChapterCommentsBundle.self, from: data) else {
            return .empty
        }
        return bundle
    }

    func testConnection() async throws -> String {
        let results = try await search(keyword: "test")
        return "连接成功，搜索接口返回 \(results.count) 条记录。"
    }

    // MARK: - Helpers

    private var normalizedBaseURL: URL? {
        guard !config.baseURL.isEmpty,
              let url = URL(string: config.baseURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private func isSameOriginAsBase(_ url: URL) -> Bool {
        guard let base = normalizedBaseURL else { return false }
        let defaultPort = base.scheme?.lowercased() == "https" ? 443 : 80
        return url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && (url.port ?? defaultPort) == (base.port ?? defaultPort)
    }

    private func sendGET(url: URL) async throws -> Data {
        if let error = config.credentialFailure { throw error }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Bearer credentials must never be sent to a host the user did not configure.
        // Server-supplied absolute chapter/comment URLs are data, not trusted endpoints.
        if !config.bearerToken.isEmpty, isSameOriginAsBase(url) {
            request.setValue("Bearer \(config.bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await ProviderRequestLifetime.data(for: request, session: session, delegate: SameOriginAuthRedirectDelegate())
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw BookProviderError.networkError("HTTP \(http.statusCode)")
        }
        return data
    }

    static func decodeList<T: Codable>(_ type: T.Type, from data: Data) throws -> [T] {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode([T].self, from: data) {
            return direct
        }
        if let envelope = try? decoder.decode(APIListEnvelope<T>.self, from: data) {
            if let items = envelope.items { return items }
            if let wrapped = envelope.data { return wrapped }
        }
        throw BookProviderError.parseError("无法解析 JSON 列表响应")
    }
}
