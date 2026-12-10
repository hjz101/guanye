import Foundation

extension LegadoRuleEngine {
    // MARK: - Combinators & Regex

    func evaluateRuleChainString(_ rule: String, in content: String) throws -> String {
        let alternatives = splitTopLevel(rule, token: "||", stopAtRegex: true)
        if alternatives.count > 1 {
            for branch in alternatives {
                let val = try evaluateRuleChainString(branch.trimmingCharacters(in: .whitespaces), in: content)
                if !val.isEmpty { return val }
            }
            return ""
        }

        let concatenated = splitTopLevel(rule, token: "&&", stopAtRegex: true)
        if concatenated.count > 1 {
            let parts = try concatenated.map {
                try evaluateRuleChainString($0.trimmingCharacters(in: .whitespaces), in: content)
            }.filter { !$0.isEmpty }
            return parts.joined(separator: "\n")
        }

        let (baseRule, regexPattern, regexReplacement) = splitRegexSuffix(rule)
        var extracted: String

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSONContent = trimmedContent.hasPrefix("{") || trimmedContent.hasPrefix("[")

        if baseRule.isEmpty {
            extracted = content
        } else if isJSONRule(baseRule) {
            let path = stripPrefix(baseRule, prefixes: ["@json:", "json:"])
            extracted = evaluateJSONPathString(rule: path, in: content)
        } else if isJSONContent && isBareJSONKeyPath(baseRule) {
            extracted = evaluateJSONPathString(rule: baseRule, in: content)
        } else if isXPathRule(baseRule) {
            let xpath = stripPrefix(baseRule, prefixes: ["@XPath:", "@xpath:", "xpath:"])
            let translated = translateXPath(xpath)
            extracted = try extractHTMLString(selectorChain: translated.selector, attribute: translated.attribute, in: content)
        } else {
            let cssRule = stripPrefix(baseRule, prefixes: ["@css:", "css:"])
            extracted = try extractHTMLString(selectorChain: cssRule, attribute: nil, in: content)
        }

        if let pattern = regexPattern, !pattern.isEmpty {
            extracted = applyRegex(pattern: pattern, replacement: regexReplacement ?? "", to: extracted)
        }

        return extracted
    }

    private func splitRegexSuffix(_ rule: String) -> (base: String, pattern: String?, replacement: String?) {
        let parts = splitTopLevel(rule, token: "##", maximumSplits: 1)
        guard parts.count > 1 else { return (rule, nil, nil) }
        let base = parts[0].trimmingCharacters(in: .whitespaces)
        let suffix = parts[1]
        var cursor = suffix.startIndex
        var escaped = false
        var characterClassDepth = 0
        var groupDepth = 0
        while cursor < suffix.endIndex {
            let ch = suffix[cursor]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if ch == "[" { characterClassDepth += 1 }
            else if characterClassDepth > 0 {
                if ch == "]" { characterClassDepth -= 1 }
            }
            else if ch == "(" { groupDepth += 1 }
            else if ch == ")" { groupDepth = max(0, groupDepth - 1) }
            else if groupDepth == 0 && suffix[cursor...].hasPrefix("##") {
                let replacementStart = suffix.index(cursor, offsetBy: 2)
                return (base, String(suffix[..<cursor]), String(suffix[replacementStart...]))
            }
            cursor = suffix.index(after: cursor)
        }
        return (base, suffix, "")
    }

    /// Rule combinators have meaning only outside quoted selectors/predicates and balanced
    /// groups. A regex suffix consumes the rest of its branch; replacement text is opaque.
    func splitTopLevel(_ text: String, token: String, stopAtRegex: Bool = false, maximumSplits: Int = .max, recognizeQuotes: Bool = true) -> [String] {
        var parts: [String] = []
        var start = text.startIndex
        var cursor = start
        var stack: [Character] = []
        var quote: Character?
        var escaped = false
        while cursor < text.endIndex {
            let ch = text[cursor]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if let activeQuote = quote { if ch == activeQuote { quote = nil } }
            else if recognizeQuotes && (ch == "'" || ch == "\"") { quote = ch }
            else if stack.isEmpty && stopAtRegex && text[cursor...].hasPrefix("##") { break }
            else if stack.isEmpty && text[cursor...].hasPrefix(token) {
                parts.append(String(text[start..<cursor]))
                cursor = text.index(cursor, offsetBy: token.count)
                start = cursor
                if parts.count == maximumSplits { break }
                continue
            }
            else if ch == "[" || ch == "(" || ch == "{" { stack.append(ch) }
            else if ch == "]" || ch == ")" || ch == "}" { if !stack.isEmpty { stack.removeLast() } }
            cursor = text.index(after: cursor)
        }
        parts.append(String(text[start...]))
        return parts
    }

