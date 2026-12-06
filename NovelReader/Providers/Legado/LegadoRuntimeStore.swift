import CryptoKit
import Foundation
import Observation

/// Thread-safe persistent store for Legado 3.0 cookies, cache, source variables, and login credentials.
final class LegadoRuntimeStore: @unchecked Sendable {
    static let shared = LegadoRuntimeStore()

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var memoryCache: [String: String] = [:]

    private enum Prefix {
        static let cookie = "legado.cookie."
        static let cookieV2 = "legado.cookie2."
        static let variable = "legado.sourceVar."
        static let runtimeVar = "legado.runtimeVar."
        static let bookVariable = "legado.bookVar."
        static let diskCache = "legado.diskCache."
        static let deviceID = "legado.deviceID"
        static let loginKeychain = "legado.loginInfo."
        static let loginHeaderKeychain = "legado.loginHeader."
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Device Identity (app-scoped random UUID, no hardware ID tracking)

    var deviceID: String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = defaults.string(forKey: Prefix.deviceID), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(generated, forKey: Prefix.deviceID)
        return generated
    }

    // MARK: - Source Variable & Login Info

    func getSourceVariable(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return defaults.string(forKey: Prefix.variable + normalizedKey(sourceKey)) ?? ""
    }

    func setSourceVariable(_ value: String, sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(value, forKey: Prefix.variable + normalizedKey(sourceKey))
    }

    /// Persists `java.put(key, value)` / `java.get(key)` per source so flags like `java.put("dev", "ios")`
    /// written during `ruleToc` remain available later when `ruleContent` executes.
    func putSourceRuntimeVar(sourceKey: String, key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(value, forKey: Prefix.runtimeVar + normalizedKey(sourceKey + "::" + key))
    }

    func getSourceRuntimeVar(sourceKey: String, key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return defaults.string(forKey: Prefix.runtimeVar + normalizedKey(sourceKey + "::" + key)) ?? ""
    }

