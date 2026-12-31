import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UIKit

/// 3-tier cover image loader (NSCache memory -> Caches/CoverImages disk -> URLSession with
/// Legado URL-option & anti-hotlink Referer/User-Agent support).
final class CoverImageCache: @unchecked Sendable {
    static let shared = CoverImageCache()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 240
        cache.totalCostLimit = 64 * 1024 * 1024 // 64 MB
        return cache
    }()

    /// Fast raw-key -> canonical-key map (`rawURL|referer` -> `cacheKey`) so 120Hz scrolling avoids
    /// `parseCoverRequest` JSON/URL work on cache hits WITHOUT pinning duplicate `UIImage` references
    /// that would defeat `memoryCache.totalCostLimit`.
    private let rawKeyToCanonicalCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 480
        return cache
    }()

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil // Managed explicitly on disk below
        return URLSession(configuration: config)
    }
    private let session: URLSession

    private let flights = SharedMediaFlights<UIImage?>()
    private let disk: MediaDiskStore
    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?

    let cacheDirectory: URL

    init(directory: URL? = nil, session: URLSession? = nil) {
        self.session = session ?? Self.makeSession()
        if let directory {
            self.cacheDirectory = directory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = base.appendingPathComponent("NovelReader/CoverImages", isDirectory: true)
        }
        disk = MediaDiskStore(directory: cacheDirectory) { $0.pathExtension == "img" }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.trimMemoryCache()
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.trimMemoryCache()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    func trimMemoryCache() {
        memoryCache.removeAllObjects()
        rawKeyToCanonicalCache.removeAllObjects()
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
              scheme == "http" || scheme == "https",
              WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: fallbackReferer) else {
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

        var request = URLRequest(url: url)
        for key in headers.keys.sorted() { request.setValue(headers[key], forHTTPHeaderField: key) }
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let effectiveHeaders = request.allHTTPHeaderFields ?? [:]
        return ParsedCoverRequest(url: url, headers: effectiveHeaders, cacheKey: mediaRequestKey(request))
    }

    // MARK: - Cache Lookup & Loading

    /// O(1) memory-only lookup safe for SwiftUI `body`: never parses JSON/URLs synchronously on miss.
    func memoryImage(for rawURL: String, referer: String? = nil) -> UIImage? {
        let fastKey = Self.rawLookupKey(rawURL, referer: referer)
        if let canonical = rawKeyToCanonicalCache.object(forKey: fastKey as NSString) {
            return memoryCache.object(forKey: canonical)
        }
        return nil
    }

    func loadImage(for rawURL: String, referer: String? = nil) async -> UIImage? {
        let fastKey = Self.rawLookupKey(rawURL, referer: referer)
        if let canonical = rawKeyToCanonicalCache.object(forKey: fastKey as NSString),
           let cached = memoryCache.object(forKey: canonical) {
            return cached
        }
        guard !Task.isCancelled, let parsed = Self.parseCoverRequest(rawURL, fallbackReferer: referer) else { return nil }
        let key = parsed.cacheKey
        if let cached = memoryCache.object(forKey: key as NSString) {
            rawKeyToCanonicalCache.setObject(key as NSString, forKey: fastKey as NSString)
            return cached
        }
        return try? await flights.value(for: key) { [self] token in
            try token.check()
            if let cached = memoryCache.object(forKey: key as NSString) {
                rawKeyToCanonicalCache.setObject(key as NSString, forKey: fastKey as NSString)
                return cached
            }
            let fileURL = diskURL(for: key)
            if let data = disk.read(fileURL) {
                if let image = Self.decode(data) {
                    try token.commit { storeInMemory(image, forKey: key, rawKey: fastKey) }
                    return image
                }
                try token.commit { disk.remove(fileURL) }
            }
            for stripReferer in [false, true] {
                try token.check()
                if let fetched = try await fetchRemoteImage(parsed: parsed, stripReferer: stripReferer, sourceBaseURL: referer) {
                    try token.commit {
                        _ = try? disk.write(fetched.data, to: fileURL)
                        storeInMemory(fetched.image, forKey: key, rawKey: fastKey)
                    }
                    return fetched.image
                }
            }
            return nil
        }
    }

    private static func rawLookupKey(_ rawURL: String, referer: String?) -> String {
        "\(rawURL)|\(referer ?? "")"
    }

    private static func decode(_ data: Data) -> UIImage? {
        // Downsample remote covers to 540px and pre-decode immediately so huge covers never thrash RAM or stutter scroll.
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 540
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    private func fetchRemoteImage(parsed: ParsedCoverRequest, stripReferer: Bool, sourceBaseURL: String?) async throws -> (image: UIImage, data: Data)? {
        guard let scheme = parsed.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              WebArticleImporter.isAllowedBookSourceURL(parsed.url, sourceBaseURL: sourceBaseURL) else {
            return nil
        }
        var request = URLRequest(url: parsed.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        for (key, value) in parsed.headers {
            if stripReferer && key.caseInsensitiveCompare("Referer") == .orderedSame { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }
        let redirectDelegate = WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: sourceBaseURL)
        do {
            let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
            try Task.checkCancellation()
            guard !redirectDelegate.didBlockRedirect else { return nil }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            guard !data.isEmpty, data.count <= 12 * 1024 * 1024, let image = Self.decode(data) else { return nil }
            try Task.checkCancellation()
            return (image, data)
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            return nil
        }
    }

    private func storeInMemory(_ image: UIImage, forKey key: String, rawKey: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
        rawKeyToCanonicalCache.setObject(key as NSString, forKey: rawKey as NSString)
    }

    func diskURL(for cacheKey: String) -> URL {
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).img")
    }

    // MARK: - Storage Accounting & Cleanup

    static let didChange = Notification.Name("NovelReader.CoverImageCache.didChange")

    func diskCacheSizeBytes() -> Int64 { disk.sizeBytes() }

    func clearCache() {
        flights.clear {
            memoryCache.removeAllObjects()
            rawKeyToCanonicalCache.removeAllObjects()
            disk.clear()
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

}

/// Drop-in cached replacement for SwiftUI `AsyncImage` on book covers.
struct CachedCoverImage<Placeholder: View>: View {
    let urlString: String?
    var referer: String? = nil
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var rawRequestKey: String {
        guard let urlString, !urlString.isEmpty else { return "" }
        return "\(urlString)|\(referer ?? "")"
    }

    private var activeImage: UIImage? {
        guard let urlString, !urlString.isEmpty else { return nil }
        let key = rawRequestKey
        if loadedKey == key, let loadedImage {
            return loadedImage
        }
        return CoverImageCache.shared.memoryImage(for: urlString, referer: referer)
    }

    var body: some View {
        let key = rawRequestKey
        Group {
            if let img = activeImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: key) {
            guard let urlString, !urlString.isEmpty else {
                loadedImage = nil
                loadedKey = ""
                return
            }
            if let mem = CoverImageCache.shared.memoryImage(for: urlString, referer: referer) {
                loadedImage = mem
                loadedKey = key
                return
            }
            let img = await CoverImageCache.shared.loadImage(for: urlString, referer: referer)
            guard !Task.isCancelled else { return }
            loadedImage = img
            loadedKey = key
        }
    }
}
