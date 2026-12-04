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
}

/// Executes Legado 3.0 book source rules (including `jsLib`, JS `searchUrl`, `data:;base64`,
/// `ruleBookInfo.init`, `loginUrl` actions, TOC, chapter content, and 3-stage debugger).
struct LegadoProvider: BookContentProvider, Sendable {
    let source: LegadoBookSource
    let store: LegadoRuntimeStore
    let session: URLSession

    init(source: LegadoBookSource, store: LegadoRuntimeStore = .shared, session: URLSession = .shared) {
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
        let resolvedHeader = await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)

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
            session: session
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

        let items = try await engine.evaluateListAsync(rule: ruleSearch.bookList, in: response.body)

        var results: [SearchBookResult] = []
        for itemRaw in items.prefix(40) {
            let isJSONItem = itemRaw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
            let title = try await engine.evaluateStringAsync(rule: ruleSearch.name, in: itemRaw, parseJSResultAsJSON: isJSONItem)
            let bookUrl = try await engine.evaluateStringAsync(rule: ruleSearch.bookUrl, in: itemRaw, isURL: true, parseJSResultAsJSON: isJSONItem)
            guard !title.isEmpty, !bookUrl.isEmpty else { continue }

            let author = (try? await engine.evaluateStringAsync(rule: ruleSearch.author, in: itemRaw, parseJSResultAsJSON: isJSONItem)) ?? ""
            let intro = (try? await engine.evaluateStringAsync(rule: ruleSearch.intro, in: itemRaw, parseJSResultAsJSON: isJSONItem)) ?? ""
            let cover = try? await engine.evaluateStringAsync(rule: ruleSearch.coverUrl, in: itemRaw, isURL: true, parseJSResultAsJSON: isJSONItem)
            let latest = try? await engine.evaluateStringAsync(rule: ruleSearch.lastChapter, in: itemRaw, parseJSResultAsJSON: isJSONItem)

            results.append(SearchBookResult(
                id: "legado:\(source.bookSourceUrl):\(bookUrl)",
                title: title,
                author: author.isEmpty ? "未知作者" : author,
                intro: intro,
                coverURL: (cover?.isEmpty == false) ? cover : nil,
                bookURL: bookUrl,
                tocURL: bookUrl,
                latestChapter: (latest?.isEmpty == false) ? latest : nil,
                sourceName: source.bookSourceName,
                sourceIdentifier: source.bookSourceUrl,
                sourceType: .legadoSource
            ))
        }

        return results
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

        // 1. JSON array format: [{"title":"热榜","url":"https://..."}]
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            var kinds: [LegadoExploreKind] = []
            for (idx, item) in arr.enumerated() {
                let title = (item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let url = (item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
        let resolvedHeader = await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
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
            session: session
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

        let items = try await engine.evaluateListAsync(rule: rule.bookList, in: response.body)
        var results: [SearchBookResult] = []
        for itemRaw in items.prefix(50) {
            let isJSONItem = itemRaw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
            let title = try await engine.evaluateStringAsync(rule: rule.name, in: itemRaw, parseJSResultAsJSON: isJSONItem)
            let bookUrl = try await engine.evaluateStringAsync(rule: rule.bookUrl, in: itemRaw, isURL: true, parseJSResultAsJSON: isJSONItem)
            guard !title.isEmpty, !bookUrl.isEmpty else { continue }

            let author = (try? await engine.evaluateStringAsync(rule: rule.author, in: itemRaw, parseJSResultAsJSON: isJSONItem)) ?? ""
            let intro = (try? await engine.evaluateStringAsync(rule: rule.intro, in: itemRaw, parseJSResultAsJSON: isJSONItem)) ?? ""
            let cover = try? await engine.evaluateStringAsync(rule: rule.coverUrl, in: itemRaw, isURL: true, parseJSResultAsJSON: isJSONItem)
            let latest = try? await engine.evaluateStringAsync(rule: rule.lastChapter, in: itemRaw, parseJSResultAsJSON: isJSONItem)

            results.append(SearchBookResult(
                id: "legado:\(source.bookSourceUrl):\(bookUrl)",
                title: title,
                author: author.isEmpty ? "未知作者" : author,
                intro: intro,
                coverURL: (cover?.isEmpty == false) ? cover : nil,
                bookURL: bookUrl,
                tocURL: bookUrl,
                latestChapter: (latest?.isEmpty == false) ? latest : nil,
                sourceName: source.bookSourceName,
                sourceIdentifier: source.bookSourceUrl,
                sourceType: .legadoSource
            ))
        }
        return results
    }

    // MARK: - Book Info & Chapters (TOC)

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        guard let ruleToc = source.ruleToc else {
            throw BookProviderError.notConfigured("书源未配置 ruleToc")
        }

        let varBag = LegadoVarBag()
        let resolvedHeader = await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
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
                session: session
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
                session: session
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

        let chapterItems = try await tocEngine.evaluateListAsync(rule: ruleToc.chapterList, in: htmlBody)

        var chapters: [ChapterMeta] = []
        chapters.reserveCapacity(chapterItems.count)

        for item in chapterItems {
            let isJSONItem = item.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
            let name = try await tocEngine.evaluateStringAsync(rule: ruleToc.chapterName, in: item, parseJSResultAsJSON: isJSONItem)
            let url = try await tocEngine.evaluateStringAsync(rule: ruleToc.chapterUrl, in: item, isURL: true, parseJSResultAsJSON: isJSONItem)
            guard !name.isEmpty else { continue }
            chapters.append(ChapterMeta(
                index: chapters.count,
                title: name,
                url: url.isEmpty ? finalURL : url
            ))
        }

        return chapters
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

        let resolvedHeader = await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)

        let resp = try await LegadoNetwork.fetch(
            urlSpec: chapter.url,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: resolvedHeader,
            store: store,
            session: session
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

        var text = try await engine.evaluateStringAsync(rule: ruleContent.content, in: resp.body)

        if let replaceRegex = ruleContent.replaceRegex, !replaceRegex.isEmpty {
            let parts = replaceRegex.components(separatedBy: "##")
            if parts.count >= 2 {
                text = engine.applyRegex(pattern: parts[1], replacement: parts.count >= 3 ? parts[2] : "", to: text)
            }
        }

        let parsed = ChapterCommentParser.parse(text, sourceBaseURL: source.bookSourceUrl)
        let cleanProse = parsed.plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanProse.isEmpty {
            throw BookProviderError.parseError("未从页面提取到正文内容")
        }

        return ParsedStructuredChapter(plainText: cleanProse, comments: parsed.comments)
    }

    // MARK: - Login UI Action Runner

    func executeLoginAction(action: String, formValues: [String: String]) async throws -> String {
        let jsonData = try JSONSerialization.data(withJSONObject: formValues)
        let formJSON = String(data: jsonData, encoding: .utf8) ?? "{}"

        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            store: store,
            session: session
        )

        // Strip leading `@js:` or `<js>` wrapper from `loginUrl` if present
        var prelude = source.loginUrl ?? ""
        if prelude.hasPrefix("@js:") {
            prelude = String(prelude.dropFirst(4))
        } else if let s = prelude.range(of: "<js>"), let e = prelude.range(of: "</js>") {
            prelude = String(prelude[s.upperBound..<e.lowerBound])
        }

        return try await LegadoJSSandbox.evaluateAsync(
            script: action,
            result: formJSON,
            config: config,
            parseResultAsJSON: true,
            extraPrelude: prelude
        )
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
            sourceType: .legadoSource,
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
