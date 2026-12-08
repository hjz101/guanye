import Foundation

extension LegadoProvider {
    // MARK: - Audio Stream Resolution (`bookSourceType == 1`)

    struct ResolvedAudioStream: Sendable, Equatable {
        let url: URL
        let headers: [String: String]
    }

    /// Resolves a playable audio stream URL + anti-hotlink headers for Legado `bookSourceType == 1` audio sources.
    func fetchAudioStream(for book: BookDescriptor, chapter: ChapterMeta) async throws -> ResolvedAudioStream {
        guard !chapter.url.isEmpty else {
            throw BookProviderError.networkError("音频章节链接为空")
        }

        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let baseHeaders = Self.decodeHeaderJSON(resolvedHeader)

        let contentRule = source.ruleContent?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Case 1: chapter URL itself is already a direct audio stream and no ruleContent extraction is configured
        if contentRule.isEmpty,
           let direct = Self.parseAudioStreamSpec(chapter.url, baseUrl: source.bookSourceUrl, fallbackHeaders: baseHeaders) {
            return direct
        }

        // Case 2: Fetch chapter page & evaluate `ruleContent.content` (or JS rule) to obtain the stream URL
        let resp = try await LegadoNetwork.fetch(
            urlSpec: chapter.url,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: resolvedHeader,
            store: store,
            session: session,
            sourceKey: source.bookSourceUrl,
            enabledCookieJar: source.enabledCookieJar
        )

        let bookSnapshot = LegadoJSBookSnapshot(
            id: book.id.uuidString,
            name: book.title,
            bookUrl: book.bookURL,
            tocUrl: book.tocURL,
            durChapterIndex: chapter.index,
            durChapterTitle: chapter.title
        )

        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: resp.finalURL,
            book: bookSnapshot,
            chapterIndex: chapter.index,
            resolvedHeaderJSON: resolvedHeader,
            store: store,
            session: session
        ))

        var extracted = contentRule.isEmpty
            ? resp.body
            : try await engine.evaluateStringAsync(rule: contentRule, in: resp.body)

        if let replaceRegex = source.ruleContent?.replaceRegex, !replaceRegex.isEmpty {
            let parts = replaceRegex.components(separatedBy: "##")
            if parts.count >= 2 {
                extracted = engine.applyRegex(pattern: parts[1], replacement: parts.count >= 3 ? parts[2] : "", to: extracted)
            }
        }

        let streamBaseURL = resp.finalURL.lowercased().hasPrefix("http") ? resp.finalURL : source.bookSourceUrl
        if let stream = Self.parseAudioStreamSpec(extracted, baseUrl: streamBaseURL, fallbackHeaders: baseHeaders) {
            return stream
        }

        // Fallback: if chapter.url itself was a direct stream URL (some sources redirect directly to audio)
        if let direct = Self.parseAudioStreamSpec(resp.finalURL, baseUrl: source.bookSourceUrl, fallbackHeaders: baseHeaders) {
            return direct
        }

        throw BookProviderError.parseError("未能从音频书源解析出有效的音频播放地址")
    }

    /// Parses a Legado audio content output (direct URL, `url,{"headers":{...}}`, `<audio src="...">`,
    /// or JSON/text embedding an `http(s)://...` audio URL) into a playable `ResolvedAudioStream`.
    static func parseAudioStreamSpec(
        _ raw: String,
        baseUrl: String,
        fallbackHeaders: [String: String] = [:]
    ) -> ResolvedAudioStream? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidate = trimmed
        var headers = fallbackHeaders

        // 1. Parse Legado inline URL options: `https://.../ep1.mp3,{"headers":{"Referer":"..."}}`
        if let commaRange = candidate.range(of: ",{") {
            let left = String(candidate[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(candidate[candidate.index(after: commaRange.lowerBound)...])
            if let data = right.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                candidate = left
                if let rawH = obj["headers"] as? [String: Any] {
                    for (k, v) in rawH { headers[k] = String(describing: v) }
                } else if let hStr = obj["headers"] as? String {
                    for (k, v) in decodeHeaderJSON(hStr) { headers[k] = v }
                }
            }
        }

        // 2. If candidate contains HTML `<audio src="...">` or `<source src="...">` or embedded URL, extract URL
        if !(candidate.hasPrefix("http://") || candidate.hasPrefix("https://") || candidate.hasPrefix("//")) {
            let unescapedCandidate = candidate.replacingOccurrences(of: "\\/", with: "/")
            let patterns = [
                #"(?i)(?:<audio|<source)[^>]+src\s*=\s*["']([^"']+)["']"#,
                #"(https?://[^\s"'<>\\]+\.(?:mp3|m4a|m4b|aac|m3u8|wav|flac|ogg|opus|mp4)(?:\?[^\s"'<>\\]*)?)"#,
                #"(https?://[^\s"'<>\\]+)"#
            ]
            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let match = regex.firstMatch(in: unescapedCandidate, range: NSRange(unescapedCandidate.startIndex..., in: unescapedCandidate)),
                   match.numberOfRanges >= 2,
                   let range = Range(match.range(at: 1), in: unescapedCandidate) {
                    candidate = String(unescapedCandidate[range]).replacingOccurrences(of: "&amp;", with: "&")
                    break
                }
            }
        }

        candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
        if candidate.hasPrefix("//") {
            candidate = "https:" + candidate
        }

        let resolvedURL: URL?
        if let direct = URL(string: candidate), let s = direct.scheme?.lowercased(), s == "http" || s == "https" {
            resolvedURL = direct
        } else if let encoded = candidate.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let direct = URL(string: encoded), let s = direct.scheme?.lowercased(), s == "http" || s == "https" {
            resolvedURL = direct
        } else if let base = URL(string: baseUrl),
                  let rel = URL(string: candidate, relativeTo: base)?.absoluteURL,
                  let s = rel.scheme?.lowercased(), s == "http" || s == "https" {
            resolvedURL = rel
        } else {
            resolvedURL = nil
        }

        guard let url = resolvedURL else { return nil }

        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }
        return ResolvedAudioStream(url: url, headers: headers)
    }

    private static func decodeHeaderJSON(_ json: String?) -> [String: String] {
        guard let json = json?.trimmingCharacters(in: .whitespacesAndNewlines), !json.isEmpty,
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: String] = [:]
        for (k, v) in dict {
            out[k] = String(describing: v)
        }
        return out
    }

    // MARK: - Audio Book / Mode Detection (for Multi-Mode Aggregate Sources)

    /// Inspects a raw `bookURL` / `tocURL` / `chapterURL` (including `data:;base64,...` payloads)
    /// to detect audiobooks emitted by multi-mode aggregate sources (`bookSourceType == 0`).
    static func isAudioBookURL(_ rawURL: String) -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var candidateText = trimmed
        let (parsedURL, _) = LegadoNetwork.parseURLSpec(trimmed)
        if parsedURL.lowercased().hasPrefix("data:") {
            let hex = LegadoNetwork.decodeDataURLToHex(parsedURL)
            let decoded = LegadoJSSandbox.hexDecodeToString(hex)
            if !decoded.isEmpty {
                candidateText = decoded
            }
        }

        let lower = candidateText.lowercased()
        // Explicit JSON / query / aggregate delimiter audio-tab markers
        let audioMarkers = [
            "\"tab\":\"听书\"",
            "\"tab\": \"听书\"",
            "\"tab\":\"有声\"",
            "\"tab\": \"有声\"",
            "\"tab\":\"audio\"",
            "\"tab\": \"audio\"",
            "\"type\":\"audio\"",
            "tab=听书",
            "tab=%e5%90%ac%e4%b9%a6",
            "tab=audio",
            "融合4听书",
            "mode=audio",
            "?uxt=3",
            "&uxt=3",
            "/type/3/"
        ]
        if audioMarkers.contains(where: { lower.contains($0) }) {
            return true
        }

        // Direct audio stream extension in URL
        let urlPart = candidateText.components(separatedBy: ",{").first ?? candidateText
        if let url = URL(string: urlPart) {
            let ext = url.pathExtension.lowercased()
            if ["mp3", "m4a", "m4b", "aac", "m3u8", "wav", "flac", "ogg", "opus"].contains(ext) {
                return true
            }
        }
        return false
    }

    /// Checks whether a multi-mode aggregate source is currently switched to `听书` / audio mode
    /// in its persisted `source.getVariable()` JSON (`find_tab` or `tab`).
    static func isSourceInAudioMode(sourceURL: String, store: LegadoRuntimeStore = .shared) -> Bool {
        guard !sourceURL.isEmpty else { return false }
        let raw = store.getSourceVariable(sourceKey: sourceURL)
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        let activeTab: String = {
            for key in ["find_tab", "discover_mode", "mode", "tab"] {
                if let val = dict[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return ""
        }()
        let lower = activeTab.lowercased()
        return activeTab == "听书" || activeTab == "有声" || activeTab == "有声书" || lower == "audio"
    }

    /// Determines whether a discovered/searched book result should launch `AudiobookPlayerView`
    /// directly without ever opening the text `ReaderView`.
    static func isAudioBookResult(
        _ result: SearchBookResult,
        chapters: [ChapterMeta] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        if result.sourceType.isAudio { return true }
        if isAudioBookURL(result.bookURL) || isAudioBookURL(result.tocURL) { return true }
        if let firstChapterURL = chapters.first?.url, isAudioBookURL(firstChapterURL) { return true }
        if result.sourceType == .legadoSource && isSourceInAudioMode(sourceURL: result.sourceIdentifier, store: store) {
            return true
        }
        return false
    }

    /// Detects whether a chapter's extracted text content from a multi-type / aggregate source
    /// (`bookSourceType == 0`) is actually a playable audio stream URL rather than readable prose.
    /// Carefully excludes normal novel prose and image/manga URLs to prevent false positives.
    static func detectAudioStreamContent(
        _ raw: String,
        baseUrl: String = "",
        fallbackHeaders: [String: String] = [:]
    ) -> ResolvedAudioStream? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }

        // Never misclassify manga/image chapters as audio
        let lower = trimmed.lowercased()
        if lower.contains("<img") { return nil }

        let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "svg", "bmp", "avif", "heic"]
        let videoExts: Set<String> = ["mp4", "mkv", "mov", "flv", "webm", "ts", "avi"]
        let audioExts: Set<String> = ["mp3", "m4a", "m4b", "aac", "m3u8", "wav", "flac", "ogg", "opus"]
        let webPageExts: Set<String> = ["html", "htm", "php", "jsp", "asp", "aspx"]

        // Case 1: Explicit `<audio src="...">` / `<source src="...">` tag
        if lower.contains("<audio") || lower.contains("<source") {
            if let stream = parseAudioStreamSpec(trimmed, baseUrl: baseUrl, fallbackHeaders: fallbackHeaders) {
                let ext = stream.url.pathExtension.lowercased()
                if !imageExts.contains(ext) {
                    return stream
                }
            }
            return nil
        }

        // Case 2: Standalone single-line URL (with optional Legado `,{headers}` suffix)
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if lines.count == 1 {
            let line = lines[0]
            if line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("//") {
                // Ensure there is no trailing prose separated by spaces outside a `,{"..."}` suffix
                let urlPart: String
                if let commaBrace = line.range(of: ",{") {
                    urlPart = String(line[..<commaBrace.lowerBound]).trimmingCharacters(in: .whitespaces)
                } else {
                    urlPart = line
                }
                if !urlPart.contains(" "),
                   let stream = parseAudioStreamSpec(line, baseUrl: baseUrl, fallbackHeaders: fallbackHeaders) {
                    let ext = stream.url.pathExtension.lowercased()
                    if !imageExts.contains(ext) && !videoExts.contains(ext) && !webPageExts.contains(ext) {
                        return stream
                    }
                }
            }
        }

        // Case 3: Short wrapper (<= 3 lines, <= 500 chars) explicitly pointing to a known audio stream URL
        // (e.g. "音频地址：\nhttps://.../ep1.mp3") — avoid hijacking video/短剧 wrappers unless audio ext.
        if lines.count <= 3, trimmed.count <= 500, !lower.contains("短剧"), !lower.contains("视频") {
            let audioPattern = #"(https?://[^\s"'<>\\]+\.(?:mp3|m4a|m4b|aac|m3u8|wav|flac|ogg|opus)(?:\?[^\s"'<>\\]*)?)"#
            if let regex = try? NSRegularExpression(pattern: audioPattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               match.numberOfRanges >= 2,
               let range = Range(match.range(at: 1), in: trimmed) {
                let matchedURL = String(trimmed[range])
                if let stream = parseAudioStreamSpec(matchedURL, baseUrl: baseUrl, fallbackHeaders: fallbackHeaders) {
                    let ext = stream.url.pathExtension.lowercased()
                    if audioExts.contains(ext) {
                        return stream
                    }
                }
            }
        }

        return nil
    }

    // MARK: - Manga Image & Video Stream Detection (Full-Type Aggregate Sources)

    struct ResolvedMangaImage: Hashable, Sendable, Identifiable {
        let index: Int
        let url: URL
        let headers: [String: String]

        var id: String { "\(index):\(url.absoluteString)" }
    }

    struct ResolvedVideoStream: Equatable, Sendable {
        let url: URL
        let headers: [String: String]
        let rawSpec: String
    }

    /// Reads the active tab/mode from a multi-mode aggregate source (`loginInfo` / `sourceVariable`)
    /// to check if the source is currently switched to 漫画 mode.
    static func isSourceInMangaMode(
        sourceURL: String,
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        let tab = activeAggregateModeName(sourceURL: sourceURL, store: store).lowercased()
        return tab.contains("漫画") || tab.contains("漫") || tab.contains("manga") || tab.contains("comic")
    }

    /// Reads the active tab/mode from a multi-mode aggregate source (`loginInfo` / `sourceVariable`)
    /// to check if the source is currently switched to 短剧 / 视频 mode.
    static func isSourceInVideoMode(
        sourceURL: String,
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        let tab = activeAggregateModeName(sourceURL: sourceURL, store: store).lowercased()
        return tab.contains("短剧") || tab.contains("视频") || tab.contains("影视") || tab.contains("video") || tab.contains("drama")
    }

    /// Inspects a raw `bookURL` / `tocURL` / `chapterURL` (including `data:...;base64,...` payloads)
    /// to detect manga books emitted by multi-mode aggregate sources (`UXX聚合`, `书山聚合`, etc.).
    static func isMangaBookURL(_ rawURL: String) -> Bool {
        let candidateText = decodedCandidateText(from: rawURL)
        guard !candidateText.isEmpty else { return false }
        let lower = candidateText.lowercased()

        let mangaMarkers = [
            "\"tab\":\"漫画\"", "\"tab\": \"漫画\"",
            "\"tab\":\"comic\"", "\"tab\": \"comic\"",
            "\"tab\":\"manga\"", "\"tab\": \"manga\"",
            "\"mode\":\"comic\"", "\"mode\":\"manga\"",
            "\"type\":\"comic\"", "\"type\":\"manga\"",
            "tab=漫画", "tab=%e6%bc%ab%e7%94%bb",
            "tab=comic", "tab=manga", "mode=comic", "mode=manga",
            "?uxt=4", "&uxt=4", "/type/4/"
        ]
        return mangaMarkers.contains(where: { lower.contains($0) })
    }

    /// Inspects a raw `bookURL` / `tocURL` / `chapterURL` (including `data:...;base64,...` payloads)
    /// to detect short-drama / video books emitted by multi-mode aggregate sources (`UXX聚合`, `书山聚合`, etc.).
    static func isVideoBookURL(_ rawURL: String) -> Bool {
        let candidateText = decodedCandidateText(from: rawURL)
        guard !candidateText.isEmpty else { return false }
        let lower = candidateText.lowercased()

        let videoMarkers = [
            "\"tab\":\"短剧\"", "\"tab\": \"短剧\"",
            "\"tab\":\"视频\"", "\"tab\": \"视频\"",
            "\"tab\":\"video\"", "\"tab\": \"video\"",
            "\"tab\":\"drama\"", "\"tab\": \"drama\"",
            "\"mode\":\"video\"", "\"mode\":\"drama\"",
            "\"type\":\"video\"", "\"type\":\"drama\"",
            "tab=短剧", "tab=视频", "tab=%e7%9f%ad%e5%89%a7", "tab=%e8%a7%86%e9%a2%91",
            "tab=video", "tab=drama", "mode=video", "mode=drama",
            "?uxt=1", "&uxt=1", "/type/1/"
        ]
        if videoMarkers.contains(where: { lower.contains($0) }) {
            return true
        }

        let urlPart = candidateText.components(separatedBy: ",{").first ?? candidateText
        if let url = URL(string: urlPart) {
            let ext = url.pathExtension.lowercased()
            if ["mp4", "mkv", "mov", "flv", "webm"].contains(ext) {
                return true
            }
        }
        return false
    }

    /// Determines whether a search/discover result should open `MangaReaderView` directly without flashing `ReaderView`.
    static func isMangaBookResult(
        _ result: SearchBookResult,
        chapters: [ChapterMeta] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        if result.sourceType.isManga { return true }
        if isMangaBookURL(result.bookURL) || isMangaBookURL(result.tocURL) { return true }
        if let firstURL = chapters.first?.url, isMangaBookURL(firstURL) { return true }
        if result.sourceType == .legadoSource && isSourceInMangaMode(sourceURL: result.sourceIdentifier, store: store) {
            return true
        }
        return false
    }

    /// Determines whether a search/discover result should open `VideoPlayerView` directly without flashing `ReaderView`.
    static func isVideoBookResult(
        _ result: SearchBookResult,
        chapters: [ChapterMeta] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        if result.sourceType.isVideo { return true }
        if isVideoBookURL(result.bookURL) || isVideoBookURL(result.tocURL) { return true }
        if let firstURL = chapters.first?.url, isVideoBookURL(firstURL) { return true }
        if result.sourceType == .legadoSource && isSourceInVideoMode(sourceURL: result.sourceIdentifier, store: store) {
            return true
        }
        return false
    }

    private static func decodedCandidateText(from rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let (parsedURL, _) = LegadoNetwork.parseURLSpec(trimmed)
        if parsedURL.lowercased().hasPrefix("data:") {
            let hex = LegadoNetwork.decodeDataURLToHex(parsedURL)
            let decoded = LegadoJSSandbox.hexDecodeToString(hex)
            if !decoded.isEmpty {
                return decoded
            }
        }
        return trimmed
    }

    private static func activeAggregateModeName(
        sourceURL: String,
        store: LegadoRuntimeStore
    ) -> String {
        let trimmedSource = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty else { return "" }
        let raw = store.getSourceVariable(sourceKey: trimmedSource)
        if let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["find_tab", "discover_mode", "currentMode", "mode", "tab", "模式", "类型", "频道", "type"] {
                if let val = dict[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        let loginMap = store.getLoginInfoMap(sourceKey: trimmedSource)
        for key in ["模式", "类型", "频道", "mode", "tab"] {
            if let val = loginMap[key], !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return val.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    /// Extracts ordered manga page image URLs from a chapter's raw content (supports HTML `<img>` tags,
    /// `data-src` / `data-original`, and line-separated image URLs with optional Legado `,{headers}` specs).
    /// Returns an empty array for normal text chapters so prose is never misclassified as manga.
    static func detectMangaImageURLs(
        _ raw: String,
        baseUrl: String = "",
        fallbackHeaders: [String: String] = [:],
        forceManga: Bool = false
    ) -> [ResolvedMangaImage] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [ResolvedMangaImage] = []
        var seen: Set<String> = []
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "avif", "heic"]

        func appendCandidate(_ rawSpec: String) {
            let spec = rawSpec
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "&amp;", with: "&")
            guard !spec.isEmpty else { return }
            let parsed = LegadoNetwork.parseURLSpec(spec)
            var urlStr = parsed.url
            if urlStr.hasPrefix("//") { urlStr = "https:\(urlStr)" }
            let resolvedURL: URL? = {
                if let direct = URL(string: urlStr), direct.scheme != nil { return direct }
                if !baseUrl.isEmpty, let base = URL(string: baseUrl) {
                    return URL(string: urlStr, relativeTo: base)?.absoluteURL
                }
                return nil
            }()
            guard let url = resolvedURL,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                return
            }
            guard !seen.contains(url.absoluteString) else { return }
            seen.insert(url.absoluteString)
            var mergedHeaders = fallbackHeaders
            for (k, v) in (parsed.option?.headers ?? [:]) { mergedHeaders[k] = v }
            if mergedHeaders["Referer"] == nil, !baseUrl.isEmpty {
                mergedHeaders["Referer"] = baseUrl
            }
            results.append(ResolvedMangaImage(index: results.count, url: url, headers: mergedHeaders))
        }

        // 1. Extract `<img ...>` tags (src / data-src / data-original / data-lazy-src)
        let imgPattern = #"<img\b[^>]*?(?:data-original|data-src|data-lazy-src|src)\s*=\s*["']([^"']+)["'][^>]*>"#
        if let regex = try? NSRegularExpression(pattern: imgPattern, options: [.caseInsensitive]) {
            let matches = regex.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
            for m in matches where m.numberOfRanges >= 2 {
                if let r = Range(m.range(at: 1), in: trimmed) {
                    appendCandidate(String(trimmed[r]))
                }
            }
        }

        if !results.isEmpty {
            // Check prose length outside `<img>` tags: if it's a long novel chapter with 1 stray illustration, don't hijack unless forced
            if !forceManga && results.count < 2 {
                let withoutImgs = trimmed.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if withoutImgs.count > 120 {
                    return []
                }
            }
            return results
        }

        // 2. Line-separated image URLs (with optional Legado `,{headers}` suffix)
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var urlLines: [String] = []
        for line in lines {
            guard line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("//") else {
                if !forceManga { return [] }
                continue
            }
            let parsed = LegadoNetwork.parseURLSpec(line)
            let ext = URL(string: parsed.url)?.pathExtension.lowercased() ?? ""
            if forceManga || imageExts.contains(ext) || parsed.url.lowercased().contains("/img") || parsed.url.lowercased().contains("image") {
                urlLines.append(line)
            }
        }

        if forceManga ? !urlLines.isEmpty : urlLines.count >= 2 {
            for line in urlLines {
                appendCandidate(line)
            }
            return results
        }

        return []
    }

    /// Detects whether a chapter's content is a playable video/short-drama stream URL
    /// (`.mp4`, `.m3u8`, `.mkv`, `.mov`, `<video src="...">`, or video-mode source stream).
    static func detectVideoStreamContent(
        _ raw: String,
        baseUrl: String = "",
        fallbackHeaders: [String: String] = [:],
        forceVideo: Bool = false
    ) -> ResolvedVideoStream? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 3000 else { return nil }
        let lower = trimmed.lowercased()
        if lower.contains("<img") && !forceVideo { return nil }

        let videoExts: Set<String> = ["mp4", "m3u8", "mkv", "mov", "flv", "webm", "ts", "m4v"]
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "svg", "bmp", "avif"]

        func buildStream(_ rawSpec: String, requireVideoExt: Bool) -> ResolvedVideoStream? {
            let parsed = LegadoNetwork.parseURLSpec(rawSpec.trimmingCharacters(in: .whitespacesAndNewlines))
            var urlStr = parsed.url.replacingOccurrences(of: "&amp;", with: "&")
            if urlStr.hasPrefix("//") { urlStr = "https:\(urlStr)" }
            let resolvedURL: URL? = {
                if let direct = URL(string: urlStr), direct.scheme != nil { return direct }
                if !baseUrl.isEmpty, let base = URL(string: baseUrl) {
                    return URL(string: urlStr, relativeTo: base)?.absoluteURL
                }
                return nil
            }()
            guard let url = resolvedURL,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                return nil
            }
            let ext = url.pathExtension.lowercased()
            if imageExts.contains(ext) { return nil }
            if requireVideoExt && !videoExts.contains(ext) && !urlStr.lowercased().contains(".m3u8") && !urlStr.lowercased().contains(".mp4") {
                return nil
            }
            var headers = fallbackHeaders
            for (k, v) in (parsed.option?.headers ?? [:]) { headers[k] = v }
            return ResolvedVideoStream(url: url, headers: headers, rawSpec: rawSpec)
        }

        // Case 1: `<video src="...">` or `<source src="...">`
        let videoTagPattern = #"<(?:video|source)\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']"#
        if let regex = try? NSRegularExpression(pattern: videoTagPattern, options: [.caseInsensitive]),
           let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           m.numberOfRanges >= 2,
           let r = Range(m.range(at: 1), in: trimmed) {
            if let stream = buildStream(String(trimmed[r]), requireVideoExt: false) {
                return stream
            }
        }

        // Case 2: Standalone single-line URL
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.count == 1 {
            let line = lines[0]
            if line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("//") {
                let requireExt = !forceVideo
                if let stream = buildStream(line, requireVideoExt: requireExt) {
                    // For `.m3u8` when NOT in explicit video mode, check if it's tagged as video/短剧
                    if !forceVideo && stream.url.pathExtension.lowercased() == "m3u8" {
                        return nil // Let audio detector handle generic `.m3u8` unless video-mode or explicit `.mp4`
                    }
                    return stream
                }
            }
        }

        // Case 3: Short wrapper (<= 3 lines) containing explicit video URL (`.mp4`, `.m3u8` with 短剧/视频 label)
        if lines.count <= 3, trimmed.count <= 600 {
            let pattern = #"(https?://[^\s"'<>\\]+\.(?:mp4|m3u8|mkv|mov|flv|webm)(?:\?[^\s"'<>\\]*)?)"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               m.numberOfRanges >= 2,
               let r = Range(m.range(at: 1), in: trimmed) {
                let matched = String(trimmed[r])
                let isM3U8 = matched.lowercased().contains(".m3u8")
                if !isM3U8 || forceVideo || lower.contains("短剧") || lower.contains("视频") {
                    if let stream = buildStream(matched, requireVideoExt: false) {
                        return stream
                    }
                }
            }
        }

        return nil
    }

    /// Fetches and extracts manga page images for a Legado manga chapter.
    func fetchMangaImages(for book: BookDescriptor, chapter: ChapterMeta) async throws -> [ResolvedMangaImage] {
        let raw = try await fetchContent(for: book, chapter: chapter)
        let fallbackHeaders = Self.decodeHeaderJSON(source.header)
        let images = Self.detectMangaImageURLs(
            raw,
            baseUrl: source.bookSourceUrl,
            fallbackHeaders: fallbackHeaders,
            forceManga: true
        )
        if images.isEmpty {
            throw NSError(domain: "LegadoProvider", code: 404, userInfo: [NSLocalizedDescriptionKey: "本话未解析到漫画图片，请尝试换源或检查书源登录状态"])
        }
        return images
    }

    /// Resolves a playable video stream URL + headers for a Legado video/short-drama episode.
    func fetchVideoStream(for book: BookDescriptor, chapter: ChapterMeta) async throws -> ResolvedVideoStream {
        let raw = try await fetchContent(for: book, chapter: chapter)
        let fallbackHeaders = Self.decodeHeaderJSON(source.header)
        if let stream = Self.detectVideoStreamContent(
            raw,
            baseUrl: source.bookSourceUrl,
            fallbackHeaders: fallbackHeaders,
            forceVideo: true
        ) {
            return stream
        }
        throw NSError(domain: "LegadoProvider", code: 404, userInfo: [NSLocalizedDescriptionKey: "本集未解析到可播放的视频地址"])
    }
}
