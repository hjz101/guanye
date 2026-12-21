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

        let (baseRule, regexPattern, regexReplacement, regexOnlyOne) = splitRegexSuffix(rule)
        var extracted: String

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSONContent = trimmedContent.hasPrefix("{") || trimmedContent.hasPrefix("[")

        if baseRule.isEmpty {
            extracted = content
        } else if baseRule.lowercased().hasPrefix("http://")
                    || baseRule.lowercased().hasPrefix("https://")
                    || baseRule.lowercased().hasPrefix("data:") {
            extracted = baseRule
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
            let cssRule = stripPrefix(baseRule, prefixes: ["@@", "@css:", "css:"])
            extracted = try extractHTMLString(selectorChain: cssRule, attribute: nil, in: content)
        }

        if let pattern = regexPattern, !pattern.isEmpty {
            extracted = applyRegex(pattern: pattern, replacement: regexReplacement ?? "", to: extracted, onlyOne: regexOnlyOne)
        }

        return extracted
    }

    private func splitRegexSuffix(_ rule: String) -> (base: String, pattern: String?, replacement: String?, onlyOne: Bool) {
        let parts = splitTopLevel(rule, token: "##", maximumSplits: 1)
        guard parts.count > 1 else { return (rule, nil, nil, false) }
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
                let rawReplacement = String(suffix[replacementStart...])
                if rawReplacement.hasSuffix("###") {
                    return (base, String(suffix[..<cursor]), String(rawReplacement.dropLast(3)), true)
                }
                return (base, String(suffix[..<cursor]), rawReplacement, false)
            }
            cursor = suffix.index(after: cursor)
        }
        return (base, suffix, "", false)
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

    /// Splits top-level `||` or `&&` rule combinators safely around `<js>...</js>` blocks while stopping
    /// at `@js:` or `##` (which consume the remainder of their branch).
    func splitTopLevelRuleCombinator(_ text: String, token: String) -> [String] {
        guard text.contains(token) else { return [text] }
        var parts: [String] = []
        var start = text.startIndex
        var cursor = start
        var stack: [Character] = []
        var quote: Character?
        var escaped = false

        while cursor < text.endIndex {
            let ch = text[cursor]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if let activeQuote = quote {
                if ch == activeQuote { quote = nil }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if stack.isEmpty {
                let tail = text[cursor...]
                if tail.range(of: "<js>", options: [.caseInsensitive, .anchored]) != nil,
                   let openEnd = text.index(cursor, offsetBy: 4, limitedBy: text.endIndex),
                   let close = text.range(of: "</js>", options: [.caseInsensitive], range: openEnd..<text.endIndex) {
                    cursor = close.upperBound
                    continue
                }
                if tail.range(of: "@js:", options: [.caseInsensitive, .anchored]) != nil || tail.hasPrefix("##") {
                    break
                }
                if tail.hasPrefix(token) {
                    parts.append(String(text[start..<cursor]))
                    cursor = text.index(cursor, offsetBy: token.count)
                    start = cursor
                    continue
                }
                if ch == "[" || ch == "(" || ch == "{" {
                    stack.append(ch)
                }
            } else if ch == "[" || ch == "(" || ch == "{" {
                stack.append(ch)
            } else if ch == "]" || ch == ")" || ch == "}" {
                stack.removeLast()
            }
            cursor = text.index(after: cursor)
        }
        parts.append(String(text[start...]))
        return parts
    }

    /// Splits any trailing Legado `,{...}` request option off a URL spec so `URL(string:relativeTo:)`
    /// does not percent-encode `,{...}` into `,%7B...%7D`.
    static func splitURLAndRawOption(_ urlSpec: String) -> (urlPart: String, rawOptionSuffix: String) {
        let trimmed = urlSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.lowercased().hasPrefix("data:"),
              trimmed.hasSuffix("}"),
              let optRange = trimmed.range(of: ",{") else {
            return (trimmed, "")
        }
        var searchIdx: String.Index? = optRange.lowerBound
        while let idx = searchIdx {
            let jsonCandidate = String(trimmed[trimmed.index(after: idx)...])
            if let data = jsonCandidate.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil {
                return (
                    String(trimmed[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines),
                    "," + jsonCandidate
                )
            }
            let nextStart = trimmed.index(after: idx)
            searchIdx = trimmed.range(of: ",{", range: nextStart..<trimmed.endIndex)?.lowerBound
        }
        return (trimmed, "")
    }

    func applyRegex(pattern: String, replacement: String, to input: String, onlyOne: Bool = false) -> String {
        guard let regex = CompiledRegexCache.regex(pattern: pattern, options: []) else {
            return onlyOne ? "" : input
        }
        let source = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: source.length))

        func expandReplacement(for match: NSTextCheckingResult) -> String {
            var expanded = ""
            var index = replacement.startIndex
            while index < replacement.endIndex {
                let ch = replacement[index]
                let next = replacement.index(after: index)
                if ch == "\\", next < replacement.endIndex {
                    expanded.append(replacement[next])
                    index = replacement.index(after: next)
                    continue
                }
                if ch == "$", next < replacement.endIndex {
                    if replacement[next] == "$" {
                        expanded.append("$")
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
                        if range.location != NSNotFound { expanded += source.substring(with: range) }
                        index = cursor
                        continue
                    }
                }
                expanded.append(ch)
                index = next
            }
            return expanded
        }

        if onlyOne {
            guard let firstMatch = matches.first else { return "" }
            return expandReplacement(for: firstMatch)
        }

        var output = ""
        var end = 0
        for match in matches {
            output += source.substring(with: NSRange(location: end, length: match.range.location - end))
            output += expandReplacement(for: match)
            end = NSMaxRange(match.range)
        }
        return output + source.substring(from: end)
    }

    // MARK: - JS Extraction & Template Expansion

    struct JSSectionSplit {
        let prefix: String
        let script: String
        let innerRegexSuffix: String
        let suffix: String
    }

    private static func trimLeadingWhitespaceAndOuterNewlines(_ text: String) -> String {
        var s = text
        while let first = s.first, first.isWhitespace {
            s.removeFirst()
        }
        while let last = s.last, last.isNewline {
            s.removeLast()
        }
        return s
    }

    /// Splits any trailing Legado `##pattern##replacement[###]` operator (or chained `@js:` / `<js>`)
    /// off a JS snippet or template expression without touching `##` inside JS strings, template literals, comments, or `/regex/`.
    func splitTopLevelJSRegexSuffix(_ script: String) -> (script: String, regexSuffix: String) {
        guard script.contains("##") else { return (script, "") }
        var mode = InterpolationMode.code
        var escaped = false
        var regexClass = false
        var canEndExpression = false
        var templateDepths: [Int] = []
        var index = script.startIndex

        while index < script.endIndex {
            let ch = script[index]
            let next = script.index(after: index)
            switch mode {
            case .lineComment:
                if ch == "\n" || ch == "\r" { mode = .code }
            case .blockComment:
                if ch == "*", next < script.endIndex, script[next] == "/" {
                    mode = .code
                    index = script.index(after: next)
                    continue
                }
            case .quoted(let quote):
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == quote { mode = .code; canEndExpression = true }
                else if quote == "`", ch == "$", next < script.endIndex, script[next] == "{" {
                    templateDepths.append(0)
                    mode = .code
                    canEndExpression = false
                    index = script.index(after: next)
                    continue
                }
            case .regex:
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "[" { regexClass = true }
                else if ch == "]" { regexClass = false }
                else if ch == "/" && !regexClass { mode = .code; canEndExpression = true }
            case .code:
                if templateDepths.isEmpty {
                    let tail = script[index...]
                    if ch == "#", next < script.endIndex, script[next] == "#" {
                        let cleanScript = String(script[..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let regexSuffix = Self.trimLeadingWhitespaceAndOuterNewlines(String(tail))
                        return (cleanScript, regexSuffix)
                    }
                    if index > script.startIndex,
                       (tail.range(of: "@js:", options: [.caseInsensitive, .anchored]) != nil
                        || tail.range(of: "<js>", options: [.caseInsensitive, .anchored]) != nil) {
                        let cleanScript = String(script[..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let chainedSuffix = Self.trimLeadingWhitespaceAndOuterNewlines(String(tail))
                        return (cleanScript, chainedSuffix)
                    }
                }
                if ch == "/", next < script.endIndex, script[next] == "/" {
                    mode = .lineComment
                    index = script.index(after: next)
                    continue
                }
                if ch == "/", next < script.endIndex, script[next] == "*" {
                    mode = .blockComment
                    index = script.index(after: next)
                    continue
                }
                if ch == "'" || ch == "\"" || ch == "`" {
                    mode = .quoted(ch)
                    escaped = false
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
                    while end < script.endIndex,
                          script[end].isLetter || script[end].isNumber || script[end] == "_" || script[end] == "$" {
                        end = script.index(after: end)
                    }
                    let word = String(script[index..<end])
                    canEndExpression = !["return", "throw", "case", "typeof", "void", "delete", "new", "in", "instanceof", "yield", "await"].contains(word)
                    index = end
                    continue
                } else if !ch.isWhitespace {
                    canEndExpression = ch == ")" || ch == "]" || ch == "}"
                }
            }
            index = next
        }
        return (script, "")
    }

    private func firstTopLevelRegexStart(in text: String) -> String.Index? {
        guard text.contains("##") else { return nil }
        var cursor = text.startIndex
        var stack: [Character] = []
        var quote: Character?
        var escaped = false
        while cursor < text.endIndex {
            let ch = text[cursor]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if let activeQuote = quote { if ch == activeQuote { quote = nil } }
            else if ch == "'" || ch == "\"" { quote = ch }
            else if stack.isEmpty && text[cursor...].hasPrefix("##") { return cursor }
            else if ch == "[" || ch == "(" || ch == "{" { stack.append(ch) }
            else if ch == "]" || ch == ")" || ch == "}" { if !stack.isEmpty { stack.removeLast() } }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    func extractJSSection(from rule: String) -> JSSectionSplit? {
        let regexCutoff = firstTopLevelRegexStart(in: rule)
        let tagMatch: (start: Range<String.Index>, end: Range<String.Index>)? = {
            guard let start = rule.range(of: "<js>", options: [.caseInsensitive]),
                  regexCutoff == nil || start.lowerBound < regexCutoff!,
                  let end = rule.range(of: "</js>", options: [.caseInsensitive], range: start.upperBound..<rule.endIndex) else {
                return nil
            }
            return (start, end)
        }()
        let atJSRange: Range<String.Index>? = {
            guard let r = rule.range(of: "@js:", options: [.caseInsensitive]),
                  regexCutoff == nil || r.lowerBound < regexCutoff! else {
                return nil
            }
            return r
        }()

        if let tag = tagMatch, atJSRange == nil || tag.start.lowerBound <= atJSRange!.lowerBound {
            let prefix = String(rule[..<tag.start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawInner = Self.trimLeadingWhitespaceAndOuterNewlines(String(rule[tag.start.upperBound..<tag.end.lowerBound]))
            let (cleanScript, innerRegexSuffix) = splitTopLevelJSRegexSuffix(rawInner)
            let suffix = Self.trimLeadingWhitespaceAndOuterNewlines(String(rule[tag.end.upperBound...]))
            return JSSectionSplit(prefix: prefix, script: cleanScript, innerRegexSuffix: innerRegexSuffix, suffix: suffix)
        }
        if let range = atJSRange {
            let prefix = String(rule[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawScript = Self.trimLeadingWhitespaceAndOuterNewlines(String(rule[range.upperBound...]))
            let (cleanScript, regexOrChainedSuffix) = splitTopLevelJSRegexSuffix(rawScript)
            if regexOrChainedSuffix.hasPrefix("##") {
                return JSSectionSplit(prefix: prefix, script: cleanScript, innerRegexSuffix: regexOrChainedSuffix, suffix: "")
            }
            return JSSectionSplit(prefix: prefix, script: cleanScript, innerRegexSuffix: "", suffix: regexOrChainedSuffix)
        }
        return nil
    }

    private enum InterpolationMode { case code, quoted(Character), lineComment, blockComment, regex }

    private static let scriptPlaceholderRegex = try? NSRegularExpression(
        pattern: #"\{\{([^{}\r\n]+)\}\}|@get:\{([^{}\r\n]+)\}"#,
        options: [.caseInsensitive]
    )
    private static let getDirectiveRegex = try? NSRegularExpression(
        pattern: #"@get:\{([^{}\r\n]+)\}"#,
        options: [.caseInsensitive]
    )
    private static let putDirectiveRegex = try? NSRegularExpression(
        pattern: #"@put:(\{[^{}]+\})"#,
        options: [.caseInsensitive]
    )

    func getRuntimeVariable(_ key: String) -> String {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        guard !cleanKey.isEmpty else { return "" }
        let local = config.varBag.get(cleanKey)
        if !local.isEmpty { return local }
        let sourceKey = config.source?.bookSourceUrl ?? config.baseUrl
        return config.store.getSourceRuntimeVar(sourceKey: sourceKey, key: cleanKey)
    }

    func putRuntimeVariable(_ key: String, _ value: String) {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        guard !cleanKey.isEmpty else { return }
        config.varBag.put(cleanKey, value)
        let sourceKey = config.source?.bookSourceUrl ?? config.baseUrl
        config.store.putSourceRuntimeVar(sourceKey: sourceKey, key: cleanKey, value: value)
    }

    func expandGetDirectives(in text: String) -> String {
        guard text.range(of: "@get:{", options: [.caseInsensitive]) != nil,
              let regex = Self.getDirectiveRegex else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return text }
        var output = ""
        var cursor = text.startIndex
        for match in matches {
            guard let full = Range(match.range, in: text),
                  let keyRange = Range(match.range(at: 1), in: text) else { continue }
            output += text[cursor..<full.lowerBound]
            output += getRuntimeVariable(String(text[keyRange]))
            cursor = full.upperBound
        }
        output += text[cursor...]
        return output
    }

    func processPutDirectives(in rule: String, content: String) -> String {
        guard rule.range(of: "@put:{", options: [.caseInsensitive]) != nil,
              let regex = Self.putDirectiveRegex else { return rule }
        let matches = regex.matches(in: rule, range: NSRange(rule.startIndex..., in: rule))
        guard !matches.isEmpty else { return rule }
        var remaining = ""
        var cursor = rule.startIndex
        for match in matches {
            guard let full = Range(match.range, in: rule),
                  let jsonRange = Range(match.range(at: 1), in: rule) else { continue }
            remaining += rule[cursor..<full.lowerBound]
            let rawObj = String(rule[jsonRange])
            if let data = rawObj.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for (k, v) in dict {
                    let subRule = stringifyJSONValue(v)
                    let val = (try? evaluateString(rule: subRule, in: content)) ?? ""
                    putRuntimeVariable(k, val)
                }
            } else {
                let inner = rawObj.dropFirst().dropLast()
                for pair in splitTopLevel(String(inner), token: ",") {
                    let kv = splitTopLevel(pair, token: ":", maximumSplits: 1)
                    guard kv.count == 2 else { continue }
                    let k = kv[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    let subRule = kv[1].trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    let val = (try? evaluateString(rule: subRule, in: content)) ?? ""
                    putRuntimeVariable(k, val)
                }
            }
            cursor = full.upperBound
        }
        remaining += rule[cursor...]
        return remaining.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func splitRegexSuffixOutsideTemplates(_ text: String) -> (base: String, regexSuffix: String) {
        guard text.contains("##") else { return (text, "") }
        let chars = Array(text)
        let count = chars.count
        var i = 0
        var templateDepth = 0
        var bracketDepth = 0
        var quote: Character?
        while i < count {
            let ch = chars[i]
            if let q = quote {
                if ch == "\\" && i + 1 < count { i += 2; continue }
                if ch == q { quote = nil }
            } else if ch == "\\" && i + 1 < count {
                i += 2
                continue
            } else if (templateDepth > 0 || bracketDepth > 0) && (ch == "'" || ch == "\"") {
                quote = ch
            } else if i + 1 < count && ch == "{" && chars[i + 1] == "{" {
                templateDepth += 1
                i += 2
                continue
            } else if templateDepth > 0 && i + 1 < count && ch == "}" && chars[i + 1] == "}" {
                templateDepth -= 1
                i += 2
                continue
            } else if templateDepth == 0 && (ch == "[" || ch == "(") {
                bracketDepth += 1
            } else if templateDepth == 0 && bracketDepth > 0 && (ch == "]" || ch == ")") {
                bracketDepth -= 1
            } else if templateDepth == 0 && bracketDepth == 0 && i + 1 < count && ch == "#" && chars[i + 1] == "#" {
                let base = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                let suffix = Self.trimLeadingWhitespaceAndOuterNewlines(String(chars[i...]))
                return (base, suffix)
            }
            i += 1
        }
        return (text, "")
    }

    private func shouldExpandPlaceholderInJSScript(_ rawExpr: String) -> Bool {
        let expr = rawExpr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else { return false }
        if expr == "key" || expr == "page" { return false }
        if isJSONRule(expr) || isXPathRule(expr) || hasExplicitRuleSelectorPrefix(expr) {
            return true
        }
        let (baseExpr, regexSuffix) = splitTopLevelJSRegexSuffix(expr)
        if !regexSuffix.isEmpty && baseExpr != "key" && baseExpr != "page" {
            return true
        }
        return false
    }

    func expandJSONPathPlaceholdersInScript(_ script: String, content: String) throws -> String {
        let hasBraces = script.contains("{{")
        let hasGet = script.range(of: "@get:{", options: [.caseInsensitive]) != nil
        guard (hasBraces || hasGet), let regex = Self.scriptPlaceholderRegex else { return script }
        let matches = regex.matches(in: script, range: NSRange(script.startIndex..., in: script))
        guard !matches.isEmpty else { return script }

        let parsedRoot: Any? = {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
                  let data = content.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }()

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
        var sharedSession: LegadoJSSandbox.LegadoJSSession?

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
            guard let full = Range(match.range, in: script) else { continue }
            let getKeyRange = match.range(at: 2).location != NSNotFound ? Range(match.range(at: 2), in: script) : nil
            let braceExprRange = match.range(at: 1).location != NSNotFound ? Range(match.range(at: 1), in: script) : nil

            let value: Any
            if let getKeyRange {
                scan(script[cursor..<full.lowerBound])
                value = getRuntimeVariable(String(script[getKeyRange]))
            } else if let braceExprRange {
                let rawExpr = String(script[braceExprRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard shouldExpandPlaceholderInJSScript(rawExpr) else { continue }
                scan(script[cursor..<full.lowerBound])

                if let root = parsedRoot,
                   isJSONRule(rawExpr),
                   !rawExpr.contains("##"),
                   !rawExpr.contains("||"),
                   !rawExpr.contains("&&") {
                    let path = stripPrefix(rawExpr, prefixes: ["@json:", "json:"])
                    let resolved = resolveJSONPath(path, in: root)
                    if resolved.count == 1 { value = resolved[0] }
                    else if resolved.isEmpty { value = "" }
                    else { value = resolved }
                } else {
                    value = (try? evaluateTemplateExpression(
                        rawExpr,
                        in: content,
                        isJSONContent: parsedRoot != nil,
                        preserveNetworkPlaceholders: false,
                        sharedSession: &sharedSession
                    )) ?? ""
                }
            } else {
                continue
            }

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
        guard !values.isEmpty else { return script }
        scan(script[cursor...])
        var output = ""
        cursor = script.startIndex
        while cursor < script.endIndex {
            output += insertions[cursor] ?? ""
            if let (end, replacement) = replacements[cursor] { output += replacement; cursor = end }
            else { output.append(script[cursor]); cursor = script.index(after: cursor) }
        }
        output += insertions[script.endIndex] ?? ""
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
                    let rawSlice = String(chars[exprStart..<endIdx])
                    let expr = rawSlice.contains("##")
                        ? Self.trimLeadingWhitespaceAndOuterNewlines(rawSlice)
                        : rawSlice.trimmingCharacters(in: .whitespacesAndNewlines)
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
        _ rawExpr: String,
        in content: String,
        isJSONContent: Bool,
        preserveNetworkPlaceholders: Bool,
        sharedSession: inout LegadoJSSandbox.LegadoJSSession?
    ) throws -> String {
        let expr = rawExpr.contains("##")
            ? expandGetDirectives(in: Self.trimLeadingWhitespaceAndOuterNewlines(rawExpr))
            : expandGetDirectives(in: rawExpr.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !expr.isEmpty else { return "" }

        func getOrCreateSession() throws -> LegadoJSSandbox.LegadoJSSession {
            if let existing = sharedSession { return existing }
            let created = try LegadoJSSandbox.LegadoJSSession(config: config)
            sharedSession = created
            return created
        }

        if let split = extractJSSection(from: expr) {
            var intermediate = content
            if !split.prefix.isEmpty {
                intermediate = try evaluatePrefixRule(split.prefix, in: content, sharedSession: &sharedSession)
            }
            var jsOut: String
            if split.script.isEmpty {
                jsOut = intermediate
            } else {
                let session = try getOrCreateSession()
                jsOut = try session.evaluate(
                    script: try expandJSONPathPlaceholdersInScript(split.script, content: content),
                    result: intermediate,
                    rawContent: content,
                    parseResultAsJSON: isJSONContent && split.prefix.isEmpty
                )
            }
            if !split.innerRegexSuffix.isEmpty {
                jsOut = try evaluateRuleChainString(split.innerRegexSuffix, in: jsOut)
            }
            if split.suffix.isEmpty {
                return split.innerRegexSuffix.isEmpty ? jsOut.trimmingCharacters(in: .whitespacesAndNewlines) : jsOut
            }
            return try evaluateString(rule: split.suffix, in: jsOut, isURL: false)
        }

        let (baseExpr, regexSuffix) = splitTopLevelJSRegexSuffix(expr)
        func applyRegexTail(_ value: String) throws -> String {
            guard !regexSuffix.isEmpty else { return value }
            return try evaluateRuleChainString(regexSuffix, in: value)
        }

        if baseExpr.isEmpty {
            return regexSuffix.isEmpty ? "" : try evaluateRuleChainString(regexSuffix, in: content)
        }

        if preserveNetworkPlaceholders && regexSuffix.isEmpty && (baseExpr == "key" || baseExpr == "page") {
            return "{{\(baseExpr)}}"
        }
        if baseExpr == "key" { return try applyRegexTail(config.keyword) }
        if baseExpr == "page" { return try applyRegexTail("\(config.page)") }
        if baseExpr == "baseUrl" { return try applyRegexTail(config.baseUrl) }

        if isJSONRule(baseExpr) || isXPathRule(baseExpr) || hasExplicitRuleSelectorPrefix(baseExpr) || looksLikeSelectorExtractor(baseExpr) {
            return try applyRegexTail(evaluateRuleChainString(baseExpr, in: content))
        }

        if looksLikeJSExpression(baseExpr) {
            let session = try getOrCreateSession()
            do {
                let jsVal = try session.evaluate(
                    script: baseExpr,
                    result: content,
                    parseResultAsJSON: isJSONContent
                )
                return try applyRegexTail(jsVal)
            } catch {
                if !hasUnambiguousJSToken(baseExpr),
                   let fallback = try? evaluateRuleChainString(baseExpr, in: content),
                   !fallback.isEmpty {
                    return try applyRegexTail(fallback)
                }
                throw error
            }
        }

        let chainVal = (try? evaluateRuleChainString(baseExpr, in: content)) ?? ""
        if !chainVal.isEmpty {
            return try applyRegexTail(chainVal)
        }
        guard let session = try? getOrCreateSession() else { return "" }
        let jsFallback = (try? session.evaluate(
            script: baseExpr,
            result: content,
            parseResultAsJSON: isJSONContent
        )) ?? ""
        return (try? applyRegexTail(jsFallback)) ?? jsFallback
    }

    private func hasExplicitRuleSelectorPrefix(_ expr: String) -> Bool {
        let prefixes = ["@@", "@css:", "css:", "##", "#", "class.", "id.", "tag.", "text."]
        return prefixes.contains { expr.hasPrefix($0) }
    }

    private func looksLikeSelectorExtractor(_ expr: String) -> Bool {
        let unquoted = Self.stripQuotedSegments(expr)
        let extractors = ["@text", "@ownText", "@html", "@href", "@src", "@tag.", "@class.", "@id."]
        return extractors.contains { unquoted.contains($0) }
    }

    private static func stripQuotedSegments(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var quote: Character?
        var escaped = false
        for ch in text {
            if escaped {
                escaped = false
                continue
            }
            if let q = quote {
                if ch == "\\" { escaped = true }
                else if ch == q { quote = nil }
                continue
            }
            if ch == "'" || ch == "\"" || ch == "`" {
                quote = ch
                continue
            }
            out.append(ch)
        }
        return out
    }

    private func hasUnambiguousJSToken(_ expr: String) -> Bool {
        let tokens = ["source.", "java.", "cookie.", "cache.", "book.", "chapter.", "baseUrl", "result", "function", "=>", "JSON.", "String(", "Number(", "Math."]
        return tokens.contains { expr.contains($0) }
    }

    private func looksLikeJSExpression(_ expr: String) -> Bool {
        if hasExplicitRuleSelectorPrefix(expr) || looksLikeSelectorExtractor(expr) {
            return false
        }
        if (expr.hasPrefix("'") && expr.hasSuffix("'"))
            || (expr.hasPrefix("\"") && expr.hasSuffix("\""))
            || (expr.hasPrefix("`") && expr.hasSuffix("`")) {
            return true
        }
        let jsMarkers = ["source.", "java.", "cookie.", "cache.", "book.", "chapter.", "baseUrl", "result", "function", "=>", "??", "(", "?", "+"]
        return jsMarkers.contains { expr.contains($0) }
    }
}
