import Foundation
import SwiftSoup

struct LegadoDebugStep: Identifiable, Sendable {
    let id = UUID()
    let stage: String
    let success: Bool
    let summary: String
    let detail: String
    let durationMs: Int
}

struct LegadoExploreKind: Identifiable, Sendable, Hashable {
    let id: String
    let title: String
    let url: String
    let isHeader: Bool
    var kindType: String = "url"       // "url", "select", "button", "header"
    var options: [String] = []         // from `chars` (modern Legado/源阅 select filter)
    var selectedValue: String = ""     // from `default`
    var action: String? = nil          // JS action, e.g. `show(infoMap['模式'],'find_tab')`
    var flexBasisPercent: Double? = nil

    var isSelectFilter: Bool {
        kindType == "select" && !options.isEmpty
    }
}

/// Executes Legado 3.0 book source rules (including `jsLib`, JS `searchUrl`, `data:;base64`,
/// `ruleBookInfo.init`, `loginUrl` actions, TOC, chapter content, and 3-stage debugger).
struct LegadoProvider: BookContentProvider, Sendable {
    let source: LegadoBookSource
    let store: LegadoRuntimeStore
    let session: URLSession

    init(source: LegadoBookSource, store: LegadoRuntimeStore = .shared, session: URLSession = LegadoNetwork.session) {
        self.source = source
        self.store = store
        self.session = session
    }

    // MARK: - Search

    func search(keyword: String, page: Int = 1) async throws -> [SearchBookResult] {
        guard let rawSearchUrl = source.searchUrl, !rawSearchUrl.isEmpty else {
            throw BookProviderError.notConfigured("书源「\(source.bookSourceName)」未配置 searchUrl")
        }
        guard let ruleSearch = source.ruleSearch else {
            throw BookProviderError.notConfigured("书源「\(source.bookSourceName)」未配置 ruleSearch")
        }

        let varBag = LegadoVarBag()
        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)

