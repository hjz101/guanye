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
        guard !catalogs.contains(where: { $0.id != catalog.id && $0.url == catalog.url }) else { return }
        if let index = catalogs.firstIndex(where: { $0.id == catalog.id }) { catalogs[index] = catalog }
        else { catalogs.append(catalog) }
        persist()
    }

    func remove(id: UUID) {
        if let catalog = catalogs.first(where: { $0.id == id }) {
            // An empty value deletes the Keychain item so removed catalogs leave no credentials behind.
            _ = KeychainHelper.save("", account: catalog.keychainAccount)
        }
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

/// Both parts of Basic Auth belong to the same stable catalog Keychain account.
struct OPDSCredentials: Codable, Sendable {
    let username: String
    let password: String

    static func read(for catalog: OPDSCatalog) throws -> OPDSCredentials? {
        guard catalog.hasCredentials else { return nil }
        switch KeychainHelper.read(account: catalog.keychainAccount) {
        case .value(let value):
            guard let data = value.data(using: .utf8), let credentials = try? JSONDecoder().decode(Self.self, from: data) else {
                throw OPDSClientError.credentialsUnavailable
            }
            return credentials
        case .notFound: throw OPDSClientError.credentialsUnavailable
        case .failure(let error): throw error
        }
    }

    func save(for catalog: OPDSCatalog) throws {
        let value = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        if case .failure(let error) = KeychainHelper.save(value, account: catalog.keychainAccount) { throw error }
    }
}

enum OPDSClientError: LocalizedError {
    case insecureCredentials
    case credentialsUnavailable
    case badResponse
    case exceededSizeLimit

    var errorDescription: String? {
        switch self {
        case .insecureCredentials: return "账号密码只能通过 HTTPS 发送"
        case .credentialsUnavailable: return "请重新填写并保存此书库的账号密码"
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
        credentialOrigin: URL? = nil,
        session: URLSession = .shared
    ) async throws -> OPDSFeed {
        let origin = credentialOrigin ?? url
        let (data, response) = try await requestData(url: url, username: username, password: password, credentialOrigin: origin, session: session)
        guard data.count <= maximumFeedBytes else { throw OPDSClientError.exceededSizeLimit }
        guard var feed = OPDSFeedParser.parse(data: data) else { throw OPDSClientError.badResponse }
        feed.sourceURL = response.url ?? url
        if let href = feed.searchDescription, let descriptionURL = URL(string: href, relativeTo: feed.sourceURL)?.absoluteURL,
           let (description, descriptionResponse) = try? await requestData(url: descriptionURL, username: username, password: password, credentialOrigin: origin, session: session),
           description.count <= maximumFeedBytes {
            feed.searchTemplate = OPDSOpenSearchParser.template(data: description, relativeTo: descriptionResponse.url ?? descriptionURL)
        }
        return feed
    }

    /// Streams a book file directly to a temporary file on disk, enforcing `maximumBytes`
    /// during transfer and on the final file so large books never spike RAM.
    static func downloadToFile(
        url: URL,
        username: String? = nil,
        password: String? = nil,
        credentialOrigin: URL? = nil,
        mediaType: String? = nil,
        expectedExtensions: Set<String>,
        maximumBytes: Int = maximumDownloadBytes,
        session: URLSession = .shared
    ) async throws -> (fileURL: URL, extension: String) {
        let pathExtension = url.pathExtension.lowercased()
        let declaredExtension = OPDSCatalogRules.fileExtension(mediaType: mediaType)
        guard declaredExtension != nil || OPDSCatalogRules.isGenericMediaType(mediaType) else { throw OPDSClientError.badResponse }
        let origin = credentialOrigin ?? url
        let hasCredentials = !(username ?? "").isEmpty || !(password ?? "").isEmpty
        guard OPDSCatalogRules.isSafe(credentialsURL: url, hasCredentials: hasCredentials) else { throw OPDSClientError.insecureCredentials }
        let request = authorizedRequest(url: url, username: username, password: password, credentialOrigin: origin)
        let delegate = OPDSRedirectDelegate(
            credentialOrigin: origin,
            authorization: request.value(forHTTPHeaderField: "Authorization"),
            maximumDownloadBytes: maximumBytes
        )
        let tempURL: URL
        let response: URLResponse
        do {
            (tempURL, response) = try await session.download(for: request, delegate: delegate)
        } catch {
            if delegate.didExceedSizeLimit {
                throw OPDSClientError.exceededSizeLimit
            }
            throw error
        }
        var committedURL: URL? = nil
        defer {
            if committedURL == nil {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }
        if delegate.didExceedSizeLimit {
            throw OPDSClientError.exceededSizeLimit
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OPDSClientError.badResponse
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0, fileSize <= Int64(maximumBytes) else {
            throw OPDSClientError.exceededSizeLimit
        }
        let responseType = http.value(forHTTPHeaderField: "Content-Type")
        let responseExtension = OPDSCatalogRules.fileExtension(mediaType: responseType)
        guard responseExtension != nil || OPDSCatalogRules.isGenericMediaType(responseType) else { throw OPDSClientError.badResponse }
        let fileExtension = http.value(forHTTPHeaderField: "Content-Disposition") == nil ? nil : http.suggestedFilename.map { URL(fileURLWithPath: $0).pathExtension.lowercased() }
        let knownFilenameExtension = fileExtension.flatMap { OPDSCatalogRules.supportedExtensions.contains($0) ? $0 : nil }
        let knownPathExtension = OPDSCatalogRules.supportedExtensions.contains(pathExtension) ? pathExtension : nil
        let candidates = [declaredExtension, responseExtension, knownFilenameExtension, knownPathExtension]
            .compactMap { $0 }.filter { !$0.isEmpty }
        guard let ext = candidates.first, expectedExtensions.contains(ext), candidates.allSatisfy({ $0 == ext }) else { throw OPDSClientError.badResponse }

        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        committedURL = destinationURL
        return (destinationURL, ext)
    }

    /// Downloads a book file with a hard size ceiling before committing it to the shelf.
    static func download(
        url: URL,
        username: String? = nil,
        password: String? = nil,
        credentialOrigin: URL? = nil,
        mediaType: String? = nil,
        expectedExtensions: Set<String>,
        maximumBytes: Int = maximumDownloadBytes,
        session: URLSession = .shared
    ) async throws -> (data: Data, extension: String) {
        let (fileURL, ext) = try await downloadToFile(
            url: url,
            username: username,
            password: password,
            credentialOrigin: credentialOrigin,
            mediaType: mediaType,
            expectedExtensions: expectedExtensions,
            maximumBytes: maximumBytes,
            session: session
        )
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return (data, ext)
    }

    private static func requestData(url: URL, username: String?, password: String?, credentialOrigin: URL, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let hasCredentials = !(username ?? "").isEmpty || !(password ?? "").isEmpty
        guard OPDSCatalogRules.isSafe(credentialsURL: url, hasCredentials: hasCredentials) else { throw OPDSClientError.insecureCredentials }
        let request = authorizedRequest(url: url, username: username, password: password, credentialOrigin: credentialOrigin)
        let delegate = OPDSRedirectDelegate(credentialOrigin: credentialOrigin, authorization: request.value(forHTTPHeaderField: "Authorization"))
        let (data, response) = try await session.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { throw OPDSClientError.badResponse }
        return (data, http)
    }

    private static func authorizedRequest(url: URL, username: String?, password: String?, credentialOrigin: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let username, url.scheme?.lowercased() == "https", OPDSCatalogRules.sameOrigin(url, credentialOrigin) {
            let raw = "\(username):\(password ?? "")"
            if let encoded = raw.data(using: .utf8)?.base64EncodedString() {
                request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
            }
        }
        return request
    }
}

final class OPDSRedirectDelegate: NSObject, URLSessionTaskDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    let credentialOrigin: URL
    let authorization: String?
    let maximumDownloadBytes: Int?
    private let lock = NSLock()
    private var _didExceedSizeLimit = false

    var didExceedSizeLimit: Bool {
        lock.withLock { _didExceedSizeLimit }
    }

    init(credentialOrigin: URL, authorization: String? = nil, maximumDownloadBytes: Int? = nil) {
        self.credentialOrigin = credentialOrigin
        self.authorization = authorization
        self.maximumDownloadBytes = maximumDownloadBytes
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var redirected = request
        if let url = request.url, url.scheme?.lowercased() == "https", OPDSCatalogRules.sameOrigin(url, credentialOrigin) {
            // URLSession may omit this header even when the redirect stays on the same origin.
            redirected.setValue(authorization, forHTTPHeaderField: "Authorization")
            completionHandler(redirected)
        } else {
            redirected.setValue(nil, forHTTPHeaderField: "Authorization")
            completionHandler(redirected)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let limit = maximumDownloadBytes else { return }
        if totalBytesWritten > Int64(limit)
            || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > Int64(limit)) {
            lock.withLock { _didExceedSizeLimit = true }
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Handled by the async `session.download(for:delegate:)` continuation.
    }
}
