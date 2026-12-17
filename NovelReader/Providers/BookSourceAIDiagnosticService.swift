import Foundation

/// Single field-level change proposed by AI when repairing a Legado 3.0 book source.
struct SourcePatchDiff: Identifiable, Equatable, Sendable {
    let fieldPath: String
    let beforeValue: String
    let afterValue: String

    var id: String { fieldPath }
}

/// Validated AI diagnosis + ready-to-apply patched Legado 3.0 book source.
struct BookSourceAIDiagnosis: Sendable {
    let summary: String
    let rootCause: String
    let failedStage: String
    let patchedSource: LegadoBookSource
    let patchedJSON: String
    let diffs: [SourcePatchDiff]
    let executedDebugSteps: [LegadoDebugStep]
    let probedURLSummary: String?
}

struct BookSourceAIGeneratedDraft: Sendable {
    let summary: String
    let source: LegadoBookSource
    let prettyJSON: String
}

/// Uses the user's configured AI companion endpoint to diagnose broken Legado 3.0 rules,
/// fetch live DOM snapshots of the failing stage, compute safe field-level merge patches,
/// or draft a new book source from a target webpage URL.
enum BookSourceAIDiagnosticService {
    enum ServiceError: LocalizedError {
        case aiNotConfigured
        case invalidURL
        case invalidAIResponse(String)
        case invalidPatchedSource

        var errorDescription: String? {
            switch self {
            case .aiNotConfigured:
                return "尚未配置 AI 接口，请先前往「设置 → AI 伴读」填写 API Key 与模型。"
            case .invalidURL:
                return "请输入有效的 http:// 或 https:// 网页地址。"
            case .invalidAIResponse(let detail):
                return "AI 返回格式未能解析：\(detail)"
            case .invalidPatchedSource:
                return "AI 生成的书源缺少必要字段（bookSourceUrl / bookSourceName）或结构无效。"
            }
        }
    }

    // MARK: - Live AI Operations

    @MainActor
    static func diagnose(
        source: LegadoBookSource,
        debugSteps: [LegadoDebugStep],
        userErrorNote: String = "",
        testKeyword: String = "凡人",
        onProgress: (@MainActor (String) -> Void)? = nil
    ) async throws -> BookSourceAIDiagnosis {
        let store = AIReadingCompanionStore.shared
        let config = try store.captureRequestConfiguration()
        let keyword = testKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "凡人" : testKeyword.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Run live debug pipeline automatically if caller did not supply steps yet.
        let effectiveSteps: [LegadoDebugStep]
        if debugSteps.isEmpty {
            onProgress?("1/3 正在自动运行单源调试定位故障阶段…")
            let provider = LegadoProvider(source: source)
            effectiveSteps = await provider.runDebugPipeline(keyword: keyword)
        } else {
            effectiveSteps = debugSteps
        }

        // 2. Fetch a real DOM / response snapshot for the failing stage so AI inspects actual HTML.
        onProgress?("2/3 正在抓取故障页面真实 HTML 结构…")
        let probe = await fetchLiveDiagnosticSample(source: source, debugSteps: effectiveSteps, keyword: keyword)

        // 3. Build compact rule-first source snapshot (never lets huge jsLib truncate core rules).
        let sourceSnapshot = buildCompactSourceContext(for: source)
        let stepsSummary = effectiveSteps.isEmpty
            ? "（未获取到单源调试日志）"
            : effectiveSteps.map { step in
                let flag = step.success ? "成功" : "失败"
                return "[\(step.stage)] \(flag) (\(step.durationMs)ms): \(step.summary)\n\(String(step.detail.prefix(600)))"
            }.joined(separator: "\n---\n")

        let systemPrompt = """
        你是精通阅读 3.0（Legado）书源规则的工程师，擅长 CSS 选择器、JSONPath、XPath、正则 ##、@js 与搜索/目录/正文规则排错。
        请严格仅输出单个 JSON 对象（可以用 ```json 包裹，不要在 JSON 之外夹带多余花括号或无关文字），字段如下：
        {
          "summary": "一句话总结修复方案",
          "rootCause": "结合真实响应 HTML / 状态码指出具体故障原因",
          "failedStage": "搜索 / 详情 / 目录 / 正文 / 登录 之一",
          "patches": {
            "只放确需修改的 Legado 3.0 顶层或子规则字段，例如 searchUrl / header / ruleSearch / ruleBookInfo / ruleToc / ruleContent（未修改字段不要输出）"
          }
        }
        严格要求：
        1. 优先根据下方【故障页面真实响应样本】中的实际标签、class、id、href、属性名来编写 CSS 选择器，禁止凭空猜测不存在的 class。
        2. 只在 patches 里输出需要修复的字段；未提及字段（如 jsLib、loginUrl、exploreUrl）会自动原样保留，不要清空它们。
        3. 若目标站点返回 403/504/404 或 Cloudflare/验证码拦盾无法仅靠 CSS 修复，请在 rootCause 如实说明。
        """

        let userPrompt = """
        请诊断并修复以下 Legado 3.0 书源（测试关键词：\(keyword)）：

        【用户反馈 / 报错现象】
        \(userErrorNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请结合调试日志与真实页面响应定位失效规则" : userErrorNote)

        【单源调试流水线日志】
        \(String(stepsSummary.prefix(2_400)))

        【故障页面真实响应样本】
        \(probe.promptBlock)

        【当前书源核心规则（已保留核心字段）】
        \(sourceSnapshot)
        """

        onProgress?("3/3 正在调用 AI 分析页面 DOM 并生成精准补丁…")
        let raw = try await store.askWithPrompt(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: 4_096,
            configuration: config
        )
        return try parseDiagnosisResponse(
            raw,
            original: source,
            executedDebugSteps: effectiveSteps,
            probedURLSummary: probe.summary
        )
    }

