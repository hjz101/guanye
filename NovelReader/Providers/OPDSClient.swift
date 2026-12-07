import Foundation

final class OPDSCatalogStore: ObservableObject {
    @Published private(set) var catalogs: [OPDSCatalog] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "opds.catalogs.v1"),
           let decoded = try? JSONDecoder().decode([OPDSCatalog].self, from: data) {
            catalogs = decoded
        }
    }

    func add(_ catalog: OPDSCatalog) {
        guard OPDSCatalogRules.isSafe(credentialsURL: catalog.url, hasCredentials: catalog.hasCredentials) else { return }
        guard !catalogs.contains(where: { $0.url == catalog.url }) else { return }
        catalogs.append(catalog)
        persist()
    }

    func remove(id: UUID) {
        catalogs.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(catalogs) {
            defaults.set(data, forKey: "opds.catalogs.v1")
        }
    }
}

struct OPDSCatalog: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    var name: String
    var url: URL
    /// Credentials are stored in the Keychain; this only records whether they exist.
    var hasCredentials: Bool

    init(id: UUID = UUID(), name: String, url: URL, hasCredentials: Bool = false) {
        self.id = id
        self.name = name
        self.url = url
        self.hasCredentials = hasCredentials
    }

    var keychainAccount: String { "opds.catalog.\(id.uuidString)" }
}

enum OPDSClientError: LocalizedError {
    case insecureCredentials
    case badResponse
    case exceededSizeLimit

    var errorDescription: String? {
        switch self {
        case .insecureCredentials: return "账号密码只能通过 HTTPS 发送"
        case .badResponse: return "OPDS 服务返回了无法解析的内容"
        case .exceededSizeLimit: return "OPDS 页面超过大小限制"
        }
    }
}

/// Fetches OPDS feeds with optional Basic Auth. Credentials only travel over HTTPS.
enum OPDSClient {
    static let maximumFeedBytes = 8 * 1024 * 1024
    static let maximumDownloadBytes = 512 * 1024 * 1024

    static func fetchFeed(
        url: URL,
        username: String? = nil,
        password: String? = nil,
        session: URLSession = .shared
    ) async throws -> OPDSFeed {
        let hasCredentials = !(username ?? "").isEmpty || !(password ?? "").isEmpty
        guard OPDSCatalogRules.isSafe(credentialsURL: url, hasCredentials: hasCredentials) else {
            throw OPDSClientError.insecureCredentials
        }
        let (data, response) = try await session.data(for: authorizedRequest(url: url, username: username, password: password))
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OPDSClientError.badResponse
        }
        guard data.count <= maximumFeedBytes else { throw OPDSClientError.exceededSizeLimit }
        guard let feed = OPDSFeedParser.parse(data: data) else { throw OPDSClientError.badResponse }
        return feed
    }

    /// Downloads a book file with a hard size ceiling before committing it to the shelf.
    static func download(
        url: URL,
        username: String? = nil,
        password: String? = nil,
        expectedExtensions: Set<String>,
        session: URLSession = .shared
    ) async throws -> (data: Data, extension: String) {
        let hasCredentials = !(username ?? "").isEmpty || !(password ?? "").isEmpty
        guard OPDSCatalogRules.isSafe(credentialsURL: url, hasCredentials: hasCredentials) else {
            throw OPDSClientError.insecureCredentials
        }
        let ext = url.pathExtension.lowercased()
        guard expectedExtensions.contains(ext) else { throw OPDSClientError.badResponse }

        let (data, response) = try await session.data(for: authorizedRequest(url: url, username: username, password: password))
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OPDSClientError.badResponse
        }
        guard data.count <= maximumDownloadBytes, !data.isEmpty else { throw OPDSClientError.exceededSizeLimit }
        return (data, ext)
    }

    private static func authorizedRequest(url: URL, username: String?, password: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let username, !username.isEmpty, url.scheme?.lowercased() == "https" {
            let raw = "\(username):\(password ?? "")"
            if let encoded = raw.data(using: .utf8)?.base64EncodedString() {
                request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
            }
        }
        return request
    }
}
