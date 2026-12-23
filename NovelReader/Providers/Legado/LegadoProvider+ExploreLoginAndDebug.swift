import Foundation
import SwiftSoup

extension LegadoProvider {
    // MARK: - Explore Filter Action Runner (`type: "select"` / `"button"`)

    /// Executes a modern Legado `exploreUrl` filter action (e.g. `show(infoMap['模式'],'find_tab')`),
    /// injecting `infoMap` with all current filter values and the newly selected option.
    func executeExploreFilterAction(
        kind: LegadoExploreKind,
        selectedOption: String,
        allFilters: [LegadoExploreKind],
        executionTimeout: TimeInterval = 12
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
            session: session,
            executionTimeout: executionTimeout,
            suppressExploreRefreshBridge: true
        )

        let prelude = strippedLoginURLPrelude()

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
    /// inside the source's `jsLib` + `loginUrl` sandbox (or QingYue HTML TTS runtime) when needed.
    func resolveLoginUI() async -> [LegadoLoginUIItem] {
        if let html = source.qingyueHTMLScript {
            return await QingYueTTSRuntimePool.shared.resolveLoginUI(
                sourceKey: source.bookSourceUrl,
                html: html,
                store: store
            )
        }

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

    /// Reads the current persisted value of a `loginUi` `"type": "select"` / `"toggle"` item from source variables,
    /// login info, or getter action (e.g. `hqbl('评论')`), falling back to its default/first option.
    func resolveLoginUISelectValue(for item: LegadoLoginUIItem) async -> String {
        let loginMap = store.getLoginInfoMap(sourceKey: source.bookSourceUrl)

        if item.isToggle {
            let options = item.toggleOptions
            if let saved = loginMap[item.name]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !saved.isEmpty,
               options.contains(saved) {
                return saved
            }
            if let def = item.defaultValue, !def.isEmpty { return def }
            return options.first ?? ""
        }

        if let dict = Self.sourceVariableDictionary(sourceURL: source.bookSourceUrl, store: store),
           let val = dict[item.name] {
            let str = String(describing: val).trimmingCharacters(in: .whitespacesAndNewlines)
            if !str.isEmpty { return str }
        }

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

    /// Updates a `loginUi` `"type": "select"` / `"toggle"` item inside `loginInfoMap` (and `source.getVariable()`
    /// when not exclusively driven by a toggle script), and invokes any mutating JS handler if configured.
    func applyLoginUISelectChange(
        item: LegadoLoginUIItem,
        selectedValue: String,
        formValues: [String: String]
    ) async throws -> String {
        let trimmedAction = item.action?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !(item.isToggle && !trimmedAction.isEmpty) {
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
        }

        var mergedForm = store.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        for (key, value) in formValues {
            mergedForm[key] = value
        }
        mergedForm[item.name] = selectedValue
        if let data = try? JSONSerialization.data(withJSONObject: mergedForm),
           let jsonStr = String(data: data, encoding: .utf8) {
            store.putLoginInfo(jsonStr, sourceKey: source.bookSourceUrl)
        }

        if !trimmedAction.isEmpty && (item.isToggle || trimmedAction.contains("show(") || trimmedAction.contains("infoMap")) {
            let mapJSON = (try? JSONSerialization.data(withJSONObject: mergedForm))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let config = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                store: store,
                session: session
            )
            let script = "var infoMap = result || {}; var info = infoMap;\n\(trimmedAction)"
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
        if let html = source.qingyueHTMLScript {
            return try await QingYueTTSRuntimePool.shared.executeLoginAction(
                action: action,
                sourceKey: source.bookSourceUrl,
                html: html,
                formValues: formValues,
                store: store
            )
        }

        let jsonData = try JSONSerialization.data(withJSONObject: formValues)
        let formJSON = String(data: jsonData, encoding: .utf8) ?? "{}"

        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: source.bookSourceUrl,
            store: store,
            session: session,
            executionTimeout: 180
        )

        let script = """
        var infoMap = result || {};
        var info = infoMap;
        \(action)
        """

        return try await LegadoJSSandbox.evaluateAsync(
            script: script,
            result: formJSON,
            config: config,
            parseResultAsJSON: true,
            extraPrelude: strippedLoginURLPrelude()
        )
    }

    private func strippedLoginURLPrelude() -> String {
        let raw = (source.loginUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("@js:") {
            return String(raw.dropFirst(4))
        }
        if let s = raw.range(of: "<js>"), let e = raw.range(of: "</js>") {
            return String(raw[s.upperBound..<e.lowerBound])
        }
        let lower = raw.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return ""
        }
        return raw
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

        if let doc = try? SwiftSoup.parseBodyFragment(trimmed), let body = doc.body(),
           let plain = try? LegadoRuleEngine.extractStructuredPlainText(
               from: body,
               removingSelectors: "script, style, comment, img"
           ),
           !plain.isEmpty {
            return plain
        }

        return trimmed
    }

    // MARK: - Content Event Callbacks, Pay Action & SubContent (LRC)

    var supportsCustomButtonAction: Bool {
        source.customButton == true
            && !(source.ruleContent?.callBackJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var supportsEventListener: Bool {
        source.eventListener == true
            && !(source.ruleContent?.callBackJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var supportsAuthorCallback: Bool {
        guard supportsEventListener,
              let js = source.ruleContent?.callBackJs else { return false }
        return js.contains("clickAuthor")
    }

    var supportsPayAction: Bool {
        !(source.ruleContent?.payAction?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var supportsSubContent: Bool {
        !(source.ruleContent?.subContent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// Executes `ruleContent.callBackJs` with `event` (`clickCustomButton`, `clickAuthor`, `addBookShelf`, `delBookShelf`),
    /// `book`, and optional `chapter` injected into the source's `jsLib` sandbox.
    @discardableResult
    func runContentCallback(
        event: String,
        book: BookDescriptor,
        chapter: ChapterMeta? = nil,
        executionTimeout: TimeInterval = 30
    ) async throws -> Bool {
        guard let rawJS = source.ruleContent?.callBackJs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawJS.isEmpty else {
            return false
        }
        let bodyScript: String = {
            if rawJS.hasPrefix("@js:") { return String(rawJS.dropFirst(4)) }
            if let s = rawJS.range(of: "<js>"), let e = rawJS.range(of: "</js>") {
                return String(rawJS[s.upperBound..<e.lowerBound])
            }
            return rawJS
        }()
        let resolvedHeader = try? await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let bookSnapshot = LegadoJSBookSnapshot(
            id: book.id.uuidString,
            name: book.title,
            bookUrl: book.bookURL,
            tocUrl: book.tocURL,
            durChapterIndex: chapter?.index ?? 0,
            durChapterTitle: chapter?.title ?? ""
        )
        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: chapter?.url.isEmpty == false ? chapter!.url : (book.tocURL.isEmpty ? book.bookURL : book.tocURL),
            book: bookSnapshot,
            chapterIndex: chapter?.index ?? 0,
            chapterTitle: chapter?.title ?? "",
            chapterUrl: chapter?.url ?? "",
            resolvedHeaderJSON: resolvedHeader,
            store: store,
            session: session,
            executionTimeout: executionTimeout
        )
        let eventJSON = (try? JSONSerialization.data(withJSONObject: [event]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let script = """
        var event = (\(eventJSON))[0];
        \(bodyScript)
        """
        let output = try await LegadoJSSandbox.evaluateAsync(
            script: script,
            result: "",
            config: config,
            parseResultAsJSON: false,
            extraPrelude: strippedLoginURLPrelude()
        )
        return output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
    }

    /// Executes `ruleContent.payAction` for the given chapter, returning `true` when purchase/unlock succeeded.
    @discardableResult
    func runPayAction(
        book: BookDescriptor,
        chapter: ChapterMeta,
        executionTimeout: TimeInterval = 30
    ) async throws -> Bool {
        guard let rawJS = source.ruleContent?.payAction?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawJS.isEmpty else {
            return false
        }
        let bodyScript: String = {
            if rawJS.hasPrefix("@js:") { return String(rawJS.dropFirst(4)) }
            if let s = rawJS.range(of: "<js>"), let e = rawJS.range(of: "</js>") {
                return String(rawJS[s.upperBound..<e.lowerBound])
            }
            return rawJS
        }()
        let resolvedHeader = try? await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let bookSnapshot = LegadoJSBookSnapshot(
            id: book.id.uuidString,
            name: book.title,
            bookUrl: book.bookURL,
            tocUrl: book.tocURL,
            durChapterIndex: chapter.index,
            durChapterTitle: chapter.title
        )
        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: chapter.url,
            book: bookSnapshot,
            chapterIndex: chapter.index,
            chapterTitle: chapter.title,
            chapterUrl: chapter.url,
            resolvedHeaderJSON: resolvedHeader,
            store: store,
            session: session,
            executionTimeout: executionTimeout
        )
        let output = try await LegadoJSSandbox.evaluateAsync(
            script: bodyScript,
            result: "",
            config: config,
            parseResultAsJSON: false,
            extraPrelude: strippedLoginURLPrelude()
        )
        return output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
    }

    /// Evaluates `ruleContent.subContent` (e.g. LRC subtitles for audiobook sources) against the chapter URL response.
    func fetchSubContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        guard let subRule = source.ruleContent?.subContent?.trimmingCharacters(in: .whitespacesAndNewlines),
              !subRule.isEmpty,
              !chapter.url.isEmpty else {
            return ""
        }
        let resolvedHeader = try? await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
        let resp = try await LegadoNetwork.fetch(
            urlSpec: chapter.url,
            baseUrl: source.bookSourceUrl,
            sourceHeaderJSON: resolvedHeader,
            store: store,
            session: session,
            sourceKey: source.bookSourceUrl,
            enabledCookieJar: source.enabledCookieJar,
            concurrentRate: source.concurrentRate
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
        return try await engine.evaluateStringAsync(rule: subRule, in: resp.body)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct LRCSubtitleLine: Sendable, Equatable {
        let time: Double
        let text: String
    }

    /// Parses standard `[mm:ss.xx]` / `[mm:ss]` LRC text into time-sorted lines (or untimed paragraphs as fallback).
    static func parseLRCSubtitles(_ raw: String) -> [LRCSubtitleLine] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        var timed: [LRCSubtitleLine] = []
        var plainLines: [String] = []

        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let ns = line as NSString
            let matches = tagRegex?.matches(in: line, range: NSRange(location: 0, length: ns.length)) ?? []
            if matches.isEmpty {
                // Skip LRC metadata tags like [ti:...], [ar:...], [al:...], [by:...]
                if line.hasPrefix("[") && line.hasSuffix("]") && line.contains(":") {
                    continue
                }
                plainLines.append(line)
                continue
            }
            var content = line
            for m in matches.reversed() {
                content = (content as NSString).replacingCharacters(in: m.range, with: "")
            }
            let cleanText = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }
            for m in matches {
                guard m.numberOfRanges >= 3 else { continue }
                let minutes = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var fraction: Double = 0
                if m.numberOfRanges >= 4 && m.range(at: 3).location != NSNotFound {
                    let fracStr = ns.substring(with: m.range(at: 3))
                    if let rawFrac = Double(fracStr) {
                        fraction = rawFrac / pow(10.0, Double(fracStr.count))
                    }
                }
                timed.append(LRCSubtitleLine(time: minutes * 60 + seconds + fraction, text: cleanText))
            }
        }

        if !timed.isEmpty {
            return timed.sorted { $0.time < $1.time }
        }
        return plainLines.map { LRCSubtitleLine(time: -1, text: $0) }
    }
}