        // Evaluate JS-based or `{{...}}` template searchUrl (e.g. `{{source.bookSourceUrl}}/api/search?keyword={{key}}&...`)
        let resolvedSearchSpec: String
        if rawSearchUrl.contains("<js>") || rawSearchUrl.contains("@js:") {
            let urlConfig = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                keyword: keyword,
                page: page,
                resolvedHeaderJSON: resolvedHeader,
                varBag: varBag,
                store: store,
                session: session
            )
            let urlEngine = LegadoRuleEngine(config: urlConfig)
            resolvedSearchSpec = try await urlEngine.evaluateStringAsync(rule: rawSearchUrl, in: "")
        } else if rawSearchUrl.contains("{{") && rawSearchUrl.contains("}}") {
            let urlConfig = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                keyword: keyword,
                page: page,
                resolvedHeaderJSON: resolvedHeader,
                varBag: varBag,
                store: store,
                session: session
            )
            let urlEngine = LegadoRuleEngine(config: urlConfig)
            resolvedSearchSpec = try await urlEngine.expandURLTemplatesAsync(in: rawSearchUrl)
        } else {
            resolvedSearchSpec = rawSearchUrl
        }

        let response = try await LegadoNetwork.fetch(
            urlSpec: resolvedSearchSpec,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: resolvedHeader,
            keyword: keyword,
            page: page,
            store: store,
            session: session,
            sourceKey: source.bookSourceUrl,
            enabledCookieJar: source.enabledCookieJar
        )

        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: response.finalURL,
            keyword: keyword,
            page: page,
            resolvedHeaderJSON: resolvedHeader,
            varBag: varBag,
            store: store,
            session: session
        ))

        return try await engine.extractBookResultsAsync(
            rule: ruleSearch,
            in: response.body,
            sourceName: source.bookSourceName,
            sourceIdentifier: source.bookSourceUrl,
            limit: 40
        )
    }

    // MARK: - Explore Categories & Lists (`exploreUrl` / `ruleExplore`)

    func fetchExploreKinds() async throws -> [LegadoExploreKind] {
        guard let rawExplore = source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawExplore.isEmpty else {
            return []
        }

        let evaluated: String
        if rawExplore.contains("<js>") || rawExplore.contains("@js:") {
            let config = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                store: store,
                session: session
            )
            let engine = LegadoRuleEngine(config: config)
            evaluated = try await engine.evaluateStringAsync(rule: rawExplore, in: "")
        } else {
            evaluated = rawExplore
        }

        return Self.parseExploreKinds(from: evaluated)
    }

    static func parseExploreKinds(from raw: String) -> [LegadoExploreKind] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 1. JSON array format: [{"title":"热榜","url":"https://..."}] or modern select filters
        //    [{"title":"模式","type":"select","chars":["小说","听书"],"default":"小说","action":"show(...)"}]
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            var kinds: [LegadoExploreKind] = []
            for (idx, item) in arr.enumerated() {
                let title = (item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let url = (item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawType = (item["type"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let action = (item["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let styleDict = item["style"] as? [String: Any]
                let flexBasis: Double? = {
                    if let d = styleDict?["layout_flexBasisPercent"] as? Double { return d }
                    if let n = styleDict?["layout_flexBasisPercent"] as? NSNumber { return n.doubleValue }
                    return nil
                }()

                var options: [String] = []
                if let strArr = item["chars"] as? [String] {
                    options = strArr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                } else if let anyArr = item["chars"] as? [Any] {
                    options = anyArr.map { String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                } else if let charsStr = item["chars"] as? String, !charsStr.isEmpty {
                    options = charsStr
                        .components(separatedBy: CharacterSet(charactersIn: ",\n"))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                }

                let defaultVal: String = {
                    if let s = item["default"] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    if let v = item["default"] { return String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines) }
                    return options.first ?? ""
                }()

                guard !title.isEmpty else { continue }
                let resolvedType: String = {
                    if !rawType.isEmpty { return rawType }
                    return url.isEmpty ? "header" : "url"
                }()
                let isSelect = (resolvedType == "select" && !options.isEmpty)
                let isButton = (resolvedType == "button" && !(action?.isEmpty ?? true))

                kinds.append(LegadoExploreKind(
                    id: "\(idx):\(resolvedType):\(title):\(url)",
                    title: title,
                    url: url,
                    isHeader: !isSelect && !isButton && url.isEmpty,
                    kindType: resolvedType,
                    options: options,
                    selectedValue: defaultVal,
                    action: action,
                    flexBasisPercent: flexBasis
                ))
            }
            return kinds
        }

        // 2. Plain text `Title::URL` separated by newlines or `&&`
        let normalized = trimmed.replacingOccurrences(of: "&&", with: "\n")
        var kinds: [LegadoExploreKind] = []
        for (idx, line) in normalized.components(separatedBy: .newlines).enumerated() {
            let cleanLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanLine.isEmpty else { continue }
            let parts = cleanLine.components(separatedBy: "::")
            let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let url = parts.count > 1 ? parts.dropFirst().joined(separator: "::").trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard !title.isEmpty else { continue }
            kinds.append(LegadoExploreKind(
                id: "\(idx):\(title):\(url)",
                title: title,
                url: url,
                isHeader: url.isEmpty
            ))
        }
        return kinds
    }

    func explore(urlSpec rawURL: String, page: Int = 1) async throws -> [SearchBookResult] {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let varBag = LegadoVarBag()
        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let urlConfig = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            page: page,
            resolvedHeaderJSON: resolvedHeader,
            varBag: varBag,
            store: store,
            session: session
        )
        let urlEngine = LegadoRuleEngine(config: urlConfig)

        // Some explore items trigger an action like `{{java.startBrowser(...)}}`
        let resolvedURL: String
        if trimmed.contains("<js>") || trimmed.contains("@js:") {
            resolvedURL = try await urlEngine.evaluateStringAsync(rule: trimmed, in: "")
        } else if trimmed.contains("{{") && trimmed.contains("}}") {
            resolvedURL = try await urlEngine.expandURLTemplatesAsync(in: trimmed)
        } else {
            resolvedURL = trimmed
        }

        guard !resolvedURL.isEmpty else { return [] }

        let response = try await LegadoNetwork.fetch(
            urlSpec: resolvedURL,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: resolvedHeader,
            page: page,
            store: store,
            session: session,
            sourceKey: source.bookSourceUrl,
            enabledCookieJar: source.enabledCookieJar
        )

        guard let rule = source.ruleExplore ?? source.ruleSearch else {
            throw BookProviderError.notConfigured("书源未配置 ruleExplore 或 ruleSearch")
        }

        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: response.finalURL,
            page: page,
            resolvedHeaderJSON: resolvedHeader,
            varBag: varBag,
            store: store,
            session: session
        ))

        return try await engine.extractBookResultsAsync(
            rule: rule,
            in: response.body,
            sourceName: source.bookSourceName,
            sourceIdentifier: source.bookSourceUrl,
            limit: 50
        )
    }

    // MARK: - Book Info & Chapters (TOC)

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        guard let ruleToc = source.ruleToc else {
            throw BookProviderError.notConfigured("书源未配置 ruleToc")
        }

        let varBag = LegadoVarBag()
        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let bookSnapshot = LegadoJSBookSnapshot(
            id: book.id.uuidString,
            name: book.title,
            bookUrl: book.bookURL,
            tocUrl: book.tocURL
        )

        var targetTocURL = book.tocURL.isEmpty ? book.bookURL : book.tocURL
        var htmlBody = ""
        var finalURL = targetTocURL

        // Run `ruleBookInfo` (`init` + `tocUrl`) when configured
        if let ruleInfo = source.ruleBookInfo, !book.bookURL.isEmpty,
           (ruleInfo.tocUrl?.isEmpty == false || ruleInfo.initRule?.isEmpty == false) {
            let infoResp = try await LegadoNetwork.fetch(
                urlSpec: book.bookURL,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: resolvedHeader,
                store: store,
                session: session,
                sourceKey: source.bookSourceUrl,
                enabledCookieJar: source.enabledCookieJar
            )
            let infoEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
                source: source,
                baseUrl: infoResp.finalURL,
                book: bookSnapshot,
                resolvedHeaderJSON: resolvedHeader,
                varBag: varBag,
                store: store,
                session: session
            ))

            var infoPayload = infoResp.body
            if let initRule = ruleInfo.initRule, !initRule.isEmpty {
                infoPayload = try await infoEngine.evaluateStringAsync(rule: initRule, in: infoResp.body)
            }

            if let tocRule = ruleInfo.tocUrl, !tocRule.isEmpty {
                let isJSONPayload = infoPayload.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                let extractedTocURL = try await infoEngine.evaluateStringAsync(
                    rule: tocRule,
                    in: infoPayload,
                    isURL: true,
                    parseJSResultAsJSON: isJSONPayload
                )
                if !extractedTocURL.isEmpty && extractedTocURL != infoResp.finalURL {
                    targetTocURL = extractedTocURL
                } else {
                    htmlBody = infoPayload
                    finalURL = infoResp.finalURL
                }
            } else {
                htmlBody = infoPayload
                finalURL = infoResp.finalURL
            }
        }

        if htmlBody.isEmpty {
            let tocResp = try await LegadoNetwork.fetch(
                urlSpec: targetTocURL,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: resolvedHeader,
                store: store,
                session: session,
                sourceKey: source.bookSourceUrl,
                enabledCookieJar: source.enabledCookieJar
            )
            htmlBody = tocResp.body
            finalURL = tocResp.finalURL
        }

        let tocEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: finalURL,
            book: bookSnapshot,
            resolvedHeaderJSON: resolvedHeader,
            varBag: varBag,
            store: store,
            session: session
        ))

        let chapters = try await tocEngine.extractChapterMetasAsync(
            listRule: ruleToc.chapterList,
            nameRule: ruleToc.chapterName,
            urlRule: ruleToc.chapterUrl,
            in: htmlBody,
            fallbackURL: finalURL
        )

        if chapters.isEmpty {
            throw BookProviderError.parseError("目录解析返回 0 章（请检查书源 Token / 登录状态或源站响应）")
        }

        guard let nextRule = ruleToc.nextTocUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !nextRule.isEmpty else {
            return chapters
        }

        // 分页目录：对每页响应重新求值 `nextTocUrl`（相对于该页重定向后的实际 URL）并合并章节，
        // 任一页失败或超过页数上限都视为未完整取回并抛错，避免把残缺目录当成全本写进书架。
        let maxTocPages = 20
        var merged = chapters
        var knownChapterURLs = Set(chapters.map(\.url).filter { !$0.isEmpty })
        var visitedPages: Set<String> = [finalURL]
        var currentEngine = tocEngine
        var pageCount = 1
        var pendingPages = Self.resolvePageURLs(
            try await currentEngine.evaluateStringAsync(rule: nextRule, in: htmlBody),
            baseURL: currentEngine.baseUrl
        )

        while !pendingPages.isEmpty {
            let nextURL = pendingPages.removeFirst()
            // 已请求过的页说明书源 next 规则自环，跳过防死循环
            guard visitedPages.insert(nextURL).inserted else { continue }
            guard pageCount < maxTocPages else {
                throw BookProviderError.parseError("目录分页超过 \(maxTocPages) 页上限（已取 \(merged.count) 章），未完整取回")
            }
            try Task.checkCancellation()
            pageCount += 1

            let pageResp: LegadoHTTPResponse
            do {
                pageResp = try await LegadoNetwork.fetch(
                    urlSpec: nextURL,
                    baseUrl: source.bookSourceUrl,
                    sourceHeaderJSON: resolvedHeader,
                    store: store,
                    session: session,
                    sourceKey: source.bookSourceUrl,
                    enabledCookieJar: source.enabledCookieJar
                )
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                throw BookProviderError.parseError("目录第 \(pageCount) 页获取失败，未完整取回：\(error.localizedDescription)")
            }

            currentEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
                source: source,
                baseUrl: pageResp.finalURL,
                book: bookSnapshot,
                resolvedHeaderJSON: resolvedHeader,
                varBag: varBag,
                store: store,
                session: session
            ))
            let pageChapters = try await currentEngine.extractChapterMetasAsync(
                listRule: ruleToc.chapterList,
                nameRule: ruleToc.chapterName,
                urlRule: ruleToc.chapterUrl,
                in: pageResp.body,
                fallbackURL: pageResp.finalURL
            )
            for chapter in pageChapters where chapter.url.isEmpty || knownChapterURLs.insert(chapter.url).inserted {
                merged.append(ChapterMeta(index: merged.count, title: chapter.title, url: chapter.url))
            }

            pendingPages += Self.resolvePageURLs(
                try await currentEngine.evaluateStringAsync(rule: nextRule, in: pageResp.body),
                baseURL: currentEngine.baseUrl
            )
        }

        return merged
    }

    /// `nextTocUrl` / `nextContentUrl` 可能一次返回多页（换行分隔），且多为相对路径。
    /// 逐行相对「当前页的实际请求 URL」解析（含重定向后的地址）；规则未命中时常拿到链接文字，
    /// 因此非 ASCII 或带空白的行一律当作没有下一页，避免拿标题去请求。
    private static func resolvePageURLs(_ raw: String, baseURL: String) -> [String] {
        raw.components(separatedBy: .newlines).compactMap { line in
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let lower = text.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
                return text
            }
            guard !text.contains(" "), text.unicodeScalars.allSatisfy(\.isASCII),
                  let base = URL(string: baseURL),
                  let resolved = URL(string: text, relativeTo: base)?.absoluteURL,
                  let scheme = resolved.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  resolved.host?.isEmpty == false else {
                return nil
            }
            return resolved.absoluteString
        }
    }

    // MARK: - Chapter Content

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        try await fetchStructuredContent(for: book, chapter: chapter).plainText
    }

    /// Extracts both clean chapter prose and structured Paragraph/God/Chapter comments
    /// emitted by Legado 3.0 book sources (e.g. `<div rs-native>...<comment>`, SVG god-comment cards, `本章说`).
    func fetchStructuredContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> ParsedStructuredChapter {
        guard let ruleContent = source.ruleContent else {
            throw BookProviderError.notConfigured("书源未配置 ruleContent")
        }
        guard !chapter.url.isEmpty else {
            throw BookProviderError.networkError("章节链接为空")
        }

        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)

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

        func cleanFragment(_ raw: String, engine: LegadoRuleEngine) -> String {
            guard let replaceRegex = ruleContent.replaceRegex, !replaceRegex.isEmpty else { return raw }
            let parts = replaceRegex.components(separatedBy: "##")
            guard parts.count >= 2 else { return raw }
            return engine.applyRegex(pattern: parts[1], replacement: parts.count >= 3 ? parts[2] : "", to: raw)
        }

        var fragments = [cleanFragment(try await engine.evaluateStringAsync(rule: ruleContent.content, in: resp.body), engine: engine)]

        if let nextRule = ruleContent.nextContentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !nextRule.isEmpty {
            // 分页正文：对每页响应重新求值 `nextContentUrl`（相对于该页重定向后的实际 URL）
            // 并将各页正文按段落拼合；未完整取回则抛错，避免半章被当作完整章写入缓存。
            let maxContentPages = 20
            var visitedPages: Set<String> = [resp.finalURL]
            var pageEngine = engine
            var pageCount = 1
            var pendingPages = Self.resolvePageURLs(
                try await pageEngine.evaluateStringAsync(rule: nextRule, in: resp.body),
                baseURL: pageEngine.baseUrl
            )

            while !pendingPages.isEmpty {
                let nextURL = pendingPages.removeFirst()
                // 已请求过的页说明书源 next 规则自环，跳过防死循环
                guard visitedPages.insert(nextURL).inserted else { continue }
                guard pageCount < maxContentPages else {
                    throw BookProviderError.parseError("正文分页超过 \(maxContentPages) 页上限，未完整取回")
                }
                try Task.checkCancellation()
                pageCount += 1

                let pageResp: LegadoHTTPResponse
                do {
                    pageResp = try await LegadoNetwork.fetch(
                        urlSpec: nextURL,
                        baseUrl: source.bookSourceUrl,
                        sourceHeaderJSON: resolvedHeader,
                        store: store,
                        session: session,
                        sourceKey: source.bookSourceUrl,
                        enabledCookieJar: source.enabledCookieJar
                    )
                } catch {
                    if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                    throw BookProviderError.parseError("正文第 \(pageCount) 页获取失败，未完整取回：\(error.localizedDescription)")
                }

                pageEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
                    source: source,
                    baseUrl: pageResp.finalURL,
                    book: bookSnapshot,
                    chapterIndex: chapter.index,
                    resolvedHeaderJSON: resolvedHeader,
                    store: store,
                    session: session
                ))
                let fragment = try await pageEngine.evaluateStringAsync(rule: ruleContent.content, in: pageResp.body)
                fragments.append(cleanFragment(fragment, engine: pageEngine))

                pendingPages += Self.resolvePageURLs(
                    try await pageEngine.evaluateStringAsync(rule: nextRule, in: pageResp.body),
                    baseURL: pageEngine.baseUrl
                )
            }
        }

        // 段落以 `\n` 分隔（与 sanitize/评论解析的换行约定一致），合并后统一做结构化解析。
        let text = fragments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let parsed = ChapterCommentParser.parse(text, sourceBaseURL: source.bookSourceUrl)
        let cleanProse = parsed.plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanProse.isEmpty {
            throw BookProviderError.parseError("未从页面提取到正文内容")
        }

        return ParsedStructuredChapter(plainText: cleanProse, comments: parsed.comments)
    }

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

        if let stream = Self.parseAudioStreamSpec(extracted, baseUrl: resp.finalURL, fallbackHeaders: baseHeaders) {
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
            let patterns = [
                #"(?i)(?:<audio|<source)[^>]+src\s*=\s*["']([^"']+)["']"#,
                #"(https?://[^\s"'<>\\]+\.(?:mp3|m4a|m4b|aac|m3u8|wav|flac|ogg|opus|mp4)(?:\?[^\s"'<>\\]*)?)"#,
                #"(https?://[^\s"'<>\\]+)"#
            ]
            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let match = regex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)),
                   match.numberOfRanges >= 2,
                   let range = Range(match.range(at: 1), in: candidate) {
                    candidate = String(candidate[range]).replacingOccurrences(of: "&amp;", with: "&")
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

    // MARK: - Explore Filter Action Runner (`type: "select"` / `"button"`)

    /// Executes a modern Legado `exploreUrl` filter action (e.g. `show(infoMap['模式'],'find_tab')`),
    /// injecting `infoMap` with all current filter values and the newly selected option.
    func executeExploreFilterAction(
        kind: LegadoExploreKind,
        selectedOption: String,
        allFilters: [LegadoExploreKind]
    ) async throws -> String {
        guard let action = kind.action?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty else {
            return ""
        }

        var infoMap: [String: String] = [:]
        for f in allFilters where f.isSelectFilter {
            infoMap[f.title] = f.selectedValue
        }
        infoMap[kind.title] = selectedOption

        let jsonData = try JSONSerialization.data(withJSONObject: infoMap)
        let mapJSON = String(data: jsonData, encoding: .utf8) ?? "{}"

        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            store: store,
            session: session
        )

        var prelude = source.loginUrl ?? ""
        if prelude.hasPrefix("@js:") {
            prelude = String(prelude.dropFirst(4))
        } else if let s = prelude.range(of: "<js>"), let e = prelude.range(of: "</js>") {
            prelude = String(prelude[s.upperBound..<e.lowerBound])
        }

        let script = """
        var infoMap = result || {};
        var info = infoMap;
        \(action)
        """

        return try await LegadoJSSandbox.evaluateAsync(
            script: script,
            result: mapJSON,
            config: config,
            parseResultAsJSON: true,
            extraPrelude: prelude
        )
    }

    // MARK: - Login UI Resolution & Action Runner

    /// Resolves `source.loginUi` into structured items, evaluating dynamic `@js:` / `<js>` scripts
    /// inside the source's `jsLib` + `loginUrl` sandbox when needed.
    func resolveLoginUI() async -> [LegadoLoginUIItem] {
        guard let raw = source.loginUi?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return []
        }

        let staticItems = LegadoBookSource.decodeLoginUI(from: raw)
        if !staticItems.isEmpty {
            return staticItems
        }

        var script = raw
        if script.hasPrefix("@js:") {
            script = String(script.dropFirst(4))
        } else if let s = script.range(of: "<js>"), let e = script.range(of: "</js>") {
            script = String(script[s.upperBound..<e.lowerBound])
        } else if script.hasPrefix("[") {
            // Relaxed JS5/JSON5 array literal (e.g. unquoted keys `style: {layout_flexBasisPercent: 0.2}`)
            script = "JSON.stringify(\(script));"
        } else {
            return []
        }

        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            store: store,
            session: session
        )
        let prelude = strippedLoginURLPrelude()
        guard let output = try? await LegadoJSSandbox.evaluateAsync(
            script: script,
            result: "",
            config: config,
            parseResultAsJSON: false,
            extraPrelude: prelude
        ) else {
            return []
        }
        return LegadoBookSource.decodeLoginUI(from: output)
    }

    /// Reads the current persisted value of a `loginUi` `"type": "select"` item from source variables,
    /// login info, or getter action (e.g. `hqbl('评论')`), falling back to its default/first option.
    func resolveLoginUISelectValue(for item: LegadoLoginUIItem) async -> String {
        let varRaw = store.getSourceVariable(sourceKey: source.bookSourceUrl)
        if let data = varRaw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let val = dict[item.name] {
            let str = String(describing: val).trimmingCharacters(in: .whitespacesAndNewlines)
            if !str.isEmpty { return str }
        }

        let loginMap = store.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        if let saved = loginMap[item.name]?.trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            return saved
        }

        if let action = item.action?.trimmingCharacters(in: .whitespacesAndNewlines),
           !action.isEmpty,
           !action.contains("show(") {
            if let evaluated = try? await executeLoginAction(action: action, formValues: loginMap) {
                let clean = evaluated.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, item.chars?.contains(clean) == true {
                    return clean
                }
            }
        }

        if let def = item.defaultValue, !def.isEmpty { return def }
        return item.chars?.first ?? ""
    }

    /// Updates a `loginUi` `"type": "select"` item inside both `source.getVariable()` JSON and `loginInfoMap`,
    /// and invokes any mutating JS handler if configured.
    func applyLoginUISelectChange(
        item: LegadoLoginUIItem,
        selectedValue: String,
        formValues: [String: String]
    ) async throws -> String {
        var varDict: [String: Any] = [:]
        let existingVar = store.getSourceVariable(sourceKey: source.bookSourceUrl)
        if let data = existingVar.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            varDict = parsed
        }
        varDict[item.name] = selectedValue
        if let encoded = try? JSONSerialization.data(withJSONObject: varDict),
           let str = String(data: encoded, encoding: .utf8) {
            store.setSourceVariable(str, sourceKey: source.bookSourceUrl)
        }

        var mergedForm = formValues
        mergedForm[item.name] = selectedValue
        if let data = try? JSONSerialization.data(withJSONObject: mergedForm),
           let jsonStr = String(data: data, encoding: .utf8) {
            store.putLoginInfo(jsonStr, sourceKey: source.bookSourceUrl)
        }

        if let action = item.action?.trimmingCharacters(in: .whitespacesAndNewlines),
           action.contains("show(") || action.contains("infoMap") {
            let mapJSON = (try? JSONSerialization.data(withJSONObject: mergedForm))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let config = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                store: store,
                session: session
            )
            let script = "var infoMap = result || {}; var info = infoMap;\n\(action)"
            return try await LegadoJSSandbox.evaluateAsync(
                script: script,
                result: mapJSON,
                config: config,
                parseResultAsJSON: true,
                extraPrelude: strippedLoginURLPrelude()
            )
        }

        return "「\(item.name)」已切换为「\(selectedValue)」"
    }

    func executeLoginAction(action: String, formValues: [String: String]) async throws -> String {
        let jsonData = try JSONSerialization.data(withJSONObject: formValues)
        let formJSON = String(data: jsonData, encoding: .utf8) ?? "{}"

        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            store: store,
            session: session
        )

        return try await LegadoJSSandbox.evaluateAsync(
            script: action,
            result: formJSON,
            config: config,
            parseResultAsJSON: true,
            extraPrelude: strippedLoginURLPrelude()
        )
    }

    private func strippedLoginURLPrelude() -> String {
        var prelude = source.loginUrl ?? ""
        if prelude.hasPrefix("@js:") {
            prelude = String(prelude.dropFirst(4))
        } else if let s = prelude.range(of: "<js>"), let e = prelude.range(of: "</js>") {
            prelude = String(prelude[s.upperBound..<e.lowerBound])
        }
        return prelude
    }

    // MARK: - 3-Stage Source Debugger

    func runDebugPipeline(keyword: String) async -> [LegadoDebugStep] {
        var steps: [LegadoDebugStep] = []

        let t1 = Date()
        let searchResults: [SearchBookResult]
        do {
            searchResults = try await search(keyword: keyword)
            let ms = Int(Date().timeIntervalSince(t1) * 1000)
            let firstTitle = searchResults.first?.title ?? "无"
            steps.append(LegadoDebugStep(
                stage: "1. 搜索解析",
                success: !searchResults.isEmpty,
                summary: "命中 \(searchResults.count) 本，首本：\(firstTitle)",
                detail: searchResults.prefix(3).map { "\($0.title) · \($0.author)\n\($0.bookURL.prefix(120))" }.joined(separator: "\n---\n"),
                durationMs: ms
            ))
        } catch {
            let ms = Int(Date().timeIntervalSince(t1) * 1000)
            steps.append(LegadoDebugStep(stage: "1. 搜索解析", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            return steps
        }

        guard let firstBook = searchResults.first else { return steps }

        let t2 = Date()
        let descriptor = BookDescriptor(
            id: UUID(),
            title: firstBook.title,
            sourceType: source.preferredBookSourceType,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: firstBook.bookURL,
            tocURL: firstBook.tocURL
        )
        let chapters: [ChapterMeta]
        do {
            chapters = try await fetchChapters(for: descriptor)
            let ms = Int(Date().timeIntervalSince(t2) * 1000)
            steps.append(LegadoDebugStep(
                stage: "2. 详情与目录",
                success: !chapters.isEmpty,
                summary: "解析到 \(chapters.count) 章",
                detail: chapters.prefix(5).map { "\($0.index + 1). \($0.title)" }.joined(separator: "\n"),
                durationMs: ms
            ))
        } catch {
            let ms = Int(Date().timeIntervalSince(t2) * 1000)
            steps.append(LegadoDebugStep(stage: "2. 详情与目录", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            return steps
        }

        guard let firstChapter = chapters.first else { return steps }

        let t3 = Date()
        if source.isAudioSource {
            do {
                let stream = try await fetchAudioStream(for: descriptor, chapter: firstChapter)
                let ms = Int(Date().timeIntervalSince(t3) * 1000)
                let headerDesc = stream.headers.isEmpty ? "无自定义头" : "请求头：\(stream.headers.keys.sorted().joined(separator: ", "))"
                steps.append(LegadoDebugStep(
                    stage: "3. 音频流解析",
                    success: true,
                    summary: "解析到可播放音频流（\(stream.url.pathExtension.isEmpty ? "stream" : stream.url.pathExtension.uppercased())）",
                    detail: "\(stream.url.absoluteString)\n\(headerDesc)",
                    durationMs: ms
                ))
            } catch {
                let ms = Int(Date().timeIntervalSince(t3) * 1000)
                steps.append(LegadoDebugStep(stage: "3. 音频流解析", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            }
        } else {
            do {
                let content = try await fetchContent(for: descriptor, chapter: firstChapter)
                let ms = Int(Date().timeIntervalSince(t3) * 1000)
                steps.append(LegadoDebugStep(
                    stage: "3. 正文提取",
                    success: !content.isEmpty,
                    summary: "成功提取 \(content.count) 字",
                    detail: String(content.prefix(240)),
                    durationMs: ms
                ))
            } catch {
                let ms = Int(Date().timeIntervalSince(t3) * 1000)
                steps.append(LegadoDebugStep(stage: "3. 正文提取", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            }
        }

        return steps
    }

    // MARK: - Chapter HTML/Tag Sanitization

    /// Strips inline comment/SVG/HTML markup emitted by advanced JS sources into clean paragraphs for CoreText.
    static func sanitizeChapterProse(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("<") && trimmed.contains(">") else {
            return trimmed
        }

        // Only parse as HTML if it actually contains real HTML tags like <p>, <div>, <br>, <img>, <comment>
        let tagPattern = #"<(?:div|p|br|img|comment|span|script|style)\b[^>]*>"#
        guard trimmed.range(of: tagPattern, options: [.regularExpression, .caseInsensitive]) != nil else {
            return trimmed
        }

        if let doc = try? SwiftSoup.parseBodyFragment(trimmed), let body = doc.body() {
            _ = try? body.select("script, style, comment, img").remove()
            if let brs = try? body.select("br") {
                for br in brs { _ = try? br.after("\n") }
            }
            if let blocks = try? body.select("p, div"), blocks.size() > 0 {
                var lines: [String] = []
                for block in blocks {
                    let hasChildBlocks = ((try? block.select("p, div").size()) ?? 0) > 1
                    if !hasChildBlocks, let t = try? block.text().trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                        lines.append(t)
                    }
                }
                if !lines.isEmpty {
                    return lines.joined(separator: "\n")
                }
            }
            if let plain = try? body.text().trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
                return plain
            }
        }

        return trimmed
    }
}