    func getLoginInfoJSON(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return KeychainHelper.read(account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    func getLoginInfoMap(sourceKey: String) -> [String: String] {
        let raw = getLoginInfoJSON(sourceKey: sourceKey)
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (k, v) in dict {
            result[k] = "\(v)"
        }
        return result
    }

    func putLoginInfo(_ json: String, sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        KeychainHelper.save(json, account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    func removeLoginInfo(sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        KeychainHelper.save("", account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    func getLoginHeader(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return KeychainHelper.read(account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    func putLoginHeader(_ header: String, sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        KeychainHelper.save(header, account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    func removeLoginHeader(sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        KeychainHelper.save("", account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    // MARK: - Book Variable

    func getBookVariable(bookKey: String, key: String? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let raw = defaults.string(forKey: Prefix.bookVariable + normalizedKey(bookKey)) ?? ""
        guard let key, !key.isEmpty else { return raw }
        if let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let val = dict[key] {
            return "\(val)"
        }
        return ""
    }

    func setBookVariable(_ value: String, bookKey: String, key: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let storageKey = Prefix.bookVariable + normalizedKey(bookKey)
        guard let key, !key.isEmpty else {
            defaults.set(value, forKey: storageKey)
            return
        }
        var dict: [String: Any] = [:]
        if let raw = defaults.string(forKey: storageKey),
           let data = raw.data(using: .utf8),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = existing
        }
        dict[key] = value
        if let encoded = try? JSONSerialization.data(withJSONObject: dict),
           let str = String(data: encoded, encoding: .utf8) {
            defaults.set(str, forKey: storageKey)
        }
    }

    // MARK: - Cookie Store

    /// Cookies are scoped by book source: a source can no longer read or inject another source's session.
    func getCookie(for urlString: String, sourceKey: String? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        return cookieValueLocked(for: urlString, sourceKey: sourceKey)
    }

    private func cookieValueLocked(for urlString: String, sourceKey: String?) -> String {
        let domainKey = cookieDomainKey(for: urlString)
        let prefix = cookiePrefix(for: sourceKey)
        return defaults.string(forKey: prefix + domainKey) ?? ""
    }

    func setCookie(_ cookieString: String, for urlString: String, sourceKey: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let domainKey = cookieDomainKey(for: urlString)
        let prefix = cookiePrefix(for: sourceKey)
        let merged = mergeCookieHeader(
            existing: defaults.string(forKey: prefix + domainKey) ?? "",
            incoming: cookieString
        )
        defaults.set(merged, forKey: prefix + domainKey)
    }

    func replaceCookie(_ cookieString: String, for urlString: String, sourceKey: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let domainKey = cookieDomainKey(for: urlString)
        defaults.set(cookieString, forKey: cookiePrefix(for: sourceKey) + domainKey)
    }

    func removeCookie(for urlString: String, sourceKey: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let domainKey = cookieDomainKey(for: urlString)
        defaults.removeObject(forKey: cookiePrefix(for: sourceKey) + domainKey)
    }

    private func cookiePrefix(for sourceKey: String?) -> String {
        guard let sourceKey, !sourceKey.isEmpty else { return Prefix.cookieV2 }
        return Prefix.cookieV2 + normalizedKey(sourceKey) + "."
    }

    func getCookieValue(for urlString: String, key: String, sourceKey: String? = nil) -> String {
        let cookieStr = getCookie(for: urlString, sourceKey: sourceKey)
        for pair in cookieStr.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            if k == key {
                return String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    func captureResponseCookies(from response: HTTPURLResponse, url: URL, sourceKey: String? = nil) {
        guard let headers = response.allHeaderFields as? [String: String] else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        guard !cookies.isEmpty else { return }
        // HttpOnly cookies are valid for requests but must not be exposed to JS callers.
        let headerString = cookies.filter { !$0.isHTTPOnly }
            .map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        guard !headerString.isEmpty else { return }
        setCookie(headerString, for: url.absoluteString, sourceKey: sourceKey)
    }

    // MARK: - Memory & Disk Cache

    func putMemory(key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        memoryCache[key] = value
    }

    func getFromMemory(key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return memoryCache[key] ?? ""
    }

    func deleteMemory(key: String) {
        lock.lock()
        defer { lock.unlock() }
        memoryCache.removeValue(forKey: key)
    }

    func putDiskCache(key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(value, forKey: Prefix.diskCache + normalizedKey(key))
    }

    func getDiskCache(key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return defaults.string(forKey: Prefix.diskCache + normalizedKey(key)) ?? ""
    }

    func deleteDiskCache(key: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Prefix.diskCache + normalizedKey(key))
    }

    // MARK: - Helpers

    private func normalizedKey(_ raw: String) -> String {
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func cookieDomainKey(for urlString: String) -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host?.lowercased(), !host.isEmpty {
            return host
        }
        if let url = URL(string: "https://" + trimmed), let host = url.host?.lowercased(), !host.isEmpty {
            return host
        }
        return trimmed.lowercased()
    }

    private func mergeCookieHeader(existing: String, incoming: String) -> String {
        var map: [String: String] = [:]
        var order: [String] = []
        let ignoredAttrs: Set<String> = ["path", "domain", "expires", "max-age", "httponly", "secure", "samesite", "priority"]

        func ingest(_ raw: String) {
            for part in raw.split(separator: ";") {
                let item = part.trimmingCharacters(in: .whitespaces)
                guard let eq = item.firstIndex(of: "=") else { continue }
                let k = String(item[..<eq]).trimmingCharacters(in: .whitespaces)
                let v = String(item[item.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty, !ignoredAttrs.contains(k.lowercased()) else { continue }
                if map[k] == nil { order.append(k) }
                map[k] = v
            }
        }

        ingest(existing)
        ingest(incoming)
        return order.compactMap { k in map[k].map { "\(k)=\($0)" } }.joined(separator: "; ")
    }
}

// MARK: - UI Bridge (Toast, Logs, WKWebView Browser Requests)

struct LegadoBrowserRequest: Identifiable, Sendable {
    let id = UUID()
    let url: String
    let title: String
    let htmlContent: String?
    /// Book source whose cookies this browser session belongs to.
    var sourceKey: String? = nil
}

struct LegadoBrowserResult: Sendable {
    let url: String
    let body: String
}

@Observable
@MainActor
final class LegadoUIBridge {
    static let shared = LegadoUIBridge()

    var toastMessage: String?
    var recentLogs: [String] = []
    var activeBrowserRequest: LegadoBrowserRequest?

    private var toastDismissTask: Task<Void, Never>?
    private var browserCompletion: ((LegadoBrowserResult) -> Void)?
    private var activeBrowserRequestID: Int?
    private var browserRequestID = 0

    func showToast(_ message: String, long: Bool = false) {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        toastMessage = cleaned
        appendLog("[Toast] \(cleaned)")

        toastDismissTask?.cancel()
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(long ? 4.0 : 2.5))
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    func appendLog(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentLogs.append(trimmed)
        if recentLogs.count > 120 {
            recentLogs.removeFirst(recentLogs.count - 120)
        }
    }

    func clearLogs() {
        recentLogs.removeAll()
    }

    func openBrowser(url: String, title: String, htmlContent: String? = nil, sourceKey: String? = nil, onComplete: ((LegadoBrowserResult) -> Void)? = nil) -> Int {
        browserRequestID += 1
        let requestID = browserRequestID
        // Only one browser request is visible at a time. Superseding a request invalidates
        // its callback so a stale waiter cannot receive another request's result.
        browserCompletion = onComplete
        activeBrowserRequestID = requestID
        activeBrowserRequest = LegadoBrowserRequest(url: url, title: title, htmlContent: htmlContent, sourceKey: sourceKey)
        return requestID
    }

    /// Cancels a pending await callback when its JS waiter times out.
    func cancelBrowserRequest(_ requestID: Int) {
        guard activeBrowserRequestID == requestID else { return }
        browserCompletion = nil
        activeBrowserRequestID = nil
        activeBrowserRequest = nil
    }

    func finishBrowser(result: LegadoBrowserResult) {
        let cb = browserCompletion
        browserCompletion = nil
        activeBrowserRequestID = nil
        activeBrowserRequest = nil
        cb?(result)
    }
}
