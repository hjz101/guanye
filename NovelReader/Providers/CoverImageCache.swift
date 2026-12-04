import CryptoKit
import Foundation
import SwiftUI
import UIKit

/// 3-tier cover image loader (NSCache memory -> Caches/CoverImages disk -> URLSession with
/// Legado URL-option & anti-hotlink Referer/User-Agent support).
final class CoverImageCache: @unchecked Sendable {
    static let shared = CoverImageCache()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 220
        cache.totalCostLimit = 64 * 1024 * 1024 // 64 MB
        return cache
    }()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil // Managed explicitly on disk below
        return URLSession(configuration: config)
    }()

    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    let cacheDirectory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.cacheDirectory = directory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = base.appendingPathComponent("NovelReader/CoverImages", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: - URL Normalization (handles Legado `,{"headers":{...}}` & `//host/...`)

    struct ParsedCoverRequest: Equatable, Sendable {
        let url: URL
        let headers: [String: String]
        let cacheKey: String
    }

    static func parseCoverRequest(_ raw: String, fallbackReferer: String? = nil) -> ParsedCoverRequest? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var urlPart = trimmed
        var headers: [String: String] = [:]

        // Legado 3.0 URL option syntax: "https://host/cover.jpg,{\"headers\":{\"Referer\":\"...\"}}"
        if let commaRange = trimmed.range(of: ",{") {
            let candidateURL = String(trimmed[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let jsonPart = String(trimmed[trimmed.index(after: commaRange.lowerBound)...])
            if let data = jsonPart.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                urlPart = candidateURL
                if let rawHeaders = obj["headers"] as? [String: Any] {
                    for (k, v) in rawHeaders {
                        headers[k] = String(describing: v)
                    }
                } else if let headerStr = obj["headers"] as? String,
                          let hData = headerStr.data(using: .utf8),
                          let hObj = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    for (k, v) in hObj {
                        headers[k] = String(describing: v)
                    }
                }
            }
        }

        if urlPart.hasPrefix("//") {
            urlPart = "https:" + urlPart
        }

        guard let url = URL(string: urlPart)
            ?? urlPart.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let hasUA = headers.keys.contains { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }
        if !hasUA {
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }

        let hasReferer = headers.keys.contains { $0.caseInsensitiveCompare("Referer") == .orderedSame }
        if !hasReferer {
            if let fallbackReferer, !fallbackReferer.isEmpty {
                headers["Referer"] = fallbackReferer
            } else if let host = url.host {
                headers["Referer"] = "\(scheme)://\(host)/"
            }
        }

        return ParsedCoverRequest(url: url, headers: headers, cacheKey: url.absoluteString)
    }

    // MARK: - Cache Lookup & Loading

    func memoryImage(for rawURL: String) -> UIImage? {
        guard let parsed = Self.parseCoverRequest(rawURL) else { return nil }
        return memoryCache.object(forKey: parsed.cacheKey as NSString)
    }

    func loadImage(for rawURL: String, referer: String? = nil) async -> UIImage? {
        guard let parsed = Self.parseCoverRequest(rawURL, fallbackReferer: referer) else { return nil }
        let key = parsed.cacheKey

        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }

        // Deduplicate concurrent fetches for the same URL
        let existingTask: Task<UIImage?, Never>? = lock.withLock { inFlight[key] }
        if let existingTask {
            return await existingTask.value
        }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            defer {
                self.lock.withLock { _ = self.inFlight.removeValue(forKey: key) }
            }

            let fileURL = self.diskURL(for: key)

            // 1. Disk hit
            if let data = try? Data(contentsOf: fileURL),
               let img = UIImage(data: data) {
                self.storeInMemory(img, forKey: key)
                return img
            }

            // 2. Network fetch (with anti-hotlink headers; retry once without Referer on 403/decode fail)
            if let fetched = await self.fetchRemoteImage(parsed: parsed, stripReferer: false) {
                try? fetched.data.write(to: fileURL, options: .atomic)
                self.storeInMemory(fetched.image, forKey: key)
                return fetched.image
            }

            if let retry = await self.fetchRemoteImage(parsed: parsed, stripReferer: true) {
                try? retry.data.write(to: fileURL, options: .atomic)
                self.storeInMemory(retry.image, forKey: key)
                return retry.image
            }

            return nil
        }

        lock.withLock { inFlight[key] = task }
        return await task.value
    }

    private func fetchRemoteImage(parsed: ParsedCoverRequest, stripReferer: Bool) async -> (image: UIImage, data: Data)? {
        var request = URLRequest(url: parsed.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in parsed.headers {
            if stripReferer && k.caseInsensitiveCompare("Referer") == .orderedSame { continue }
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard !data.isEmpty, data.count <= 12 * 1024 * 1024, let img = UIImage(data: data) else {
                return nil
            }
            return (img, data)
        } catch {
            return nil
        }
    }

    private func storeInMemory(_ image: UIImage, forKey key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }

    func diskURL(for cacheKey: String) -> URL {
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).img")
    }

    // MARK: - Storage Accounting & Cleanup

    func diskCacheSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
}

/// Drop-in cached replacement for SwiftUI `AsyncImage` on book covers.
struct CachedCoverImage<Placeholder: View>: View {
    let urlString: String?
    var referer: String? = nil
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var activeImage: UIImage? {
        guard let urlString, !urlString.isEmpty else { return nil }
        if loadedKey == urlString, let loadedImage {
            return loadedImage
        }
        return CoverImageCache.shared.memoryImage(for: urlString)
    }

    var body: some View {
        Group {
            if let img = activeImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: urlString ?? "") {
            guard let urlString, !urlString.isEmpty else {
                loadedImage = nil
                loadedKey = ""
                return
            }
            if let mem = CoverImageCache.shared.memoryImage(for: urlString) {
                loadedImage = mem
                loadedKey = urlString
                return
            }
            let img = await CoverImageCache.shared.loadImage(for: urlString, referer: referer)
            guard !Task.isCancelled else { return }
            loadedImage = img
            loadedKey = urlString
        }
    }
}
