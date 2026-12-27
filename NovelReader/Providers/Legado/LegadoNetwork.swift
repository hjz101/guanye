import Foundation

struct LegadoHTTPResponse: Sendable {
    let finalURL: String
    let body: String
    let statusCode: Int
    let headers: [String: String]
    let setCookies: [String]
    let cookieMap: [String: String]

    init(
        finalURL: String,
        body: String,
        statusCode: Int,
        headers: [String: String],
        setCookies: [String] = [],
        cookieMap: [String: String] = [:]
    ) {
        self.finalURL = finalURL
        self.body = body
        self.statusCode = statusCode
        self.headers = headers
        self.setCookies = setCookies
        self.cookieMap = cookieMap
    }
}

/// Parses Legado 3.0 URL specs (`url,{"method":"POST","body":"...","charset":"gbk","headers":{...}}`),
/// handles virtual `data:;base64,...` URLs, and performs HTTP requests with automatic CookieJar & UTF-8/GBK decoding.
enum LegadoNetwork {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 0)
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()
    private static let lowercaseHexBytes = Array("0123456789abcdef".utf8)
    private static let uppercaseHexBytes = Array("0123456789ABCDEF".utf8)
    private static let malformedBodyKeyRegex = try? NSRegularExpression(pattern: #""body"\s*:\s*""#)
    private static let malformedBodyNextKeyRegex = try? NSRegularExpression(pattern: #"\"\s*,\s*\"(?:headers|method|charset|type)\"\s*:"#)
    private nonisolated(unsafe) static let parsedHeaderCache: NSCache<NSString, NSDictionary> = {
        let cache = NSCache<NSString, NSDictionary>()
        cache.countLimit = 128
        return cache
    }()
    static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    struct RequestOption: Sendable {
        let method: String?
        let body: String?
        let charset: String?
        let headers: [String: String]?
        let webView: Bool
        let webJs: String?
        let webViewDelayTime: Int?

        init(
            method: String? = nil,
            body: String? = nil,
            charset: String? = nil,
            headers: [String: String]? = nil,
            webView: Bool = false,
            webJs: String? = nil,
            webViewDelayTime: Int? = nil
        ) {
            self.method = method
            self.body = body
            self.charset = charset
            self.headers = headers
            self.webView = webView
            self.webJs = webJs
            self.webViewDelayTime = webViewDelayTime
        }
    }

    static func fetch(
        urlSpec: String,
        baseUrl: String,
        sourceHeaderJSON: String? = nil,
        keyword: String = "",
        page: Int = 1,
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session,
        sourceKey: String,
        enabledCookieJar: Bool,
        concurrentRate: String? = nil,
        forceWebView: Bool = false,
        overrideWebJs: String? = nil,
        followRedirects: Bool = true
    ) async throws -> LegadoHTTPResponse {
        try Task.checkCancellation()
        let (rawURL, option) = parseURLSpec(urlSpec)

        // Handle virtual `data:;base64,...` URLs used by advanced Legado JS sources (no HTTP request).
        if rawURL.lowercased().hasPrefix("data:") {
            let hexPayload = decodeDataURLToHex(rawURL)
            return LegadoHTTPResponse(finalURL: rawURL, body: hexPayload, statusCode: 200, headers: [:])
        }

        try await LegadoConcurrentRateLimiter.shared.waitIfNeeded(sourceKey: sourceKey, concurrentRate: concurrentRate)

        let prepared = try buildURLRequest(
            rawURL: rawURL,
            option: option,
            baseUrl: baseUrl,
            sourceHeaderJSON: sourceHeaderJSON,
            keyword: keyword,
            page: page,
            store: store,
            sourceKey: sourceKey,
            enabledCookieJar: enabledCookieJar
        )
        let request = prepared.request
        if forceWebView || option?.webView == true {
            let js = overrideWebJs ?? option?.webJs
            return try await LegadoBackstageWebView.fetch(
                request: request,
                webJs: js,
                delayMs: option?.webViewDelayTime ?? 0,
                sourceKey: sourceKey,
                enabledCookieJar: enabledCookieJar,
                store: store
            )
        }
        let delegate = CookieRedirectDelegate(store: store, sourceKey: sourceKey, enabled: enabledCookieJar, initialURL: request.url!, explicitCookie: prepared.explicitCookie, followRedirects: followRedirects)
        let (data, response) = try await ProviderRequestLifetime.data(for: request, session: session, delegate: delegate)
        if data.count > maxResponseBytes {
            throw BookProviderError.networkError("响应体积超出 16 MB 限制")
        }
        return try processResponse(data: data, response: response, fallbackURL: request.url!, option: option, store: store, sourceKey: sourceKey, enabledCookieJar: enabledCookieJar)
    }

    static let maxResponseBytes = 16 * 1024 * 1024

    /// Reads only response headers; returns the final URL when the body is an audio/video stream so it is never buffered.
    static func probeMediaResponse(
        urlSpec: String, baseUrl: String, sourceHeaderJSON: String?, store: LegadoRuntimeStore,
        session: URLSession, sourceKey: String, enabledCookieJar: Bool
    ) async -> URL? {
        let (rawURL, option) = parseURLSpec(urlSpec)
        guard !rawURL.lowercased().hasPrefix("data:"),
              let prepared = try? buildURLRequest(rawURL: rawURL, option: option, baseUrl: baseUrl, sourceHeaderJSON: sourceHeaderJSON,
                                                  keyword: "", page: 1, store: store, sourceKey: sourceKey, enabledCookieJar: enabledCookieJar),
              let initialURL = prepared.request.url else { return nil }
        let delegate = CookieRedirectDelegate(store: store, sourceKey: sourceKey, enabled: enabledCookieJar, initialURL: initialURL, explicitCookie: prepared.explicitCookie)
        guard let (bytes, response) = try? await session.bytes(for: prepared.request, delegate: delegate) else { return nil }
        bytes.task.cancel()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        let mime = (http.mimeType ?? "").lowercased()
        guard mime.hasPrefix("audio/") || mime.hasPrefix("video/") || mime.contains("mpegurl") else { return nil }
        return http.url
    }

    /// Synchronous bridge for `java.ajax()` / `java.connect()` invoked on background JS worker threads.
    static func fetchSync(
        urlSpec: String,
        baseUrl: String,
        sourceHeaderJSON: String? = nil,
        keyword: String = "",
        page: Int = 1,
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session,
        sourceKey: String,
        enabledCookieJar: Bool,
        concurrentRate: String? = nil,
        followRedirects: Bool = true,
        includeLoginHeader: Bool = true,
        timeoutOverride: TimeInterval? = nil
    ) throws -> LegadoHTTPResponse {
        let execution = LegadoExecutor.current ?? LegadoExecution(timeout: 45)
        try execution.check()
        let (rawURL, option) = parseURLSpec(urlSpec)

        if rawURL.lowercased().hasPrefix("data:") {
            let hexPayload = decodeDataURLToHex(rawURL)
            return LegadoHTTPResponse(finalURL: rawURL, body: hexPayload, statusCode: 200, headers: [:])
        }

        try LegadoConcurrentRateLimiter.shared.waitIfNeededSync(sourceKey: sourceKey, concurrentRate: concurrentRate)

        let prepared = try buildURLRequest(
            rawURL: rawURL,
            option: option,
            baseUrl: baseUrl,
            sourceHeaderJSON: sourceHeaderJSON,
            keyword: keyword,
            page: page,
            store: store,
            sourceKey: sourceKey,
            enabledCookieJar: enabledCookieJar,
            includeLoginHeader: includeLoginHeader
        )
        var request = prepared.request
        let requestedTimeout = timeoutOverride.map { max(1.0, min($0, 45.0)) } ?? request.timeoutInterval
        request.timeoutInterval = min(requestedTimeout, execution.remaining)

        if option?.webView == true && !Thread.isMainThread {
            final class WebViewSyncBox: @unchecked Sendable {
                var response: LegadoHTTPResponse?
                var error: Error?
            }
            let box = WebViewSyncBox()
            let semaphore = DispatchSemaphore(value: 0)
            let reqCopy = request
            let webJs = option?.webJs
            let delayMs = option?.webViewDelayTime ?? 0
            let timeout = max(5.0, min(execution.remaining, 20.0))
            Task { @MainActor in
                do {
                    box.response = try await LegadoBackstageWebView.fetch(
                        request: reqCopy,
                        webJs: webJs,
                        delayMs: delayMs,
                        sourceKey: sourceKey,
                        enabledCookieJar: enabledCookieJar,
                        store: store,
                        timeoutSeconds: timeout
                    )
                } catch {
                    box.error = error
                }
                semaphore.signal()
            }
            try execution.wait(semaphore, maximum: 25)
            if let err = box.error { throw err }
            if let resp = box.response { return resp }
            throw BookProviderError.networkError("后台 WebView 未返回响应")
        }

        final class SyncResultBox: @unchecked Sendable {
            var data: Data?
            var response: URLResponse?
            var error: Error?
        }

        let box = SyncResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        let delegate = CookieRedirectDelegate(store: store, sourceKey: sourceKey, enabled: enabledCookieJar, initialURL: request.url!, explicitCookie: prepared.explicitCookie, followRedirects: followRedirects)
        let lease = execution.requestLifetime?.retain()
        let task = session.dataTask(with: request) { data, response, error in
            defer { withExtendedLifetime(lease) {} }
            box.data = data
            box.response = response
            box.error = error
            semaphore.signal()
        }
        task.delegate = delegate
        task.resume()
        defer { task.cancel() }
        try withExtendedLifetime(delegate) { try execution.wait(semaphore, maximum: 45) }
        if let err = box.error {
            throw err
        }
        guard let data = box.data, let response = box.response else {
            throw BookProviderError.networkError("未收到服务器响应")
        }
        if data.count > maxResponseBytes {
            throw BookProviderError.networkError("响应体积超出 16 MB 限制")
        }

        return try processResponse(data: data, response: response, fallbackURL: request.url!, option: option, store: store, sourceKey: sourceKey, enabledCookieJar: enabledCookieJar)
    }

    /// Legado encodes `data:;base64,<b64>` into lowercase hex bytes so scripts decode via `java.hexDecodeToString(result)`.
    static func decodeDataURLToHex(_ dataURL: String) -> String {
        guard let commaIdx = dataURL.firstIndex(of: ",") else { return "" }
        let meta = dataURL[..<commaIdx].lowercased()
        let payload = String(dataURL[dataURL.index(after: commaIdx)...])

        let rawBytes: Data
        if meta.contains(";base64") {
            let cleaned = payload.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespaces)
            rawBytes = Data(base64Encoded: cleaned) ?? Data(cleaned.utf8)
        } else {
            let unescaped = payload.removingPercentEncoding ?? payload
            rawBytes = Data(unescaped.utf8)
        }
        var out = [UInt8]()
        out.reserveCapacity(rawBytes.count * 2)
        let hex = Self.lowercaseHexBytes
        for byte in rawBytes {
            out.append(hex[Int(byte >> 4)])
            out.append(hex[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - Internal Helpers

    /// Reuses HTTP URL options and header precedence for a browser request. WebKit gets
    /// automatic cookies only by seeding its isolated store, preserving domain/path flags.
    static func mediaBrowserRequest(urlSpec: String, baseUrl: String, sourceHeaderJSON: String?,
                                    store: LegadoRuntimeStore, sourceKey: String, enabledCookieJar: Bool) throws -> URLRequest {
        let (url, option) = parseURLSpec(urlSpec)
        let prepared = try buildURLRequest(rawURL: url, option: option, baseUrl: baseUrl,
                                           sourceHeaderJSON: sourceHeaderJSON, keyword: "", page: 1,
                                           store: store, sourceKey: sourceKey, enabledCookieJar: enabledCookieJar)
        var request = prepared.request
        request.setValue(prepared.explicitCookie, forHTTPHeaderField: "Cookie")
        request.timeoutInterval = 15
        return request
    }

    private static func buildURLRequest(
        rawURL: String,
        option: RequestOption?,
        baseUrl: String,
        sourceHeaderJSON: String?,
        keyword: String,
        page: Int,
        store: LegadoRuntimeStore,
        sourceKey: String,
        enabledCookieJar: Bool,
        includeLoginHeader: Bool = true
    ) throws -> (request: URLRequest, explicitCookie: String?) {
        let charsetName = option?.charset?.lowercased() ?? "utf-8"
        let encodedKey = encodeKeyword(keyword, charset: charsetName)

        let interpolatedURL = rawURL
            .replacingOccurrences(of: "{{key}}", with: encodedKey)
            .replacingOccurrences(of: "{{page}}", with: "\(page)")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let targetURL = resolveURL(interpolatedURL, baseUrl: baseUrl) else {
            throw BookProviderError.networkError("无效的请求地址：\(interpolatedURL)")
        }
        guard WebArticleImporter.isAllowedBookSourceURL(targetURL, sourceBaseURL: sourceKey.isEmpty ? baseUrl : sourceKey) else {
            throw BookProviderError.networkError("已拦截不安全的本地回环或跨源内网请求：\(targetURL.host ?? "")")
        }

        var request = URLRequest(url: targetURL)
        request.httpShouldHandleCookies = false
        request.httpMethod = (option?.method ?? "GET").uppercased()
        request.timeoutInterval = 20
        request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")

        if let sourceHeaderJSON, let dict = parsedSourceHeaders(from: sourceHeaderJSON) {
            for (k, v) in dict {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }

        // Legado 3.0 merges JSON `loginHeader` (Authorization / X-API-Key / Cookie) above `source.header` and below per-request options.
        if includeLoginHeader && !sourceKey.isEmpty {
            let loginHeaders = store.getLoginHeaderMap(sourceKey: sourceKey)
            for (k, v) in loginHeaders {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }

        var explicitCookie = request.value(forHTTPHeaderField: "Cookie")
        // Inject stored cookies unless explicitly overridden by configured headers.
        let savedCookie = enabledCookieJar ? store.requestCookieHeader(for: targetURL.absoluteString, sourceKey: sourceKey) : ""
        if !savedCookie.isEmpty && request.value(forHTTPHeaderField: "Cookie") == nil {
            request.setValue(savedCookie, forHTTPHeaderField: "Cookie")
        }

        if let headers = option?.headers {
            for (k, v) in headers {
                if !v.isEmpty {
                    request.setValue(v, forHTTPHeaderField: k)
                    if k.caseInsensitiveCompare("Cookie") == .orderedSame { explicitCookie = v }
                }
            }
        }

        if let bodyTemplate = option?.body {
            let trimmedBody = bodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            let contentType = request.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            let isJSONBody = contentType.contains("json") || trimmedBody.hasPrefix("{") || trimmedBody.hasPrefix("[")
            let bodyKey = isJSONBody ? escapeJSONString(keyword) : encodedKey
            let interpolatedBody = bodyTemplate
                .replacingOccurrences(of: "{{key}}", with: bodyKey)
                .replacingOccurrences(of: "{{page}}", with: "\(page)")
            let isGBCharset = charsetName.contains("gb")
            if isGBCharset {
                let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
                request.httpBody = interpolatedBody.data(using: String.Encoding(rawValue: gbEnc)) ?? interpolatedBody.data(using: .utf8)
            } else {
                request.httpBody = interpolatedBody.data(using: .utf8)
            }
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                let csLabel = isGBCharset ? "GBK" : "UTF-8"
                if isJSONBody {
                    request.setValue("application/json; charset=\(csLabel)", forHTTPHeaderField: "Content-Type")
                } else {
                    request.setValue("application/x-www-form-urlencoded; charset=\(csLabel)", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        return (request, explicitCookie)
    }

    private static func processResponse(
        data: Data,
        response: URLResponse,
        fallbackURL: URL,
        option: RequestOption?,
        store: LegadoRuntimeStore,
        sourceKey: String,
        enabledCookieJar: Bool
    ) throws -> LegadoHTTPResponse {
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的 HTTP 响应")
        }
        let finalURL = http.url ?? fallbackURL
        if enabledCookieJar { store.captureResponseCookies(from: http, url: finalURL, sourceKey: sourceKey) }

        var headerMap: [String: String] = [:]
        var stringHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            let keyStr = "\(k)"
            let valStr = "\(v)"
            headerMap[keyStr.lowercased()] = valStr
            stringHeaders[keyStr] = valStr
        }

        let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: finalURL)
        let setCookies: [String]
        var cookieMap: [String: String] = [:]
        if !parsedCookies.isEmpty {
            setCookies = parsedCookies.map { "\($0.name)=\($0.value)" }
            for cookie in parsedCookies {
                cookieMap[cookie.name] = cookie.value
            }
        } else if let rawSetCookie = headerMap["set-cookie"], !rawSetCookie.isEmpty {
            setCookies = [rawSetCookie]
            for part in rawSetCookie.split(separator: ",") {
                let firstSegment = part.split(separator: ";").first.map(String.init) ?? ""
                if let eq = firstSegment.firstIndex(of: "=") {
                    let k = firstSegment[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                    let v = firstSegment[firstSegment.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !k.isEmpty { cookieMap[k] = v }
                }
            }
        } else {
            setCookies = []
        }

        let decodedBody = decodeResponseData(data, explicitCharset: option?.charset, response: http)
        AppDiagnosticLog.shared.debug(
            .legado,
            "HTTP \(option?.method?.uppercased() ?? "GET") \(finalURL.host ?? "unknown") -> \(http.statusCode) (\(data.count)B)"
        )
        return LegadoHTTPResponse(
            finalURL: finalURL.absoluteString,
            body: decodedBody,
            statusCode: http.statusCode,
            headers: headerMap,
            setCookies: setCookies,
            cookieMap: cookieMap
        )
    }

    private final class CookieRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let store: LegadoRuntimeStore
        let sourceKey: String
        let enabled: Bool
        let initialURL: URL
        let explicitCookie: String?
        let followRedirects: Bool
        init(store: LegadoRuntimeStore, sourceKey: String, enabled: Bool, initialURL: URL, explicitCookie: String?, followRedirects: Bool = true) {
            self.store = store
            self.sourceKey = sourceKey
            self.enabled = enabled
            self.initialURL = initialURL
            self.explicitCookie = explicitCookie
            self.followRedirects = followRedirects
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            if enabled, let url = response.url { store.captureResponseCookies(from: response, url: url, sourceKey: sourceKey) }
            guard followRedirects else {
                completionHandler(nil)
                return
            }
            var redirected = request
            redirected.httpShouldHandleCookies = false
            // Re-evaluate Domain/Path/Secure for every hop. A copied Cookie header must
            // never carry a host-only cookie to a redirected host or a different path.
            redirected.setValue(nil, forHTTPHeaderField: "Cookie")
            if let url = request.url {
                guard WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: sourceKey.isEmpty ? initialURL.absoluteString : sourceKey) else {
                    completionHandler(nil)
                    return
                }
                let initialPort = initialURL.port ?? (initialURL.scheme?.lowercased() == "https" ? 443 : 80)
                let targetPort = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
                let sameOrigin = initialURL.scheme?.lowercased() == url.scheme?.lowercased()
                    && initialURL.host?.lowercased() == url.host?.lowercased() && initialPort == targetPort
                if !sameOrigin || (initialURL.scheme?.lowercased() == "https" && url.scheme?.lowercased() != "https") {
                    for name in SameOriginAuthRedirectDelegate.credentialHeaders { redirected.setValue(nil, forHTTPHeaderField: name) }
                }
                let value = sameOrigin ? explicitCookie : nil
                let cookie = value ?? (enabled ? store.requestCookieHeader(for: url.absoluteString, sourceKey: sourceKey) : "")
                if !cookie.isEmpty { redirected.setValue(cookie, forHTTPHeaderField: "Cookie") }
            }
            completionHandler(redirected)
        }
    }

    static func parseURLSpec(_ spec: String) -> (url: String, option: RequestOption?) {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)

        // Find trailing `,{...}` JSON options safely (especially for `data:;base64,xxx,{"type":"..."}`)
        var searchStart = trimmed.startIndex
        if trimmed.lowercased().hasPrefix("data:"),
           let firstComma = trimmed.firstIndex(of: ",") {
            searchStart = trimmed.index(after: firstComma)
        }

        var candidateIndex = trimmed.range(of: ",{", range: searchStart..<trimmed.endIndex)?.lowerBound
        while let idx = candidateIndex {
            let afterComma = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = afterComma.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let method = json["method"] as? String
                let charset = json["charset"] as? String
                var bodyStr: String?
                if let s = json["body"] as? String {
                    bodyStr = s
                } else if let obj = json["body"], JSONSerialization.isValidJSONObject(obj),
                          let bData = try? JSONSerialization.data(withJSONObject: obj) {
                    bodyStr = String(data: bData, encoding: .utf8)
                }
                var headersMap: [String: String]?
                if let hDict = json["headers"] as? [String: Any] {
                    headersMap = hDict.mapValues { "\($0)" }
                } else if let hStr = json["headers"] as? String,
                          let hData = hStr.data(using: .utf8),
                          let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    headersMap = hDict.mapValues { "\($0)" }
                }
                let webViewFlag: Bool = {
                    if let b = json["webView"] as? Bool { return b }
                    if let i = json["webView"] as? Int { return i != 0 }
                    if let s = json["webView"] as? String { return s.lowercased() == "true" || s == "1" }
                    return false
                }()
                let webJs = json["webJs"] as? String
                let webViewDelayTime: Int? = {
                    if let i = json["webViewDelayTime"] as? Int { return i }
                    if let s = json["webViewDelayTime"] as? String { return Int(s) }
                    return nil
                }()
                let urlPart = String(trimmed[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (urlPart, RequestOption(method: method, body: bodyStr, charset: charset, headers: headersMap, webView: webViewFlag, webJs: webJs, webViewDelayTime: webViewDelayTime))
            }
            let nextStart = trimmed.index(after: idx)
            candidateIndex = trimmed.range(of: ",{", range: nextStart..<trimmed.endIndex)?.lowerBound
        }

        // Resilient fallback for JS scripts (e.g., NanoPlus httpTTS) that interpolate raw unescaped quotes
        // inside `"body":"text=他说"你好"&..."` before `,"headers":{...},"method":"POST"}`.
        if let firstOpt = trimmed.range(of: ",{", range: searchStart..<trimmed.endIndex) {
            let urlPart = String(trimmed[..<firstOpt.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawOpt = String(trimmed[trimmed.index(after: firstOpt.lowerBound)...])
            if let recovered = recoverMalformedBodyOption(rawOpt) {
                return (urlPart, recovered)
            }
        }

        return (trimmed, nil)
    }

    private static func parsedSourceHeaders(from jsonString: String) -> [String: String]? {
        let key = jsonString as NSString
        if let cached = parsedHeaderCache.object(forKey: key) as? [String: String] {
            return cached
        }
        guard let data = jsonString.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let normalized = raw.mapValues { "\($0)" }
        parsedHeaderCache.setObject(normalized as NSDictionary, forKey: key)
        return normalized
    }

    private static func recoverMalformedBodyOption(_ rawOpt: String) -> RequestOption? {
        let nsRaw = rawOpt as NSString
        guard let keyRegex = malformedBodyKeyRegex,
              let nextRegex = malformedBodyNextKeyRegex,
              let bodyMatch = keyRegex.firstMatch(in: rawOpt, range: NSRange(location: 0, length: nsRaw.length)),
              let bodyKey = Range(bodyMatch.range, in: rawOpt) else {
            return nil
        }
        // Locate the next top-level JSON field key after body (`","headers":` or `","method":` or `","charset":`)
        let tailStart = bodyMatch.range.location + bodyMatch.range.length
        let tailNSRange = NSRange(location: tailStart, length: nsRaw.length - tailStart)
        guard let nextMatch = nextRegex.firstMatch(in: rawOpt, range: tailNSRange),
              let nextKey = Range(nextMatch.range, in: rawOpt) else {
            return nil
        }
        let rawBodyValue = String(rawOpt[bodyKey.upperBound..<nextKey.lowerBound])
        let escapedBody = rawBodyValue
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")

        let repaired = String(rawOpt[..<bodyKey.upperBound]) + escapedBody + String(rawOpt[nextKey.lowerBound...])
        guard let data = repaired.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let method = json["method"] as? String
        let charset = json["charset"] as? String
        let bodyStr = json["body"] as? String
        var headersMap: [String: String]?
        if let hDict = json["headers"] as? [String: Any] {
            headersMap = hDict.mapValues { "\($0)" }
        }
        return RequestOption(method: method, body: bodyStr, charset: charset, headers: headersMap)
    }

    private static func resolveURL(_ raw: String, baseUrl: String) -> URL? {
        let lowerRaw = raw.lowercased()
        if lowerRaw.hasPrefix("http://") || lowerRaw.hasPrefix("https://") {
            return URL(string: raw) ?? encodeLooseURL(raw)
        }
        // Reject explicit non-HTTP(S) schemes (e.g. file://, javascript:, data:) before relative resolution.
        if let colon = raw.firstIndex(of: ":") {
            let prefix = raw[..<colon]
            if !prefix.isEmpty,
               prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }),
               !prefix.allSatisfy(\.isNumber) {
                return nil
            }
        }
        guard let base = URL(string: baseUrl),
              let scheme = base.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        if let direct = URL(string: raw, relativeTo: base)?.absoluteURL,
           let directScheme = direct.scheme?.lowercased(),
           directScheme == "http" || directScheme == "https" {
            return direct
        }
        if raw.hasPrefix("/"), let host = base.host {
            let portSuffix = base.port.map { ":\($0)" } ?? ""
            return encodeLooseURL("\(scheme)://\(host)\(portSuffix)\(raw)")
        }
        let sep = baseUrl.hasSuffix("/") ? "" : "/"
        return encodeLooseURL(baseUrl + sep + raw)
    }

    private static func encodeLooseURL(_ raw: String) -> URL? {
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.insert(charactersIn: "%")
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: encoded)
    }

    /// Encodes a query keyword as a *parameter value*: only ASCII unreserved bytes stay literal,
    /// every other byte is `%XX`. Reserving `&`, `=`, `+`, `#` would split the query into extra params,
    /// and classifying GBK bytes by Unicode (rather than escaping them raw) re-encoded them as UTF-8.
    private static func encodeKeyword(_ keyword: String, charset: String) -> String {
        let bytes: Data
        if charset.contains("gb") {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            bytes = keyword.data(using: String.Encoding(rawValue: gbEnc)) ?? Data(keyword.utf8)
        } else {
            bytes = Data(keyword.utf8)
        }
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 3)
        let hex = Self.uppercaseHexBytes
        for byte in bytes {
            // A-Z a-z 0-9 - . _ ~
            let isUnreserved = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || (byte >= 0x30 && byte <= 0x39) || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E
            if isUnreserved {
                out.append(byte)
            } else {
                // 空格与其他所有字节（含 GBK 高位字节）逐字节转 %XX，绝不经 String/Unicode 再分类。
                out.append(0x25)
                out.append(hex[Int(byte >> 4)])
                out.append(hex[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func escapeJSONString(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x22: out.append("\\\"")
            case 0x5C: out.append("\\\\")
            case 0x08: out.append("\\b")
            case 0x0C: out.append("\\f")
            case 0x0A: out.append("\\n")
            case 0x0D: out.append("\\r")
            case 0x09: out.append("\\t")
            case 0x00..<0x20:
                out.append(String(format: "\\u%04x", scalar.value))
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func decodeResponseData(_ data: Data, explicitCharset: String?, response: HTTPURLResponse) -> String {
        let headerCharset = explicitCharset?.lowercased()
            ?? response.textEncodingName?.lowercased()
            ?? ""

        let sniffedMetaGB: Bool = {
            if headerCharset.contains("gb") { return true }
            if headerCharset.contains("utf") { return false }
            let prefix = data.prefix(1024)
            let ascii = String(decoding: prefix, as: UTF8.self).lowercased()
            return ascii.contains("charset=gb") || ascii.contains("charset=\"gb") || ascii.contains("charset='gb")
        }()

        if sniffedMetaGB {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) {
                return s
            }
        }

        return (try? LocalTXTProvider.decodeText(from: data)) ?? ""
    }
}
