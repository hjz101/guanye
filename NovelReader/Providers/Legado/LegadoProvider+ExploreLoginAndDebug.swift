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

        var mergedForm = store.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        for (key, value) in formValues {
            mergedForm[key] = value
        }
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
