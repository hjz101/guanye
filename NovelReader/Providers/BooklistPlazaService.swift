import Foundation
import Observation

struct CommunityBooklistItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    let title: String
    let author: String
    let rating: Double
    let review: String
    let tags: [String]?

    var id: String { "\(title)|\(author)" }
}

struct CommunityBooklist: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let authorId: String
    let authorName: String
    let title: String
    let tagline: String
    let tags: [String]
    let items: [CommunityBooklistItem]
    let booksCount: Int
    var likesCount: Int
    var importsCount: Int
    var likedByMe: Bool?
    let createdAt: String
    let updatedAt: String
}

enum BooklistPlazaSort: String, CaseIterable, Identifiable, Sendable {
    case latest
    case liked
    case imported

    var id: String { rawValue }

    var label: String {
        switch self {
        case .latest: return "最新分享"
        case .liked: return "最多赞"
        case .imported: return "最多收藏"
        }
    }
}

/// Client for the 「书荒广场」 private booklist & short-review community hosted on ThemeHubWeb.
@Observable
@MainActor
final class BooklistPlazaService {
    static let shared = BooklistPlazaService()

    var booklists: [CommunityBooklist] = []
    var isLoading = false
    var errorMessage: String?

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    var activeCatalogURL: String {
        let raw = ThemeStoreClient.shared.activeSource?.catalogURL ?? ""
        return raw.isEmpty ? GuanyeCloudSpaceService.defaultCatalogURL : raw
    }

    nonisolated static func parseDeepLinkBooklistID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "guanye",
              url.host?.lowercased() == "booklist" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = items.first(where: { $0.name == "id" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id?.isEmpty == false) ? id : nil
    }

    private func makeRequest(path: String, method: String, catalogURL: String, requireAuth: Bool = false) throws -> URLRequest {
        guard let url = GuanyeCloudSpaceService.endpointURL(path: path, catalogURL: catalogURL) else {
            throw NSError(domain: "BooklistPlaza", code: 1, userInfo: [NSLocalizedDescriptionKey: "书荒广场地址无效"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        if let token = ThemeStoreClient.shared.savedHubSessionToken(forCatalogURL: catalogURL), !token.isEmpty {
            req.setValue("guanye_hub_session=\(token)", forHTTPHeaderField: "Cookie")
        } else if requireAuth {
            throw NSError(domain: "BooklistPlaza", code: 401, userInfo: [NSLocalizedDescriptionKey: "请先登录观页账号后再操作"])
        }
        return req
    }

    private static func serverError(from data: Data, statusCode: Int) -> Error {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let msg = json["error"] as? String, !msg.isEmpty {
            return NSError(domain: "BooklistPlaza", code: statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return NSError(domain: "BooklistPlaza", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "请求失败 (HTTP \(statusCode))"])
    }

    func fetchBooklists(sort: BooklistPlazaSort = .latest, query: String = "", catalogURL: String? = nil) async {
        let targetCatalog = catalogURL ?? activeCatalogURL
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var comps = URLComponents()
        comps.path = "/api/v1/booklists"
        var qItems = [URLQueryItem(name: "sort", value: sort.rawValue)]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            qItems.append(URLQueryItem(name: "q", value: trimmed))
        }
        comps.queryItems = qItems

        do {
            let req = try makeRequest(path: comps.string ?? "/api/v1/booklists", method: "GET", catalogURL: targetCatalog)
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw Self.serverError(from: data, statusCode: code)
            }
            struct Resp: Decodable { let booklists: [CommunityBooklist] }
            booklists = try JSONDecoder().decode(Resp.self, from: data).booklists
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func fetchDetail(id: String, catalogURL: String? = nil) async throws -> CommunityBooklist {
        let targetCatalog = catalogURL ?? activeCatalogURL
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/v1/booklists/\(encoded)", method: "GET", catalogURL: targetCatalog)
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw Self.serverError(from: data, statusCode: code)
        }
        struct Resp: Decodable { let booklist: CommunityBooklist }
        return try JSONDecoder().decode(Resp.self, from: data).booklist
    }

    @discardableResult
    func publishBooklist(
        title: String,
        tagline: String,
        tags: [String],
        items: [CommunityBooklistItem],
        catalogURL: String? = nil
    ) async throws -> CommunityBooklist {
        let targetCatalog = catalogURL ?? activeCatalogURL
        var req = try makeRequest(path: "/api/v1/booklists", method: "POST", catalogURL: targetCatalog, requireAuth: true)
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        struct CreateBody: Encodable {
            let title: String
            let tagline: String
            let tags: [String]
            let items: [CommunityBooklistItem]
        }
        req.httpBody = try JSONEncoder().encode(CreateBody(title: title, tagline: tagline, tags: tags, items: items))
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw Self.serverError(from: data, statusCode: code)
        }
        struct Resp: Decodable { let booklist: CommunityBooklist }
        let created = try JSONDecoder().decode(Resp.self, from: data).booklist
        booklists.insert(created, at: 0)
        return created
    }

    func toggleLike(id: String, catalogURL: String? = nil) async throws {
        let targetCatalog = catalogURL ?? activeCatalogURL
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/v1/booklists/\(encoded)/like", method: "POST", catalogURL: targetCatalog, requireAuth: true)
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw Self.serverError(from: data, statusCode: code)
        }
        struct Resp: Decodable { let liked: Bool; let likesCount: Int }
        let res = try JSONDecoder().decode(Resp.self, from: data)
        if let idx = booklists.firstIndex(where: { $0.id == id }) {
            booklists[idx].likedByMe = res.liked
            booklists[idx].likesCount = res.likesCount
        }
    }

    func recordImport(id: String, catalogURL: String? = nil) {
        let targetCatalog = catalogURL ?? activeCatalogURL
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let req = try? makeRequest(path: "/api/v1/booklists/\(encoded)/import", method: "POST", catalogURL: targetCatalog) else { return }
        Task {
            _ = try? await session.data(for: req)
        }
    }

    func deleteBooklist(id: String, catalogURL: String? = nil) async throws {
        let targetCatalog = catalogURL ?? activeCatalogURL
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/v1/booklists/\(encoded)", method: "DELETE", catalogURL: targetCatalog, requireAuth: true)
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw Self.serverError(from: data, statusCode: code)
        }
        booklists.removeAll { $0.id == id }
    }

    /// Converts selected bookshelf books + `BookReviewMetaStore` star ratings & short reviews into publishable booklist items.
    static func buildItems(from books: [Book], reviewStore: BookReviewMetaStore = .shared) -> [CommunityBooklistItem] {
        books.prefix(50).map { book in
            let meta = reviewStore.meta(for: book.id)
            return CommunityBooklistItem(
                title: book.title,
                author: book.author,
                rating: Double(meta.starRating > 0 ? meta.starRating : 5),
                review: meta.shortReview.isEmpty ? String(book.intro.prefix(80)) : meta.shortReview,
                tags: book.shelfGroup.isEmpty ? nil : [book.shelfGroup]
            )
        }
    }
}
