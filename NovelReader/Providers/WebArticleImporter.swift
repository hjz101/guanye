import Darwin
import Foundation
import SwiftData
import SwiftSoup

/// Clean structured output from pure-Swift HTML Readability extraction.
struct ExtractedWebArticle: Equatable, Sendable {
    let title: String
    let author: String
    let siteName: String
    let sourceURL: String
    let excerpt: String
    let bodyText: String
    let wordCount: Int
    let coverImageURL: String?
}

/// Pure-Swift Readability HTML extractor powered by `SwiftSoup`.
/// Handles blogs, news, Substack, Medium, and WeChat (`mp.weixin.qq.com`) long-form articles.
enum WebArticleExtractor {
    enum ExtractionError: LocalizedError {
        case invalidURL
        case blockedHost
        case networkFailure(String)
        case emptyContent

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "请输入有效的 http:// 或 https:// 文章链接。"
            case .blockedHost:
                return "不支持抓取本机或内网地址。"
            case .networkFailure(let detail):
                return "网页抓取失败：\(detail)"
            case .emptyContent:
                return "未能从该网页提取到有效正文，可能是需要登录或纯动态渲染页面。"
            }
        }
    }

    private static let noiseSelectors = [
        "script", "style", "noscript", "iframe", "svg", "canvas", "form",
        "nav", "footer", "aside", "header",
        "[aria-hidden=true]", "[hidden]",
        ".sidebar", ".comments", "#comments", ".comment-list",
        ".advertisement", ".ads", ".ad-banner", ".related-posts", ".recommend",
        ".share-buttons", ".social-share", ".copyright-notice"
    ]

    private static let explicitContentSelectors = [
        "#js_content",
        ".rich_media_content",
        "article",
        "main",
        "[role=main]",
        ".article-content",
        ".post-content",
        ".entry-content",
        ".markdown-body",
        "#article-content",
        "#content"
    ]

    static func extract(html: String, sourceURL: URL) throws -> ExtractedWebArticle {
        let doc = try SwiftSoup.parse(html, sourceURL.absoluteString)

        let rawTitle = extractTitle(from: doc, sourceURL: sourceURL)
        let siteName = extractMeta(doc, selectors: [
            "meta[property=og:site_name]",
            "meta[name=application-name]"
        ]) ?? (sourceURL.host ?? "网页长文")
        let author = extractMeta(doc, selectors: [
            "meta[name=author]",
            "meta[property=article:author]",
            "meta[name=twitter:creator]"
        ]) ?? (try? doc.select("#js_name, .rich_media_meta_nickname, .author-name, [rel=author]").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? siteName
        let coverURL = extractMeta(doc, selectors: [
            "meta[property=og:image]",
            "meta[name=twitter:image]"
        ])

        // Strip boilerplate before scoring candidates.
        for selector in noiseSelectors {
            if let nodes = try? doc.select(selector) {
                _ = try? nodes.remove()
            }
        }

        let bestNode = selectMainContentElement(in: doc)
        let paragraphs = extractCleanParagraphs(from: bestNode ?? doc.body())
        let body = paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)

        let nonWhitespaceCount = body.filter { !$0.isWhitespace && !$0.isNewline }.count
        guard nonWhitespaceCount >= 40 else {
            throw ExtractionError.emptyContent
        }

        let excerpt = String(paragraphs.first(where: { $0.count >= 16 })?.prefix(140) ?? body.prefix(140))

        return ExtractedWebArticle(
            title: rawTitle,
            author: author,
            siteName: siteName,
            sourceURL: sourceURL.absoluteString,
            excerpt: excerpt,
            bodyText: body,
            wordCount: nonWhitespaceCount,
            coverImageURL: coverURL
        )
    }

    private static func extractTitle(from doc: Document, sourceURL: URL) -> String {
        let candidates: [String?] = [
            extractMeta(doc, selectors: ["meta[property=og:title]", "meta[name=twitter:title]"]),
            try? doc.select("#activity-name, h1.rich_media_title, article h1, main h1, h1").first()?.text(),
            try? doc.title()
        ]
        for raw in candidates {
            guard let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else { continue }
            // Strip common "Article Title - SiteName" / "Article Title | SiteName" suffixes when long enough.
            for sep in [" - ", " | ", " — ", " _ "] {
                if let range = clean.range(of: sep, options: .backwards) {
                    let prefix = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if prefix.count >= 4 {
                        return prefix
                    }
                }
            }
            return clean
        }
        return sourceURL.host ?? "网页长文"
    }

    private static func extractMeta(_ doc: Document, selectors: [String]) -> String? {
        for sel in selectors {
            if let content = try? doc.select(sel).first()?.attr("content").trimmingCharacters(in: .whitespacesAndNewlines),
               !content.isEmpty {
                return content
            }
        }
        return nil
    }

    private static func selectMainContentElement(in doc: Document) -> Element? {
        // 1. Check high-confidence semantic & platform selectors first.
        var bestExplicit: (element: Element, score: Double)?
        for sel in explicitContentSelectors {
            guard let elements = try? doc.select(sel) else { continue }
            for el in elements.array() {
                let s = scoreCandidate(el)
                if s >= 120, s > (bestExplicit?.score ?? 0) {
                    bestExplicit = (el, s)
                }
            }
            if bestExplicit != nil && (sel == "#js_content" || sel == ".rich_media_content" || sel == "article") {
                return bestExplicit?.element
            }
        }
        if let bestExplicit {
            return bestExplicit.element
        }

        // 2. Fallback: score all `div` and `section` containers by text & paragraph density.
        var bestFallback: (element: Element, score: Double)?
        if let blocks = try? doc.select("div, section") {
            for el in blocks.array() {
                let s = scoreCandidate(el)
                if s > (bestFallback?.score ?? 0) {
                    bestFallback = (el, s)
                }
            }
        }
        return bestFallback?.element ?? doc.body()
    }

    private static func scoreCandidate(_ element: Element) -> Double {
        guard let text = try? element.text().trimmingCharacters(in: .whitespacesAndNewlines),
              text.count >= 60 else {
            return 0
        }
        let paragraphs = (try? element.select("p").array().count) ?? 0
        let linksTextLen = ((try? element.select("a").text()) ?? "").count
        let linkDensity = Double(linksTextLen) / Double(max(1, text.count))
        if linkDensity > 0.45 { return 0 }

        var punctuationCount = 0
        for ch in text {
            if ch == "，" || ch == "。" || ch == "、" || ch == "；" || ch == "," || ch == "." || ch == ";" {
                punctuationCount += 1
            }
        }
        return Double(min(text.count, 8_000)) * (1.0 - linkDensity) + Double(punctuationCount * 12) + Double(paragraphs * 20)
    }

    private static func extractCleanParagraphs(from root: Element?) -> [String] {
        guard let root else { return [] }
        var lines: [String] = []
        var seen = Set<String>()

        func appendLine(_ raw: String) {
            let collapsed = raw
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard collapsed.count >= 2 else { return }
            if seen.insert(collapsed).inserted {
                lines.append(collapsed)
            }
        }

        if let blocks = try? root.select("p, h2, h3, h4, blockquote, li, pre") {
            for block in blocks.array() {
                // Skip container elements that wrap other block elements we will visit individually.
                if let nestedP = try? block.select("p"), nestedP.size() > 1 {
                    continue
                }
                if let text = try? block.text() {
                    appendLine(text)
                }
            }
        }

        if lines.count < 2, let rawText = try? root.text() {
            for part in rawText.components(separatedBy: CharacterSet.newlines) {
                appendLine(part)
            }
        }

        return lines
    }
}

