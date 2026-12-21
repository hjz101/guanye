import Foundation

struct LegadoDebugStep: Identifiable, Sendable {
    let id = UUID()
    let stage: String
    let success: Bool
    let summary: String
    let detail: String
    let durationMs: Int
}

struct LegadoExploreKind: Identifiable, Codable, Sendable, Hashable {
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

    var isActionButton: Bool {
        kindType == "button" && !(action?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var isTextInput: Bool {
        kindType == "text"
    }
}

struct LegadoBookInfoMetadata: Sendable, Equatable {
    let author: String?
    let intro: String?
    let kind: String?
    let lastChapter: String?
    let coverURL: String?
    let tocURL: String?
    let wordCount: String?

    init(
        author: String? = nil,
        intro: String? = nil,
        kind: String? = nil,
        lastChapter: String? = nil,
        coverURL: String? = nil,
        tocURL: String? = nil,
        wordCount: String? = nil
    ) {
        self.author = author
        self.intro = intro
        self.kind = kind
        self.lastChapter = lastChapter
        self.coverURL = coverURL
        self.tocURL = tocURL
        self.wordCount = wordCount
    }

    /// Splits Legado `kind` strings by both punctuation and newlines (Qidian/Tomato sources emit newline-delimited tags).
    var kindTags: [String] {
        guard let kind, !kind.isEmpty else { return [] }
        let separators = CharacterSet(charactersIn: ",，/|·").union(.newlines)
        var seen: Set<String> = []
        var ordered: [String] = []
        for raw in kind.components(separatedBy: separators) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            ordered.append(trimmed)
        }
        return ordered
    }

    /// Extracts serialization status (e.g. `连载中` / `已完结`) when embedded inside `kindTags`.
    var parsedStatus: String? {
        for tag in kindTags {
            let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean == "连载" || clean == "连载中" || clean == "更新中" { return "连载中" }
            if clean == "完结" || clean == "已完结" || clean == "完本" || clean == "已完本" { return "已完结" }
        }
        return nil
    }

    /// Highlights the first ranking / honor badge tag (e.g. `男生月票榜 No.1`) if present.
    var parsedRankBadge: String? {
        kindTags.first { tag in
            let lower = tag.lowercased()
            return tag.contains("榜") || lower.contains("no.") || lower.contains("top")
                || tag.contains("精选") || tag.contains("强推") || tag.contains("荣耀")
        }
    }

    /// Deduplicated display tags excluding pure serialization status words (which belong in the metrics strip).
    var displayTags: [String] {
        let statusSet: Set<String> = ["连载", "连载中", "更新中", "完结", "已完结", "完本", "已完本"]
        let filtered = kindTags.filter { !statusSet.contains($0) }
        guard let badge = parsedRankBadge, let idx = filtered.firstIndex(of: badge), idx > 0 else {
            return filtered
        }
        var reordered = filtered
        reordered.remove(at: idx)
        reordered.insert(badge, at: 0)
        return reordered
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
            enabledCookieJar: source.enabledCookieJar,
            concurrentRate: source.concurrentRate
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
                let isPurePaddingPlaceholder = url.isEmpty
                    && rawType.isEmpty
                    && (action?.isEmpty ?? true)
                    && title.allSatisfy { $0 == "-" || $0 == "—" || $0 == "─" || $0 == "·" || $0.isWhitespace }
                if isPurePaddingPlaceholder { continue }
                let resolvedType: String = {
                    if !rawType.isEmpty { return rawType }
                    return url.isEmpty ? "header" : "url"
                }()
                let isSelect = (resolvedType == "select" && !options.isEmpty)
                let isButton = (resolvedType == "button" && !(action?.isEmpty ?? true))
                let isText = (resolvedType == "text")

                kinds.append(LegadoExploreKind(
                    id: "\(idx):\(resolvedType):\(title):\(url)",
                    title: title,
                    url: url,
                    isHeader: !isSelect && !isButton && !isText && url.isEmpty,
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
            enabledCookieJar: source.enabledCookieJar,
            concurrentRate: source.concurrentRate
        )

        guard let rule = Self.effectiveExploreRule(explore: source.ruleExplore, search: source.ruleSearch) else {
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

    /// Legado falls back to `ruleSearch` whenever `ruleExplore` is omitted, `{}` (empty `bookList`),
    /// or omits individual field rules such as `name`/`bookUrl`.
    static func effectiveExploreRule(
        explore: LegadoRuleSearch?,
        search: LegadoRuleSearch?
    ) -> LegadoRuleSearch? {
        func nonEmpty(_ value: String?) -> String? {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        guard let explore, nonEmpty(explore.bookList) != nil else {
            return search
        }
        guard let search else { return explore }
        return LegadoRuleSearch(
            bookList: nonEmpty(explore.bookList) ?? search.bookList,
            name: nonEmpty(explore.name) ?? search.name,
            author: nonEmpty(explore.author) ?? search.author,
            intro: nonEmpty(explore.intro) ?? search.intro,
            kind: nonEmpty(explore.kind) ?? search.kind,
            lastChapter: nonEmpty(explore.lastChapter) ?? search.lastChapter,
            coverUrl: nonEmpty(explore.coverUrl) ?? search.coverUrl,
            bookUrl: nonEmpty(explore.bookUrl) ?? search.bookUrl,
            wordCount: nonEmpty(explore.wordCount) ?? search.wordCount,
            checkKeyWord: nonEmpty(explore.checkKeyWord) ?? search.checkKeyWord
        )
    }

    // MARK: - Book Info & Chapters (TOC)

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        try await fetchChaptersAndBookInfo(for: book, extractBookInfo: false).chapters
    }

    /// Fetches chapters and optionally extracts `ruleBookInfo` metadata (intro/kind/author/cover/lastChapter)
    /// from the exact same `ruleBookInfo` response without issuing any extra network request.
    func fetchChaptersAndBookInfo(
        for book: BookDescriptor,
        extractBookInfo: Bool = true
    ) async throws -> (chapters: [ChapterMeta], bookInfo: LegadoBookInfoMetadata?) {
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
        var extractedBookInfo: LegadoBookInfoMetadata?

        // Run `ruleBookInfo` (`init` + `tocUrl` + optional detail metadata) when configured
        if let ruleInfo = source.ruleBookInfo, !book.bookURL.isEmpty,
           (ruleInfo.tocUrl?.isEmpty == false || ruleInfo.initRule?.isEmpty == false) {
            let infoResp = try await LegadoNetwork.fetch(
                urlSpec: book.bookURL,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: resolvedHeader,
                store: store,
                session: session,
                sourceKey: source.bookSourceUrl,
                enabledCookieJar: source.enabledCookieJar,
                concurrentRate: source.concurrentRate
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

            if extractBookInfo {
                extractedBookInfo = await Self.extractBookInfoMetadata(
                    ruleInfo: ruleInfo,
                    payload: infoPayload,
                    engine: infoEngine
                )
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
                    if extractBookInfo {
                        let existing = extractedBookInfo
                        extractedBookInfo = LegadoBookInfoMetadata(
                            author: existing?.author,
                            intro: existing?.intro,
                            kind: existing?.kind,
                            lastChapter: existing?.lastChapter,
                            coverURL: existing?.coverURL,
                            tocURL: extractedTocURL,
                            wordCount: existing?.wordCount
                        )
                    }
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
                enabledCookieJar: source.enabledCookieJar,
                concurrentRate: source.concurrentRate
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

        if extractBookInfo, extractedBookInfo == nil, let ruleInfo = source.ruleBookInfo {
            extractedBookInfo = await Self.extractBookInfoMetadata(
                ruleInfo: ruleInfo,
                payload: htmlBody,
                engine: tocEngine
            )
        }

        let chapters = try await tocEngine.extractChapterMetasAsync(
            listRule: ruleToc.chapterList,
            nameRule: ruleToc.chapterName,
            urlRule: ruleToc.chapterUrl,
            isVolumeRule: ruleToc.isVolume,
            in: htmlBody,
            fallbackURL: finalURL
        )

        if chapters.isEmpty {
            throw BookProviderError.parseError("目录解析返回 0 章（请检查书源 Token / 登录状态或源站响应）")
        }

        guard let nextRule = ruleToc.nextTocUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !nextRule.isEmpty else {
            return (chapters, extractedBookInfo)
        }

        // 分页目录：对每页响应重新求值 `nextTocUrl`（相对于该页重定向后的实际 URL）并合并章节；
        // 当书源一次返回多页地址时以 4 路并发拉取并按页序保序合并；任一页失败或超过页数上限都视为未完整取回并抛错。
        let maxTocPages = 20
        let maxTocConcurrency = 4
        var merged = chapters
        var knownChapterURLs = Set(chapters.map(\.url).filter { !$0.isEmpty })
        var visitedPages: Set<String> = [finalURL]
        var pageCount = 1
        var pendingPages = Self.resolvePageURLs(
            try await tocEngine.evaluateStringAsync(rule: nextRule, in: htmlBody),
            baseURL: tocEngine.baseUrl
        )

        while !pendingPages.isEmpty {
            var wave: [(pageNumber: Int, url: String)] = []
            while !pendingPages.isEmpty && wave.count < maxTocConcurrency {
                let nextURL = pendingPages.removeFirst()
                // 已请求过的页说明书源 next 规则自环，跳过防死循环
                guard visitedPages.insert(nextURL).inserted else { continue }
                guard pageCount < maxTocPages else {
                    throw BookProviderError.parseError("目录分页超过 \(maxTocPages) 页上限（已取 \(merged.count) 章），未完整取回")
                }
                pageCount += 1
                wave.append((pageNumber: pageCount, url: nextURL))
            }
            guard !wave.isEmpty else { continue }
            try Task.checkCancellation()

            let capturedSource = source
            let capturedStore = store
            let capturedSession = session
            let waveResults: [(order: Int, chapters: [ChapterMeta], nextURLs: [String])] = try await withThrowingTaskGroup(
                of: (Int, [ChapterMeta], [String]).self
            ) { group in
                for (order, item) in wave.enumerated() {
                    group.addTask {
                        let pageResp: LegadoHTTPResponse
                        do {
                            pageResp = try await LegadoNetwork.fetch(
                                urlSpec: item.url,
                                baseUrl: capturedSource.bookSourceUrl,
                                sourceHeaderJSON: resolvedHeader,
                                store: capturedStore,
                                session: capturedSession,
                                sourceKey: capturedSource.bookSourceUrl,
                                enabledCookieJar: capturedSource.enabledCookieJar,
                                concurrentRate: capturedSource.concurrentRate
                            )
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                            throw BookProviderError.parseError("目录第 \(item.pageNumber) 页获取失败，未完整取回：\(error.localizedDescription)")
                        }
                        let pageEngine = LegadoRuleEngine(config: LegadoJSContextConfig(
                            source: capturedSource,
                            baseUrl: pageResp.finalURL,
                            book: bookSnapshot,
                            resolvedHeaderJSON: resolvedHeader,
                            varBag: varBag,
                            store: capturedStore,
                            session: capturedSession
                        ))
                        let pageChapters = try await pageEngine.extractChapterMetasAsync(
                            listRule: ruleToc.chapterList,
                            nameRule: ruleToc.chapterName,
                            urlRule: ruleToc.chapterUrl,
                            isVolumeRule: ruleToc.isVolume,
                            in: pageResp.body,
                            fallbackURL: pageResp.finalURL
                        )
                        let discoveredNext = Self.resolvePageURLs(
                            try await pageEngine.evaluateStringAsync(rule: nextRule, in: pageResp.body),
                            baseURL: pageEngine.baseUrl
                        )
                        return (order, pageChapters, discoveredNext)
                    }
                }
                var collected: [(Int, [ChapterMeta], [String])] = []
                collected.reserveCapacity(wave.count)
                for try await result in group {
                    collected.append(result)
                }
                return collected.sorted { $0.0 < $1.0 }
            }

            for item in waveResults {
                for chapter in item.chapters where chapter.url.isEmpty || knownChapterURLs.insert(chapter.url).inserted {
                    merged.append(ChapterMeta(index: merged.count, title: chapter.title, url: chapter.url))
                }
                pendingPages += item.nextURLs
            }
        }

        return (merged, extractedBookInfo)
    }

    private static func extractBookInfoMetadata(
        ruleInfo: LegadoRuleBookInfo,
        payload: String,
        engine: LegadoRuleEngine
    ) async -> LegadoBookInfoMetadata? {
        func evalOptional(_ rule: String?, isURL: Bool = false) async -> String? {
            guard let trimmed = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            guard let value = try? await engine.evaluateStringAsync(
                rule: trimmed,
                in: payload,
                isURL: isURL,
                parseJSResultAsJSON: false
            ) else {
                return nil
            }
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }

        let author = await evalOptional(ruleInfo.author)
        let intro = await evalOptional(ruleInfo.intro)
        let kind = await evalOptional(ruleInfo.kind)
        let lastChapter = await evalOptional(ruleInfo.lastChapter)
        let coverURL = await evalOptional(ruleInfo.coverUrl, isURL: true)
        let wordCount = await evalOptional(ruleInfo.wordCount)
        guard author != nil || intro != nil || kind != nil || lastChapter != nil || coverURL != nil || wordCount != nil else {
            return nil
        }
        return LegadoBookInfoMetadata(
            author: author,
            intro: intro,
            kind: kind,
            lastChapter: lastChapter,
            coverURL: coverURL,
            wordCount: wordCount
        )
    }

    /// `nextTocUrl` / `nextContentUrl` 可能一次返回多页（换行分隔），且多为相对路径。
    /// 逐行相对「当前页的实际请求 URL」解析（含重定向后的地址）；规则未命中时常拿到链接文字，
    /// 因此非 ASCII 或带空白的行一律当作没有下一页，避免拿标题去请求。
    private static func resolvePageURLs(_ raw: String, baseURL: String) -> [String] {
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateLines: [String]
        if trimmedRaw.hasPrefix("["),
           let data = trimmedRaw.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            candidateLines = arr.compactMap { item -> String? in
                if let s = item as? String { return s }
                return nil
            }
        } else {
            candidateLines = raw.components(separatedBy: .newlines)
        }

        return candidateLines.compactMap { line in
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let lower = text.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
                return text
            }
            let (urlPart, optionSuffix) = LegadoRuleEngine.splitURLAndRawOption(text)
            guard !urlPart.isEmpty, !urlPart.contains(" "), urlPart.unicodeScalars.allSatisfy(\.isASCII),
                  let base = URL(string: baseURL),
                  let resolved = URL(string: urlPart, relativeTo: base)?.absoluteURL,
                  let scheme = resolved.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  resolved.host?.isEmpty == false else {
                return nil
            }
            return resolved.absoluteString + optionSuffix
        }
    }

    // MARK: - Chapter Content

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        try await fetchStructuredContent(for: book, chapter: chapter).plainText
    }

    /// Extracts both clean chapter prose and structured Paragraph/God/Chapter comments
    /// emitted by Legado 3.0 book sources (e.g. `<div rs-native>...<comment>`, SVG god-comment cards, `本章说`).
    func fetchStructuredContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> ParsedStructuredChapter {
        let (text, _, _) = try await fetchRawChapterContent(for: book, chapter: chapter)
        let varDict = Self.sourceVariableDictionary(sourceURL: source.bookSourceUrl, store: store)
        let effectiveCommentBaseURL: String = {
            if let host = varDict?["host"] as? String,
               host.lowercased().hasPrefix("http://") || host.lowercased().hasPrefix("https://") {
                return host.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if source.bookSourceUrl.lowercased().hasPrefix("http://") || source.bookSourceUrl.lowercased().hasPrefix("https://") {
                return source.bookSourceUrl
            }
            if let jsLib = source.jsLib,
               let range = jsLib.range(of: #"https?://[A-Za-z0-9.-]+(?::\d+)?"#, options: .regularExpression) {
                return String(jsLib[range])
            }
            return source.bookSourceUrl
        }()
        let commentSession = (varDict?["fanqie_sessionid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = ChapterCommentParser.parse(text, sourceBaseURL: effectiveCommentBaseURL, sessionToken: commentSession)
        let cleanProse = parsed.plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanProse.isEmpty {
            throw BookProviderError.parseError("未从页面提取到正文内容")
        }

        return ParsedStructuredChapter(plainText: cleanProse, comments: parsed.comments)
    }

    /// Legado `replaceRegex` supports `##pattern##replacement` and bare `pattern##replacement`, one rule per line.
    static func applyReplaceRegex(_ replaceRegex: String, using engine: LegadoRuleEngine, to raw: String) -> String {
        var text = raw
        for line in replaceRegex.split(whereSeparator: \.isNewline) {
            var rule = String(line).trimmingCharacters(in: .whitespaces)
            if rule.isEmpty { continue }
            if rule.hasPrefix("##") { rule.removeFirst(2) }
            let parts = rule.components(separatedBy: "##")
            let pattern = parts[0]
            guard !pattern.isEmpty else { continue }
            let replacement = parts.count > 1 ? parts[1...].joined(separator: "##") : ""
            text = engine.applyRegex(pattern: pattern, replacement: replacement, to: text)
        }
        return text
    }

    /// Fetches chapter text after `ruleContent` + `replaceRegex`, before comment parsing strips HTML (manga needs `<img>`).
    func fetchRawChapterContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> (rawText: String, resolvedHeader: String?, finalURL: String) {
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
            enabledCookieJar: source.enabledCookieJar,
            concurrentRate: source.concurrentRate,
            forceWebView: ruleContent.webView == true,
            overrideWebJs: ruleContent.webJs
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
            chapterTitle: chapter.title,
            chapterUrl: chapter.url,
            resolvedHeaderJSON: resolvedHeader,
            store: store,
            session: session
        ))

        func cleanFragment(_ raw: String, engine: LegadoRuleEngine) -> String {
            guard let replaceRegex = ruleContent.replaceRegex, !replaceRegex.isEmpty else { return raw }
            return Self.applyReplaceRegex(replaceRegex, using: engine, to: raw)
        }

        let firstFragment = cleanFragment(try await engine.evaluateStringAsync(rule: ruleContent.content, in: resp.body), engine: engine)
        var fragments = [firstFragment]

        // Video/audio sources sometimes place the next episode's play page in `nextContentUrl`
        // for auto-play rather than multi-page prose continuation; never concatenate episodes.
        let isDirectMediaEpisode = source.isVideoSource
            || source.isAudioSource
            || Self.detectVideoStreamContent(firstFragment, baseUrl: resp.finalURL, forceVideo: false) != nil
            || Self.detectAudioStreamContent(firstFragment, baseUrl: resp.finalURL) != nil

        if !isDirectMediaEpisode,
           let nextRule = ruleContent.nextContentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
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
                        enabledCookieJar: source.enabledCookieJar,
                        concurrentRate: source.concurrentRate,
                        forceWebView: ruleContent.webView == true,
                        overrideWebJs: ruleContent.webJs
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
                    chapterTitle: chapter.title,
                    chapterUrl: chapter.url,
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

        return (text, resolvedHeader, resp.finalURL)
    }
}
