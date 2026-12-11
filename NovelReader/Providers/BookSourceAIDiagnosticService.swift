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
}

struct BookSourceAIGeneratedDraft: Sendable {
    let summary: String
    let source: LegadoBookSource
    let prettyJSON: String
}

/// Uses the user's configured AI companion endpoint to diagnose broken Legado 3.0 rules,
/// compute safe field-level patches, or draft a new book source from a target webpage URL.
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
        userErrorNote: String = ""
    ) async throws -> BookSourceAIDiagnosis {
        let store = AIReadingCompanionStore.shared
        let config = try store.captureRequestConfiguration()

        let sourceJSON = String(source.toPrettyJSONString().prefix(5_000))
        let stepsSummary = debugSteps.isEmpty
            ? "（未提供单源调试日志）"
            : debugSteps.map { step in
                let flag = step.success ? "成功" : "失败"
                return "[\(step.stage)] \(flag) (\(step.durationMs)ms): \(step.summary)\n\(String(step.detail.prefix(600)))"
            }.joined(separator: "\n---\n")

        let systemPrompt = """
        你是精通阅读 3.0（Legado）书源规则的工程师，擅长 CSS 选择器、JSONPath、XPath、正则 ##、@js 与搜索/目录/正文规则排错。
        请严格返回单个 JSON 对象，不要输出任何额外说明或 Markdown 以外的文字，字段如下：
        {
          "summary": "一句话总结修复方案",
          "rootCause": "具体故障原因（指出哪一条规则失效、为何失效）",
          "failedStage": "搜索 / 详情 / 目录 / 正文 / 登录 之一",
          "patchedSource": { 完整的修复后 Legado 3.0 书源 JSON 对象 }
        }
        规则要求：保留原 bookSourceUrl 与 bookSourceName，只修改确有问题的字段，避免编造不可用的 JS 依赖。
        """

        let userPrompt = """
        请诊断并修复以下 Legado 3.0 书源：

        【用户反馈 / 报错现象】
        \(userErrorNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "目录或正文抓取失败" : userErrorNote)

        【单源调试流水线日志】
        \(String(stepsSummary.prefix(2_600)))

        【原始书源 JSON】
        \(sourceJSON)
        """

        let raw = try await store.askWithPrompt(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            configuration: config
        )
        return try parseDiagnosisResponse(raw, original: source)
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
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        if let (data, response) = try? await URLSession.shared.data(for: req),
           let http = response as? HTTPURLResponse,
           (200...299).contains(http.statusCode),
           let html = decodeHTMLData(data), !html.isEmpty {
            let cleaned = stripNoiseTags(from: html)
            htmlSample = String(cleaned.prefix(4_500))
        }

        let origin = "\(scheme)://\(host)"
        let systemPrompt = """
        你是阅读 3.0（Legado）书源构建助手。根据目标站点地址与 HTML 结构样本，生成一份可直接导入并调试的 Legado 3.0 书源 JSON 草稿。
        请严格返回单个 JSON 对象：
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
            configuration: config
        )
        return try parseGeneratedSourceResponse(raw)
    }

    // MARK: - Pure Parsing & Diffing (Deterministic & Unit-Testable)

    static func parseDiagnosisResponse(
        _ rawResponse: String,
        original: LegadoBookSource
    ) throws -> BookSourceAIDiagnosis {
        guard let jsonText = extractJSONObject(from: rawResponse),
              let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ServiceError.invalidAIResponse("未在回复中找到合法 JSON 对象")
        }

        let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "已完成书源规则分析"
        let rootCause = (obj["rootCause"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "规则字段与站点最新页面结构不匹配"
        let failedStage = (obj["failedStage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "规则解析"

        guard let patchedDict = (obj["patchedSource"] as? [String: Any]) ?? (obj["source"] as? [String: Any]),
              let patchedData = try? JSONSerialization.data(withJSONObject: patchedDict, options: []),
              let patchedSource = try? JSONDecoder().decode(LegadoBookSource.self, from: patchedData),
              !patchedSource.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !patchedSource.bookSourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceError.invalidPatchedSource
        }

        let diffs = computeDiffs(original: original, patched: patchedSource)
        return BookSourceAIDiagnosis(
            summary: summary,
            rootCause: rootCause,
            failedStage: failedStage,
            patchedSource: patchedSource,
            patchedJSON: patchedSource.toPrettyJSONString(),
            diffs: diffs
        )
    }

    static func parseGeneratedSourceResponse(_ rawResponse: String) throws -> BookSourceAIGeneratedDraft {
        guard let jsonText = extractJSONObject(from: rawResponse),
              let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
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

    static func extractJSONObject(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), trimmed.hasSuffix("}") {
            return trimmed
        }
        // Extract first balanced `{ ... }` JSON object respecting string escapes.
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
                            return String(text[start...idx])
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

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

    private static func decodeHTMLData(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gbk))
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