    @MainActor
    static func generateDraft(
        fromSiteURL rawURL: String,
        sampleKeyword: String = ""
    ) async throws -> BookSourceAIGeneratedDraft {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            throw ServiceError.invalidURL
        }

        let store = AIReadingCompanionStore.shared
        let config = try store.captureRequestConfiguration()

        // Fetch a lightweight truncated HTML sample so the model sees real DOM structure.
        var htmlSample = "（页面未能直接抓取，请基于常见站点结构生成可调试模板）"
        if let resp = try? await LegadoNetwork.fetch(
            urlSpec: trimmed,
            baseUrl: "\(scheme)://\(host)",
            sourceKey: "\(scheme)://\(host)",
            enabledCookieJar: false
        ), !resp.body.isEmpty {
            let cleaned = stripNoiseTags(from: resp.body)
            htmlSample = "HTTP \(resp.statusCode) (\(resp.finalURL))\n" + String(cleaned.prefix(4_500))
        }

        let origin = "\(scheme)://\(host)"
        let systemPrompt = """
        你是阅读 3.0（Legado）书源构建助手。根据目标站点地址与 HTML 结构样本，生成一份可直接导入并调试的 Legado 3.0 书源 JSON 草稿。
        请严格返回单个 JSON 对象（可用 ```json 代码块包裹）：
        {
          "summary": "简述已识别的站点结构与需进一步微调之处",
          "source": {
            "bookSourceName": "...",
            "bookSourceUrl": "\(origin)",
            "bookSourceGroup": "AI生成草稿",
            "bookSourceType": 0,
            "enabled": true,
            "searchUrl": "...",
            "ruleSearch": { "bookList": "...", "name": "...", "author": "...", "bookUrl": "..." },
            "ruleBookInfo": { "name": "...", "author": "...", "intro": "...", "coverUrl": "...", "tocUrl": "..." },
            "ruleToc": { "chapterList": "...", "chapterName": "...", "chapterUrl": "..." },
            "ruleContent": { "content": "..." }
          }
        }
        """

        let userPrompt = """
        目标网址：\(trimmed)
        参考测试关键词：\(sampleKeyword.isEmpty ? "测试" : sampleKeyword)

        【网页 HTML 结构节选】
        \(htmlSample)
        """

