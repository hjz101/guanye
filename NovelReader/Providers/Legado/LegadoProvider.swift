import Foundation

struct LegadoDebugStep: Identifiable, Sendable {
    let id = UUID()
    let stage: String
    let success: Bool
    let summary: String
    let detail: String
    let durationMs: Int
}

/// Executes Legado 3.0 book source rules for search, book info, TOC, chapter content, and debugging.
struct LegadoProvider: BookContentProvider, Sendable {
    let source: LegadoBookSource
    let session: URLSession

    init(source: LegadoBookSource, session: URLSession = .shared) {
        self.source = source
        self.session = session
    }

    func search(keyword: String) async throws -> [SearchBookResult] {
        guard let searchUrl = source.searchUrl, !searchUrl.isEmpty else {
            throw BookProviderError.notConfigured("书源「\(source.bookSourceName)」未配置 searchUrl")
        }
        guard let ruleSearch = source.ruleSearch else {
            throw BookProviderError.notConfigured("书源「\(source.bookSourceName)」未配置 ruleSearch")
        }

        let response = try await LegadoNetwork.fetch(
            urlSpec: searchUrl,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: source.header,
            keyword: keyword,
            session: session
        )

        let engine = LegadoRuleEngine(baseUrl: response.finalURL, keyword: keyword)
        let items = try engine.evaluateList(rule: ruleSearch.bookList, in: response.body)

        var results: [SearchBookResult] = []
        for itemHTML in items.prefix(40) {
            let title = try engine.evaluateString(rule: ruleSearch.name, in: itemHTML)
            let bookUrl = try engine.evaluateString(rule: ruleSearch.bookUrl, in: itemHTML, isURL: true)
            guard !title.isEmpty, !bookUrl.isEmpty else { continue }

            let author = (try? engine.evaluateString(rule: ruleSearch.author, in: itemHTML)) ?? ""
            let intro = (try? engine.evaluateString(rule: ruleSearch.intro, in: itemHTML)) ?? ""
            let cover = try? engine.evaluateString(rule: ruleSearch.coverUrl, in: itemHTML, isURL: true)
            let latest = try? engine.evaluateString(rule: ruleSearch.lastChapter, in: itemHTML)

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

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        guard let ruleToc = source.ruleToc else {
            throw BookProviderError.notConfigured("书源未配置 ruleToc")
        }

        var targetTocURL = book.tocURL.isEmpty ? book.bookURL : book.tocURL
        var htmlBody = ""
        var finalURL = targetTocURL

        // If ruleBookInfo defines tocUrl, resolve it from the book detail page first
        if let tocRule = source.ruleBookInfo?.tocUrl, !tocRule.isEmpty, !book.bookURL.isEmpty {
            let infoResp = try await LegadoNetwork.fetch(
                urlSpec: book.bookURL,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: source.header,
                session: session
            )
            let infoEngine = LegadoRuleEngine(baseUrl: infoResp.finalURL)
            let extractedTocURL = try infoEngine.evaluateString(rule: tocRule, in: infoResp.body, isURL: true)
            if !extractedTocURL.isEmpty && extractedTocURL != infoResp.finalURL {
                targetTocURL = extractedTocURL
            } else {
                htmlBody = infoResp.body
                finalURL = infoResp.finalURL
            }
        }

        if htmlBody.isEmpty {
            let tocResp = try await LegadoNetwork.fetch(
                urlSpec: targetTocURL,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: source.header,
                session: session
            )
            htmlBody = tocResp.body
            finalURL = tocResp.finalURL
        }

        let tocEngine = LegadoRuleEngine(baseUrl: finalURL)
        let chapterItems = try tocEngine.evaluateList(rule: ruleToc.chapterList, in: htmlBody)

        var chapters: [ChapterMeta] = []
        for item in chapterItems {
            let name = try tocEngine.evaluateString(rule: ruleToc.chapterName, in: item)
            let url = try tocEngine.evaluateString(rule: ruleToc.chapterUrl, in: item, isURL: true)
            guard !name.isEmpty else { continue }
            chapters.append(ChapterMeta(
                index: chapters.count,
                title: name,
                url: url.isEmpty ? finalURL : url
            ))
        }

        return chapters
    }

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        guard let ruleContent = source.ruleContent else {
            throw BookProviderError.notConfigured("书源未配置 ruleContent")
        }
        guard !chapter.url.isEmpty else {
            throw BookProviderError.networkError("章节链接为空")
        }

        let resp = try await LegadoNetwork.fetch(
            urlSpec: chapter.url,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: source.header,
            session: session
        )

        let engine = LegadoRuleEngine(baseUrl: resp.finalURL)
        var text = try engine.evaluateString(rule: ruleContent.content, in: resp.body)

        if let replaceRegex = ruleContent.replaceRegex, !replaceRegex.isEmpty {
            let parts = replaceRegex.components(separatedBy: "##")
            if parts.count >= 2 {
                text = engine.applyRegex(pattern: parts[1], replacement: parts.count >= 3 ? parts[2] : "", to: text)
            }
        }

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw BookProviderError.parseError("未从页面提取到正文内容")
        }

        return text
    }

    // MARK: - 4-Stage Source Debugger

    func runDebugPipeline(keyword: String) async -> [LegadoDebugStep] {
        var steps: [LegadoDebugStep] = []

        // Stage 1: Search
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
                detail: searchResults.prefix(3).map { "\($0.title) · \($0.author)\n\($0.bookURL)" }.joined(separator: "\n---\n"),
                durationMs: ms
            ))
        } catch {
            let ms = Int(Date().timeIntervalSince(t1) * 1000)
            steps.append(LegadoDebugStep(stage: "1. 搜索解析", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            return steps
        }

        guard let firstBook = searchResults.first else { return steps }

        // Stage 2: TOC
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
                detail: chapters.prefix(5).map { "\($0.index + 1). \($0.title)\n\($0.url)" }.joined(separator: "\n"),
                durationMs: ms
            ))
        } catch {
            let ms = Int(Date().timeIntervalSince(t2) * 1000)
            steps.append(LegadoDebugStep(stage: "2. 详情与目录", success: false, summary: "失败", detail: error.localizedDescription, durationMs: ms))
            return steps
        }

        guard let firstChapter = chapters.first else { return steps }

        // Stage 3: Chapter Content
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
}