    func applyRegex(pattern: String, replacement: String, to input: String) -> String {
        guard let regex = CompiledRegexCache.regex(pattern: pattern, options: []) else {
            return input
        }
        let source = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: source.length))
        var output = ""
        var end = 0
        for match in matches {
            output += source.substring(with: NSRange(location: end, length: match.range.location - end))
            var index = replacement.startIndex
            while index < replacement.endIndex {
                let ch = replacement[index]
                let next = replacement.index(after: index)
                if ch == "\\", next < replacement.endIndex {
                    output.append(replacement[next])
                    index = replacement.index(after: next)
                    continue
                }
                if ch == "$", next < replacement.endIndex {
                    if replacement[next] == "$" {
                        output.append("$")
                        index = replacement.index(after: next)
                        continue
                    }
                    var cursor = next
                    var group = 0
                    var valid: (Int, String.Index)?
                    while cursor < replacement.endIndex, let digit = replacement[cursor].wholeNumberValue, digit < 10 {
                        guard group <= (Int.max - digit) / 10 else { break }
                        group = group * 10 + digit
                        cursor = replacement.index(after: cursor)
                        if group < match.numberOfRanges { valid = (group, cursor) }
                        else { break }
                    }
                    if let (group, cursor) = valid {
                        let range = match.range(at: group)
                        if range.location != NSNotFound { output += source.substring(with: range) }
                        index = cursor
                        continue
                    }
                }
                output.append(ch)
                index = next
            }
            end = NSMaxRange(match.range)
        }
        return output + source.substring(from: end)
    }

    // MARK: - JS Extraction & Template Expansion

    struct JSSectionSplit {
        let prefix: String
        let script: String
        let suffix: String
    }

    func extractJSSection(from rule: String) -> JSSectionSplit? {
        if let start = rule.range(of: "<js>"),
           let end = rule.range(of: "</js>", range: start.upperBound..<rule.endIndex) {
            let prefix = String(rule[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let script = String(rule[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(rule[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return JSSectionSplit(prefix: prefix, script: script, suffix: suffix)
        }
        if let range = rule.range(of: "@js:") {
            let prefix = String(rule[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let script = String(rule[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return JSSectionSplit(prefix: prefix, script: script, suffix: "")
        }
        return nil
    }

    private enum InterpolationMode { case code, quoted(Character), lineComment, blockComment, regex }

    private static let jsonPathPlaceholderRegex = try? NSRegularExpression(pattern: #"\{\{(\$\.[^}]+|@json:[^}]+)\}\}"#)

    func expandJSONPathPlaceholdersInScript(_ script: String, content: String) throws -> String {
        guard script.contains("{{"), let data = content.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data),
              let regex = Self.jsonPathPlaceholderRegex else { return script }
        let matches = regex.matches(in: script, range: NSRange(script.startIndex..., in: script))
        guard !matches.isEmpty else { return script }
        let table = "__legadoData_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var values: [Any] = []
        var replacements: [String.Index: (String.Index, String)] = [:]
        var insertions: [String.Index: String] = [:]
        struct Literal { let start: String.Index; var interpolated = false }
        var literals: [Literal] = []
        var mode = InterpolationMode.code
        var escaped = false
        var regexClass = false
        var canEndExpression = false
        var templateDepths: [Int] = []

        // This lexer selects context; JSC remains the parser. Remote text is NEVER emitted
        // here: even an unsupported/ambiguous rule can only reference a fixed data slot.
        func scan(_ text: Substring) {
            var index = text.startIndex
            while index < text.endIndex {
                let ch = text[index]
                let next = text.index(after: index)
                switch mode {
                case .lineComment:
                    if ch == "\n" || ch == "\r" { mode = .code }
                case .blockComment:
                    if ch == "*", next < text.endIndex, text[next] == "/" {
                        mode = .code; index = text.index(after: next); continue
                    }
                case .quoted(let quote):
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == quote {
                        if let literal = literals.popLast(), literal.interpolated {
                            insertions[literal.start, default: ""] += "("
                            insertions[next, default: ""] += ")"
                        }
                        mode = .code; canEndExpression = true
                    } else if quote == "`", ch == "$", next < text.endIndex, text[next] == "{" {
                        templateDepths.append(0); mode = .code; canEndExpression = false
                        index = text.index(after: next); continue
                    }
                case .regex:
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == "[" { regexClass = true }
                    else if ch == "]" { regexClass = false }
                    else if ch == "/" && !regexClass { mode = .code; canEndExpression = true }
                case .code:
                    if ch == "/", next < text.endIndex, text[next] == "/" {
                        mode = .lineComment; index = text.index(after: next); continue
                    }
                    if ch == "/", next < text.endIndex, text[next] == "*" {
                        mode = .blockComment; index = text.index(after: next); continue
                    }
                    if ch == "'" || ch == "\"" || ch == "`" {
                        literals.append(Literal(start: index)); mode = .quoted(ch); escaped = false
                    } else if ch == "/" {
                        if !canEndExpression { mode = .regex; regexClass = false; escaped = false }
                        else { canEndExpression = false }
                    } else if ch == "{" {
                        if !templateDepths.isEmpty { templateDepths[templateDepths.count - 1] += 1 }
                        canEndExpression = false
                    } else if ch == "}", let depth = templateDepths.last {
                        if depth == 0 { templateDepths.removeLast(); mode = .quoted("`") }
                        else { templateDepths[templateDepths.count - 1] -= 1 }
                        canEndExpression = true
                    } else if ch.isLetter || ch == "_" || ch == "$" || ch.isNumber {
                        var end = next
                        while end < text.endIndex, text[end].isLetter || text[end].isNumber || text[end] == "_" || text[end] == "$" { end = text.index(after: end) }
                        let word = String(text[index..<end])
                        canEndExpression = !["return", "throw", "case", "typeof", "void", "delete", "new", "in", "instanceof", "yield", "await"].contains(word)
                        index = end; continue
                    } else if !ch.isWhitespace { canEndExpression = ch == ")" || ch == "]" || ch == "}" }
                }
                index = next
            }
        }

        var cursor = script.startIndex
        for match in matches {
            guard let full = Range(match.range, in: script), let expr = Range(match.range(at: 1), in: script) else { continue }
            scan(script[cursor..<full.lowerBound])
            let path = stripPrefix(String(script[expr]), prefixes: ["@json:", "json:"])
            let resolved = resolveJSONPath(path, in: root)
            let value: Any
            if resolved.count == 1 { value = resolved[0] }
            else if resolved.isEmpty { value = "" }
            else { value = resolved }
            let reference = "\(table)[\(values.count)]"
            switch mode {
            case .code:
                values.append(value)
                replacements[full.lowerBound] = (full.upperBound, "(" + reference + ")")
                canEndExpression = true
            case .quoted(let quote):
                var start = full.lowerBound
                if escaped { start = script.index(before: start); escaped = false }
                values.append((value as? String) ?? jsonScriptLiteral(value))
                if !literals.isEmpty { literals[literals.count - 1].interpolated = true }
                replacements[start] = (full.upperBound, "\(quote) + \(reference) + \(quote)")
            case .lineComment, .blockComment:
                scan(script[full])
            case .regex:
                throw BookProviderError.parseError("正则字面量中的 JSONPath 模板不受支持，请使用 RegExp({{...}})")
            }
            cursor = full.upperBound
        }
        scan(script[cursor...])
        var output = ""
        cursor = script.startIndex
        while cursor < script.endIndex {
            output += insertions[cursor] ?? ""
            if let (end, replacement) = replacements[cursor] { output += replacement; cursor = end }
            else { output.append(script[cursor]); cursor = script.index(after: cursor) }
        }
        output += insertions[script.endIndex] ?? ""
        guard !values.isEmpty else { return output }
        // JSON.parse consumes a JSON STRING literal in a known context. Its result is
        // bound once; no remote quote, control, template expansion or identifier is source.
        return "const \(table) = JSON.parse(\(jsonScriptLiteral(jsonScriptLiteral(values))));\n" + output
    }

    private func jsonScriptLiteral(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
    }

    /// Evaluates the rule prefix before `<js>` / `@js:`, expanding `{{...}}` templates
    /// (e.g. `/api/book/detail?source={{$.source}}&book_id={{$.id}}`) when present.
    func evaluatePrefixRule(_ prefix: String, in content: String) throws -> String {
        var session: LegadoJSSandbox.LegadoJSSession?
        return try evaluatePrefixRule(prefix, in: content, sharedSession: &session)
    }

    func evaluatePrefixRule(
        _ prefix: String,
        in content: String,
        sharedSession: inout LegadoJSSandbox.LegadoJSSession?
    ) throws -> String {
        if prefix.contains("{{") && prefix.contains("}}") {
            return try expandTemplates(
                in: prefix,
                content: content,
                preserveNetworkPlaceholders: false,
                sharedSession: &sharedSession
            )
        }
        return try evaluateRuleChainString(prefix, in: content)
    }

    func expandTemplates(
        in template: String,
        content: String,
        preserveNetworkPlaceholders: Bool
    ) throws -> String {
        var sharedSession: LegadoJSSandbox.LegadoJSSession?
        return try expandTemplates(
            in: template,
            content: content,
            preserveNetworkPlaceholders: preserveNetworkPlaceholders,
            sharedSession: &sharedSession
        )
    }

    func expandTemplates(
        in template: String,
        content: String,
        preserveNetworkPlaceholders: Bool,
        sharedSession: inout LegadoJSSandbox.LegadoJSSession?
    ) throws -> String {
        let chars = Array(template)
        let count = chars.count
        var output = ""
        var i = 0

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSONContent = trimmedContent.hasPrefix("{") || trimmedContent.hasPrefix("[")

        while i < count {
            if i + 1 < count && chars[i] == "{" && chars[i + 1] == "{" {
                let exprStart = i + 2
                var j = exprStart
                var braceDepth = 0
                var quoteChar: Character?
                var foundEnd: Int?

                while j < count {
                    let ch = chars[j]
                    if let q = quoteChar {
                        if ch == "\\" && j + 1 < count {
                            j += 2
                            continue
                        }
                        if ch == q { quoteChar = nil }
                    } else {
                        if ch == "'" || ch == "\"" || ch == "`" {
                            quoteChar = ch
                        } else if ch == "{" {
                            braceDepth += 1
                        } else if ch == "}" {
                            if braceDepth == 0 && j + 1 < count && chars[j + 1] == "}" {
                                foundEnd = j
                                break
                            } else if braceDepth > 0 {
                                braceDepth -= 1
                            }
                        }
                    }
                    j += 1
                }

                if let endIdx = foundEnd {
                    let expr = String(chars[exprStart..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let evaluated = try evaluateTemplateExpression(
                        expr,
                        in: content,
                        isJSONContent: isJSONContent,
                        preserveNetworkPlaceholders: preserveNetworkPlaceholders,
                        sharedSession: &sharedSession
                    )
                    output.append(evaluated)
                    i = endIdx + 2
                    continue
                }
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private func evaluateTemplateExpression(
        _ expr: String,
        in content: String,
        isJSONContent: Bool,
        preserveNetworkPlaceholders: Bool,
        sharedSession: inout LegadoJSSandbox.LegadoJSSession?
    ) throws -> String {
        if preserveNetworkPlaceholders && (expr == "key" || expr == "page") {
            return "{{\(expr)}}"
        }
        if expr == "key" { return config.keyword }
        if expr == "page" { return "\(config.page)" }
        if expr == "baseUrl" { return config.baseUrl }

        if isJSONRule(expr) {
            return evaluateJSONPathString(rule: stripPrefix(expr, prefixes: ["@json:", "json:"]), in: content)
        }
        if isXPathRule(expr) || expr.hasPrefix("@css:") || expr.hasPrefix("css:") {
            return try evaluateRuleChainString(expr, in: content)
        }
        if looksLikeJSExpression(expr) {
            let session: LegadoJSSandbox.LegadoJSSession
            if let existing = sharedSession {
                session = existing
            } else {
                let created = try LegadoJSSandbox.LegadoJSSession(config: config)
                sharedSession = created
                session = created
            }
            return try session.evaluate(
                script: expr,
                result: content,
                parseResultAsJSON: isJSONContent
            )
        }
        let chainVal = (try? evaluateRuleChainString(expr, in: content)) ?? ""
        if !chainVal.isEmpty {
            return chainVal
        }
        let session: LegadoJSSandbox.LegadoJSSession
        if let existing = sharedSession {
            session = existing
        } else if let created = try? LegadoJSSandbox.LegadoJSSession(config: config) {
            sharedSession = created
            session = created
        } else {
            return ""
        }
        return (try? session.evaluate(
            script: expr,
            result: content,
            parseResultAsJSON: isJSONContent
        )) ?? ""
    }

    private func looksLikeJSExpression(_ expr: String) -> Bool {
        let jsMarkers = ["source.", "java.", "cookie.", "cache.", "book.", "chapter.", "baseUrl", "function", "=>", "??", "(", "?", "+"]
        return jsMarkers.contains { expr.contains($0) }
    }
}