/// Fetches, cleans, and persists a web article as a native local TXT book under "稍后阅读".
enum WebArticleImporter {
    /// Extracts the first `http://` or `https://` URL embedded inside arbitrary clipboard/share text.
    static func extractFirstHTTPURL(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for match in detector.matches(in: trimmed, options: [], range: range) {
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                continue
            }
            return url.absoluteString
        }
        return nil
    }

    final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var _didBlockRedirect = false
        private let additionalURLValidator: (@Sendable (URL) -> Bool)?

        init(additionalURLValidator: (@Sendable (URL) -> Bool)? = nil) {
            self.additionalURLValidator = additionalURLValidator
            super.init()
        }

        var didBlockRedirect: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _didBlockRedirect
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            let extraAllowed = request.url.map { additionalURLValidator?($0) ?? true } ?? false
            guard let targetURL = request.url,
                  WebArticleImporter.isSafePublicURL(targetURL),
                  extraAllowed else {
                lock.lock()
                _didBlockRedirect = true
                lock.unlock()
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private static func isLoopbackOrLinkLocalIPv4(_ addr: in_addr) -> Bool {
        let ip = UInt32(bigEndian: addr.s_addr)
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF
        if b0 == 0 { return true }                       // 0.0.0.0/8 unspecified
        if b0 == 127 { return true }                     // 127.0.0.0/8 loopback
        if b0 == 169 && b1 == 254 { return true }        // 169.254.0.0/16 link-local
        if b0 >= 224 { return true }                     // 224.0.0.0/4 multicast + reserved/broadcast
        return false
    }

    private static func isBlockedIPv4(_ addr: in_addr) -> Bool {
        if isLoopbackOrLinkLocalIPv4(addr) { return true }
        let ip = UInt32(bigEndian: addr.s_addr)
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF
        if b0 == 10 { return true }                      // 10.0.0.0/8 private
        if b0 == 100 && (b1 & 0xC0) == 64 { return true } // 100.64.0.0/10 CGNAT
        if b0 == 172 && (16...31).contains(b1) { return true } // 172.16.0.0/12 private
        if b0 == 192 && b1 == 168 { return true }        // 192.168.0.0/16 private
        if b0 == 198 && (b1 == 18 || b1 == 19) { return true } // 198.18.0.0/15 benchmark
        return false
    }

    private static func isLoopbackOrLinkLocalIPv6(_ addr: in6_addr) -> Bool {
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return true }
        if bytes.allSatisfy({ $0 == 0 }) { return true } // :: unspecified
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true } // ::1 loopback
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true } // fe80::/10 link-local
        if bytes[0] == 0xFF { return true }              // ff00::/8 multicast
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            var mapped = in_addr()
            mapped.s_addr = (UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16 | UInt32(bytes[14]) << 8 | UInt32(bytes[15])).bigEndian
            return isLoopbackOrLinkLocalIPv4(mapped)
        }
        // 64:ff9b::/96 NAT64 embedding
        if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B && bytes[4..<12].allSatisfy({ $0 == 0 }) {
            return true
        }
        return false
    }

    private static func isBlockedIPv6(_ addr: in6_addr) -> Bool {
        if isLoopbackOrLinkLocalIPv6(addr) { return true }
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return true }
        if (bytes[0] & 0xFE) == 0xFC { return true }     // fc00::/7 private ULA
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            return true                                  // ::ffff:0:0/96 IPv4-mapped IPv6
        }
        return false
    }

    private static func normalizedHost(from url: URL) -> String? {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let percentIdx = host.firstIndex(of: "%") {
            host = String(host[..<percentIdx])
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host.isEmpty ? nil : host
    }

    private static func looksLikeNumericOrHexIPv4Literal(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        return labels.allSatisfy { label in
            guard !label.isEmpty else { return false }
            if label.hasPrefix("0x") {
                return label.dropFirst(2).allSatisfy(\.isHexDigit) && label.count > 2
            }
            return label.allSatisfy(\.isNumber)
        }
    }

    private static func isCanonicalDecimalIPv4Literal(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return false
            }
            if part.count > 1 && part.first == "0" {
                return false
            }
            guard let val = Int(part), (0...255).contains(val) else {
                return false
            }
        }
        return true
    }

    static func isSafePublicURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = normalizedHost(from: url) else {
            return false
        }
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa") {
            return false
        }
        if looksLikeNumericOrHexIPv4Literal(host) && !isCanonicalDecimalIPv4Literal(host) {
            return false
        }
        var v4 = in_addr()
        if host.withCString({ Darwin.inet_pton(AF_INET, $0, &v4) }) == 1 && isBlockedIPv4(v4) {
            return false
        }
        if host.withCString({ Darwin.inet_aton($0, &v4) }) == 1 && isBlockedIPv4(v4) {
            return false
        }
        var v6 = in6_addr()
        if host.withCString({ Darwin.inet_pton(AF_INET6, $0, &v6) }) == 1 {
            return !isBlockedIPv6(v6)
        }
        return true
    }

    /// SSRF policy for Legado book sources & headless WebViews:
    /// - Always rejects loopback (`127/8`, `::1`, `localhost`), unspecified (`0/8`, `::`), link-local (`169.254/16`, `fe80::/10`), multicast, and NAT64.
    /// - Rejects private LAN hosts (`10/8`, `172.16/12`, `192.168/16`, `.local`) UNLESS the user's configured `sourceBaseURL`
    ///   explicitly targets that exact same private host (preserving self-hosted Calibre/Komga/Reader3 LAN servers).
    static func isAllowedBookSourceURL(_ url: URL, sourceBaseURL: String?) -> Bool {
        if isSafePublicURL(url) { return true }
        guard let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let targetHost = normalizedHost(from: url) else {
            return false
        }
        if targetHost == "localhost" || targetHost.hasSuffix(".localhost") {
            return false
        }
        if looksLikeNumericOrHexIPv4Literal(targetHost) && !isCanonicalDecimalIPv4Literal(targetHost) {
            return false
        }
        var v4 = in_addr()
        if targetHost.withCString({ Darwin.inet_pton(AF_INET, $0, &v4) }) == 1 && isLoopbackOrLinkLocalIPv4(v4) {
            return false
        }
        if targetHost.withCString({ Darwin.inet_aton($0, &v4) }) == 1 && isLoopbackOrLinkLocalIPv4(v4) {
            return false
        }
        var v6 = in6_addr()
        if targetHost.withCString({ Darwin.inet_pton(AF_INET6, $0, &v6) }) == 1 {
            if isLoopbackOrLinkLocalIPv6(v6) { return false }
        }
        guard let rawBase = sourceBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              let baseURL = URL(string: rawBase),
              let allowedPrivateHost = normalizedHost(from: baseURL) else {
            return false
        }
        return targetHost == allowedPrivateHost
    }

    static func fetchAndExtract(
        urlString: String,
        session: URLSession = .shared
    ) async throws -> ExtractedWebArticle {
        let candidate = extractFirstHTTPURL(from: urlString) ?? urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw WebArticleExtractor.ExtractionError.invalidURL
        }
        guard isSafePublicURL(url) else {
            throw WebArticleExtractor.ExtractionError.blockedHost
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let redirectDelegate = SafeRedirectDelegate()
        let maxArticleBytes = 8 * 1024 * 1024
        var data = Data()
        let response: URLResponse
        do {
            let (bytes, resp) = try await session.bytes(for: req, delegate: redirectDelegate)
            response = resp
            if let http = resp as? HTTPURLResponse {
                guard (200...299).contains(http.statusCode) else {
                    throw WebArticleExtractor.ExtractionError.networkFailure("HTTP \(http.statusCode)")
                }
                if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
                   !contentType.isEmpty,
                   !contentType.contains("text/"),
                   !contentType.contains("html"),
                   !contentType.contains("xml") {
                    throw WebArticleExtractor.ExtractionError.networkFailure("目标链接不是网页正文（\(contentType)）")
                }
            }
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxArticleBytes {
                    throw WebArticleExtractor.ExtractionError.networkFailure("网页正文超过 8 MB 安全上限")
                }
            }
        } catch let extractionError as WebArticleExtractor.ExtractionError {
            throw extractionError
        } catch {
            if redirectDelegate.didBlockRedirect {
                throw WebArticleExtractor.ExtractionError.blockedHost
            }
            throw WebArticleExtractor.ExtractionError.networkFailure(error.localizedDescription)
        }
        if redirectDelegate.didBlockRedirect {
            throw WebArticleExtractor.ExtractionError.blockedHost
        }

        let html: String
        if let utf8 = String(data: data, encoding: .utf8) {
            html = utf8
        } else {
            let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            html = String(data: data, encoding: String.Encoding(rawValue: gbk)) ?? ""
        }
        guard !html.isEmpty else {
            throw WebArticleExtractor.ExtractionError.emptyContent
        }

        let finalURL = response.url ?? url
        return try WebArticleExtractor.extract(html: html, sourceURL: finalURL)
    }

    @MainActor
    @discardableResult
    static func saveToBookshelf(
        _ article: ExtractedWebArticle,
        shelfGroup: String = "稍后阅读",
        modelContext: ModelContext,
        storageRoot: URL? = nil
    ) throws -> Book {
        let book = Book(
            title: article.title,
            author: article.author.isEmpty ? article.siteName : article.author,
            intro: article.excerpt,
            sourceType: .localTXT,
            sourceIdentifier: article.sourceURL,
            bookURL: article.sourceURL,
            coverRemoteURL: article.coverImageURL,
            totalChapters: 1
        )
        book.shelfGroup = shelfGroup
        book.readingStatus = .wantToRead

        _ = try LocalFileStorage.bookDirectory(for: book.id, root: storageRoot)
        let txtURL = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)
        let fullText = article.bodyText
        let data = Data(fullText.utf8)
        try data.write(to: txtURL, options: .atomic)

        let chapter = Chapter(
            index: 0,
            title: article.title,
            url: article.sourceURL,
            byteOffset: 0,
            byteLength: data.count,
            cachedContent: fullText,
            book: book
        )

        modelContext.insert(book)
        modelContext.insert(chapter)
        try modelContext.save()
        return book
    }
}