        let raw = try await store.askWithPrompt(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: 4_096,
            configuration: config
        )
        return try parseGeneratedSourceResponse(raw)
    }

    // MARK: - Pure Parsing, Safe Merge & Diffing (Deterministic & Unit-Testable)

    static func parseDiagnosisResponse(
        _ rawResponse: String,
        original: LegadoBookSource,
        executedDebugSteps: [LegadoDebugStep] = [],
        probedURLSummary: String? = nil
    ) throws -> BookSourceAIDiagnosis {
        guard let obj = extractBestJSONObject(
            from: rawResponse,
            preferredKeys: ["patches", "patchedSource", "source", "rootCause", "summary"]
        ) else {
            let snippet = String(rawResponse.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            throw ServiceError.invalidAIResponse("未在回复中找到合法 JSON 对象（片段：\(snippet)）")
        }

        let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "已完成书源规则分析"
        let rootCause = (obj["rootCause"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "规则字段与站点最新页面结构不匹配"
        let failedStage = (obj["failedStage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "规则解析"

        let patchDict: [String: Any]
        if let incremental = obj["patches"] as? [String: Any] {
            patchDict = incremental
        } else if let full = obj["patchedSource"] as? [String: Any] {
            patchDict = full
        } else if let alt = obj["source"] as? [String: Any] {
            patchDict = alt
        } else if obj["bookSourceUrl"] != nil || obj["ruleSearch"] != nil || obj["ruleToc"] != nil || obj["ruleContent"] != nil {
            patchDict = obj
        } else {
            throw ServiceError.invalidPatchedSource
        }

        let patchedSource = try applySafePatch(patchDict, to: original)
        let diffs = computeDiffs(original: original, patched: patchedSource)
        return BookSourceAIDiagnosis(
            summary: summary,
            rootCause: rootCause,
            failedStage: failedStage,
            patchedSource: patchedSource,
            patchedJSON: patchedSource.toPrettyJSONString(),
            diffs: diffs,
            executedDebugSteps: executedDebugSteps,
            probedURLSummary: probedURLSummary
        )
    }

    static func parseGeneratedSourceResponse(_ rawResponse: String) throws -> BookSourceAIGeneratedDraft {
        guard let obj = extractBestJSONObject(
            from: rawResponse,
            preferredKeys: ["source", "bookSourceUrl", "bookSourceName"]
        ) else {
            throw ServiceError.invalidAIResponse("未在回复中找到合法 JSON 对象")
        }

        let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "已生成书源草稿，请导入后运行单源调试验证"
        let sourceDict: [String: Any]
        if let nested = obj["source"] as? [String: Any] {
            sourceDict = nested
        } else if obj["bookSourceUrl"] != nil {
            sourceDict = obj
        } else {
            throw ServiceError.invalidPatchedSource
        }

        guard let sourceData = try? JSONSerialization.data(withJSONObject: sourceDict, options: []),
              let parsed = try? JSONDecoder().decode(LegadoBookSource.self, from: sourceData),
              !parsed.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !parsed.bookSourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceError.invalidPatchedSource
        }

        return BookSourceAIGeneratedDraft(
            summary: summary,
            source: parsed,
            prettyJSON: parsed.toPrettyJSONString()
        )
    }

    /// Deep-merges AI patch fields onto the original `LegadoBookSource` JSON so untouched fields
    /// (`jsLib`, `loginUrl`, `loginUi`, `exploreUrl`, `customButton`, `eventListener`, etc.) are NEVER wiped.
    /// Also supports dotted paths like `"ruleToc.chapterList": ".list a"`.
    static func applySafePatch(_ patchDict: [String: Any], to original: LegadoBookSource) throws -> LegadoBookSource {
        guard let origData = try? JSONEncoder().encode(original),
              var merged = (try? JSONSerialization.jsonObject(with: origData)) as? [String: Any] else {
            throw ServiceError.invalidPatchedSource
        }

        let normalizedPatch = expandDottedKeys(patchDict)
        let protectedLargeKeys: Set<String> = ["jsLib", "loginUrl", "loginUi", "exploreUrl", "customButton", "eventListener"]

        func merge(into target: inout [String: Any], patch: [String: Any], isTopLevel: Bool) {
            for (key, rawVal) in patch {
                if rawVal is NSNull { continue }
                if isTopLevel && (key == "bookSourceUrl" || key == "bookSourceName") {
                    if let s = rawVal as? String, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        continue
                    }
                }
                // Guard against AI accidentally truncating or emptying large script fields it didn't see in full.
                if isTopLevel && protectedLargeKeys.contains(key),
                   let origStr = target[key] as? String, origStr.count > 400,
                   let newStr = rawVal as? String {
                    let trimmedNew = newStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedNew.isEmpty || trimmedNew.contains("/* 省略") || trimmedNew.contains("...") && trimmedNew.count < origStr.count / 2 {
                        continue
                    }
                }
                if let subPatch = rawVal as? [String: Any] {
                    var existingSub = (target[key] as? [String: Any]) ?? [:]
                    merge(into: &existingSub, patch: subPatch, isTopLevel: false)
                    target[key] = existingSub
                } else {
                    target[key] = rawVal
                }
            }
        }

        merge(into: &merged, patch: normalizedPatch, isTopLevel: true)
        // Always keep original bookSourceUrl if AI accidentally omitted or blanked it.
        if (merged["bookSourceUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            merged["bookSourceUrl"] = original.bookSourceUrl
        }
        if (merged["bookSourceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            merged["bookSourceName"] = original.bookSourceName
        }

        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged, options: []),
              let decoded = try? JSONDecoder().decode(LegadoBookSource.self, from: mergedData),
              !decoded.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !decoded.bookSourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceError.invalidPatchedSource
        }
        return decoded
    }

    private static func expandDottedKeys(_ dict: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in dict {
            let parts = k.split(separator: ".").map(String.init)
            if parts.count >= 2 {
                insertNested(into: &out, path: parts, value: v)
            } else if let sub = v as? [String: Any] {
                if var existing = out[k] as? [String: Any] {
                    for (sk, sv) in expandDottedKeys(sub) { existing[sk] = sv }
                    out[k] = existing
                } else {
                    out[k] = expandDottedKeys(sub)
                }
            } else {
                out[k] = v
            }
        }
        return out
    }

    private static func insertNested(into dict: inout [String: Any], path: [String], value: Any) {
        guard let head = path.first else { return }
        if path.count == 1 {
            dict[head] = value
            return
        }
        var child = (dict[head] as? [String: Any]) ?? [:]
        insertNested(into: &child, path: Array(path.dropFirst()), value: value)
        dict[head] = child
    }

    /// Builds a rule-first JSON context for AI diagnosis so huge `jsLib`/`exploreUrl` never crowd out `ruleSearch`/`ruleToc`/`ruleContent`.
    static func buildCompactSourceContext(for source: LegadoBookSource) -> String {
        guard let data = try? JSONEncoder().encode(source),
              var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return String(source.toPrettyJSONString().prefix(6_000))
        }
        for largeKey in ["jsLib", "loginUrl", "loginUi", "exploreUrl", "bookSourceComment"] {
            if let str = dict[largeKey] as? String, str.count > 1_200 {
                dict[largeKey] = String(str.prefix(1_200)) + "\n/* 省略其余 \(str.count - 1_200) 字符，应用补丁时会自动保留原字段 */"
            }
        }
        guard let compactData = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
              let compactStr = String(data: compactData, encoding: .utf8) else {
            return String(source.toPrettyJSONString().prefix(6_000))
        }
        return String(compactStr.prefix(8_000))
    }

    /// Extracts the most relevant valid JSON object from an AI reply, ignoring `<think>` blocks
    /// and incidental prose braces like `{{key}}` or `{page}`.
    static func extractBestJSONObject(from text: String, preferredKeys: [String]) -> [String: Any]? {
        let stripped = stripThinkingBlocks(from: text)
        var candidates: [String] = []

        // 1. Prioritize fenced ```json ... ``` or ``` ... ``` code blocks.
        if let regex = try? NSRegularExpression(pattern: #"```(?:json|JSON)?\s*([\s\S]*?)```"#) {
            let ns = stripped as NSString
            let matches = regex.matches(in: stripped, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 2 {
                candidates.append(ns.substring(with: m.range(at: 1)))
            }
        }

        // 2. Scan all balanced top-level `{ ... }` segments in stripped text (so `{{key}}` in prose never hijacks extraction).
        candidates.append(contentsOf: allBalancedJSONObjects(in: stripped))

        var bestMatch: ([String: Any], Int)?
        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
                  let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let score = preferredKeys.reduce(0) { acc, key in
                acc + (obj[key] != nil ? 10 : 0)
            } + min(obj.count, 5)
            if bestMatch == nil || score > bestMatch!.1 {
                bestMatch = (obj, score)
            }
        }
        return bestMatch?.0
    }

    static func extractJSONObject(from text: String) -> String? {
        let stripped = stripThinkingBlocks(from: text)
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil {
            return trimmed
        }
        for candidate in allBalancedJSONObjects(in: stripped) {
            if let data = candidate.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil {
                return candidate
            }
        }
        return nil
    }

    private static func stripThinkingBlocks(from text: String) -> String {
        text.replacingOccurrences(
            of: #"(?is)<think\b[^>]*>.*?</think>"#,
            with: "",
            options: .regularExpression
        )
    }

    private static func allBalancedJSONObjects(in text: String) -> [String] {
        var results: [String] = []
        var startIdx: String.Index?
        var depth = 0
        var inString = false
        var escaped = false

        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    if depth == 0 { startIdx = idx }
                    depth += 1
                } else if ch == "}" {
                    if depth > 0 {
                        depth -= 1
                        if depth == 0, let start = startIdx {
                            results.append(String(text[start...idx]))
                            startIdx = nil
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return results
    }

    // MARK: - Live Diagnostic HTML Probe

    private struct LiveProbeResult {
        let summary: String?
        let promptBlock: String
    }

    private static func fetchLiveDiagnosticSample(
        source: LegadoBookSource,
        debugSteps: [LegadoDebugStep],
        keyword: String
    ) async -> LiveProbeResult {
        let targetSpec = resolveProbeTargetURL(source: source, debugSteps: debugSteps)
        guard !targetSpec.isEmpty else {
            return LiveProbeResult(summary: nil, promptBlock: "（无可用探测 URL）")
        }

        let resolvedHeader = try? await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: .shared)
        var effectiveSpec = targetSpec
        if targetSpec.contains("<js>") || targetSpec.contains("@js:") {
            let cfg = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                keyword: keyword,
                page: 1,
                resolvedHeaderJSON: resolvedHeader
            )
            let engine = LegadoRuleEngine(config: cfg)
            if let evaluated = try? await engine.evaluateStringAsync(rule: targetSpec, in: ""), !evaluated.isEmpty {
                effectiveSpec = evaluated
            } else {
                effectiveSpec = source.bookSourceUrl
            }
        } else if targetSpec.contains("{{") && targetSpec.contains("}}") && !targetSpec.contains("{{key}}") {
            let cfg = LegadoJSContextConfig(
                source: source,
                baseUrl: source.bookSourceUrl,
                keyword: keyword,
                page: 1,
                resolvedHeaderJSON: resolvedHeader
            )
            let engine = LegadoRuleEngine(config: cfg)
            if let expanded = try? await engine.expandURLTemplatesAsync(in: targetSpec), !expanded.isEmpty {
                effectiveSpec = expanded
            }
        }

        do {
            let resp = try await LegadoNetwork.fetch(
                urlSpec: effectiveSpec,
                baseUrl: source.bookSourceUrl,
                sourceHeaderJSON: resolvedHeader,
                keyword: keyword,
                page: 1,
                store: .shared,
                sourceKey: source.bookSourceUrl,
                enabledCookieJar: source.enabledCookieJar
            )
            let cleaned = stripNoiseTags(from: resp.body)
            let sample = String(cleaned.prefix(4_200))
            let summary = "已探测 HTTP \(resp.statusCode) · \(resp.finalURL)（\(resp.body.count) 字符）"
            let block = """
            请求目标：\(effectiveSpec)
            最终响应：HTTP \(resp.statusCode) · \(resp.finalURL)（原始长度 \(resp.body.count) 字符）
            响应内容节选（已去除 script/style/svg）：
            \(sample.isEmpty ? "（响应体为空）" : sample)
            """
            return LiveProbeResult(summary: summary, promptBlock: block)
        } catch {
            // Fallback: try source homepage if search URL itself errored
            if effectiveSpec != source.bookSourceUrl,
               source.bookSourceUrl.lowercased().hasPrefix("http"),
               let homeResp = try? await LegadoNetwork.fetch(
                   urlSpec: source.bookSourceUrl,
                   baseUrl: source.bookSourceUrl,
                   sourceHeaderJSON: resolvedHeader,
                   store: .shared,
                   sourceKey: source.bookSourceUrl,
                   enabledCookieJar: source.enabledCookieJar
               ) {
                let cleaned = stripNoiseTags(from: homeResp.body)
                let summary = "搜索请求失败，已探测首页 HTTP \(homeResp.statusCode)"
                let block = """
                搜索请求报错：\(error.localizedDescription)
                首页回退响应：HTTP \(homeResp.statusCode) · \(homeResp.finalURL)
                首页 HTML 节选：
                \(String(cleaned.prefix(3_600)))
                """
                return LiveProbeResult(summary: summary, promptBlock: block)
            }
            return LiveProbeResult(
                summary: "实时探测失败：\(error.localizedDescription)",
                promptBlock: "实时探测请求（\(effectiveSpec)）失败：\(error.localizedDescription)"
            )
        }
    }

    private static func resolveProbeTargetURL(source: LegadoBookSource, debugSteps: [LegadoDebugStep]) -> String {
        // If search succeeded and TOC failed, probe the first book's URL from step 1 detail!
        let step1 = debugSteps.first { $0.stage.contains("搜索") }
        let step2 = debugSteps.first { $0.stage.contains("目录") }
        if step1?.success == true, step2?.success == false, let detail = step1?.detail {
            if let range = detail.range(of: #"https?://[^\s\n]+"#, options: .regularExpression) {
                return String(detail[range])
            }
        }
        if let searchUrl = source.searchUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !searchUrl.isEmpty {
            return searchUrl
        }
        if source.bookSourceUrl.lowercased().hasPrefix("http") {
            return source.bookSourceUrl
        }
        return ""
    }

    // MARK: - Diffing & HTML Cleanup

    static func computeDiffs(original: LegadoBookSource, patched: LegadoBookSource) -> [SourcePatchDiff] {
        let origMap = flattenSourceJSON(original)
        let patchMap = flattenSourceJSON(patched)
        let keys = Set(origMap.keys).union(patchMap.keys).sorted()
        var diffs: [SourcePatchDiff] = []
        for key in keys {
            let before = origMap[key] ?? ""
            let after = patchMap[key] ?? ""
            if before != after {
                diffs.append(SourcePatchDiff(fieldPath: key, beforeValue: before, afterValue: after))
            }
        }
        return diffs
    }

    private static func flattenSourceJSON(_ source: LegadoBookSource) -> [String: String] {
        guard let data = try? JSONEncoder().encode(source),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: String] = [:]
        func walk(_ dict: [String: Any], prefix: String) {
            for (k, v) in dict {
                let path = prefix.isEmpty ? k : "\(prefix).\(k)"
                if let sub = v as? [String: Any] {
                    walk(sub, prefix: path)
                } else if let str = v as? String {
                    let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { out[path] = clean }
                } else if let num = v as? NSNumber {
                    out[path] = num.stringValue
                }
            }
        }
        walk(root, prefix: "")
        return out
    }

    private static func stripNoiseTags(from html: String) -> String {
        var s = html
        for pattern in [
            #"(?is)<script\b[^>]*>.*?</script>"#,
            #"(?is)<style\b[^>]*>.*?</style>"#,
            #"(?is)<!--.*?-->"#,
            #"(?is)<svg\b[^>]*>.*?</svg>"#
        ] {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
    }
}
