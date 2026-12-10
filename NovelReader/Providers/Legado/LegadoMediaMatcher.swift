import Foundation

/// URL extraction shared by static rules and the ephemeral browser; no WebKit dependency.
enum LegadoMediaMatcher {
    static let extensions = Set(["mp3", "m4a", "m4b", "aac", "m3u8", "mp4", "flv", "webm", "wav", "flac", "ogg", "opus"])

    private static let defaultMediaURLRegex = try? NSRegularExpression(
        pattern: #"(?i)((?:https?:)?//[^\s"'<>\\]+\.(?:mp3|m4a|m4b|aac|m3u8|mp4|flv|webm|wav|flac|ogg|opus)(?:[?#][^\s"'<>\\]*)?|/[^\s"'<>\\]*\.(?:mp3|m4a|m4b|aac|m3u8|mp4|flv|webm)(?:[?#][^\s"'<>\\]*)?)"#
    )

    static func extract(from raw: String, baseURL: String, sourceRegex: String? = nil,
                        isJavaScriptResult: Bool = false) -> URL? {
        let text = raw.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
        if let pattern = sourceRegex, !pattern.isEmpty,
           let regex = CompiledRegexCache.regex(pattern: pattern, options: .caseInsensitive) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                // Legado regexes may match the entire URL or put it in a capture group.
                for index in Array(1..<match.numberOfRanges) + [0] {
                    if let range = Range(match.range(at: index), in: text),
                       let url = httpURL(String(text[range]), baseURL: baseURL, allowRelative: true) { return url }
                }
            }
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
        if let url = httpURL(trimmed, baseURL: baseURL, allowRelative: true), extensions.contains(url.pathExtension.lowercased()) {
            return url
        }
        if let regex = Self.defaultMediaURLRegex {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text),
                   let url = httpURL(String(text[range]), baseURL: baseURL, allowRelative: true) { return url }
            }
        }
        // Explicit webJs/rule output may be a signed endpoint without a media suffix.
        if isJavaScriptResult { return httpURL(trimmed, baseURL: baseURL, allowRelative: true) }
        return nil
    }

    static func httpURL(_ text: String, baseURL: String, allowRelative: Bool) -> URL? {
        guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !text.contains("<"), !text.contains(">"), !text.contains("\""), !text.contains("'") else { return nil }
        let candidate = text.hasPrefix("//") ? "https:" + text : text
        let absolute = candidate.lowercased().hasPrefix("https://") || candidate.lowercased().hasPrefix("http://")
        let relative = candidate.hasPrefix("/") || candidate.hasPrefix("./") || candidate.hasPrefix("../")
            || extensions.contains(URL(string: candidate)?.pathExtension.lowercased() ?? "")
        guard absolute || (allowRelative && relative),
              let url = URL(string: candidate, relativeTo: URL(string: baseURL))?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

/// Fail closed for unknown output. Log structure and hosts, never raw values or URL paths/queries.
enum LegadoMediaDiagnostic {
    static func summary(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "空输出" }
        if let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) {
            if let array = object as? [Any] { return "JSON 数组（\(array.count) 项；值已隐藏）" }
            return "JSON 输出（值已隐藏）"
        }
        if trimmed.contains("<") && trimmed.contains(">") { return "HTML 输出（内容已隐藏）" }
        if let url = LegadoMediaMatcher.extract(from: trimmed, baseURL: "https://invalid.test", isJavaScriptResult: true) {
            return "URL 主机=\(url.host ?? "未知")（路径及参数已隐藏）"
        }
        return "文本输出（\(trimmed.count) 字符；内容已隐藏）"
    }

    static func line(media: String, sourceName: String, finalURL: String, statusCode: Int?, output: String) -> String {
        // Source names are user content too; hide assignments/URLs and control characters.
        let name = sourceName.contains("=") || sourceName.contains(":") || sourceName.contains("@")
            ? "自定义源" : String(sourceName.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(40))
        let host = URL(string: finalURL)?.host ?? "未知"
        return "[\(media)解析失败] 来源=\(name) 主机=\(host) HTTP=\(statusCode.map(String.init) ?? "未知") 输出=\(String(summary(output).prefix(120)))"
    }
}
