import Foundation
import SwiftSoup

/// Core rule evaluator implementing the mainstream Legado (阅读 3.0) rule syntax:
/// - CSS selectors & Legado shorthand (`class.foo.0@tag.a@href`, `!0` negative filter)
/// - XPath (`//div[@class='x']/a/@href`, `@XPath:...`) translated cleanly to SwiftSoup queries
/// - JSONPath (`$.data.list[*].name`, `$..title`, `@json:...`)
/// - Regex replacement (`##pattern##replacement`)
/// - Combinators (`||` fallback, `&&` concat)
/// - Sandboxed JS (`@js:` and `<js>...</js>`)
struct LegadoRuleEngine: Sendable {
    let baseUrl: String
    let keyword: String

    init(baseUrl: String, keyword: String = "") {
        self.baseUrl = baseUrl
        self.keyword = keyword
    }

    // MARK: - Public API

    /// Evaluates a rule that yields a single string (title, author, url, chapter content, etc.).
    func evaluateString(rule rawRule: String?, in content: String, isURL: Bool = false) throws -> String {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return ""
        }

        // Handle inline template `{{...}}` mixed with literal text (when not a pure JS block)
        if rawRule.contains("{{") && rawRule.contains("}}") && !rawRule.hasPrefix("<js>") {
            let expanded = try expandTemplates(in: rawRule, content: content)
            return isURL ? resolveURL(expanded) : expanded
        }

        // Split out trailing `@js:` or `<js>...</js>`
        let (mainRule, jsScript) = extractJSSection(from: rawRule)

        var output: String
        if mainRule.isEmpty {
            output = content
        } else {
            output = try evaluateRuleChainString(mainRule, in: content)
        }

        if let jsScript {
            output = try LegadoJSSandbox.evaluate(
                script: jsScript,
                result: output,
                baseUrl: baseUrl,
                keyword: keyword
            )
        }

        output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return isURL ? resolveURL(output) : output
    }

    /// Evaluates a list rule (`bookList` or `chapterList`) returning serialized item fragments (HTML or JSON strings).
    func evaluateList(rule rawRule: String?, in content: String) throws -> [String] {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return []
        }

        // Fallback combinator `||`
        if rawRule.contains("||") {
            for branch in rawRule.components(separatedBy: "||") {
                let items = try evaluateList(rule: branch, in: content)
                if !items.isEmpty { return items }
            }
            return []
        }

        // Concat combinator `&&`
        if rawRule.contains("&&") {
            var merged: [String] = []
            for branch in rawRule.components(separatedBy: "&&") {
                merged.append(contentsOf: try evaluateList(rule: branch, in: content))
            }
            return merged
        }

        // Handle reverse prefix `-` (Legado reverses chapter list when rule starts with `-`)
        var shouldReverse = false
        var rule = rawRule
        if rule.hasPrefix("-") {
            shouldReverse = true
            rule = String(rule.dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        let items: [String]
        if isJSONRule(rule) {
            items = evaluateJSONPathList(rule: stripPrefix(rule, prefixes: ["@json:", "json:"]), in: content)
        } else if isXPathRule(rule) {
            let translated = translateXPath(stripPrefix(rule, prefixes: ["@XPath:", "@xpath:", "xpath:"]))
            items = try selectHTMLFragments(selectorChain: translated.selector, in: content)
        } else {
            let cssRule = stripPrefix(rule, prefixes: ["@css:", "css:"])
            items = try selectHTMLFragments(selectorChain: cssRule, in: content)
        }

        return shouldReverse ? Array(items.reversed()) : items
    }

    func resolveURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        guard let base = URL(string: baseUrl),
              let resolved = URL(string: trimmed, relativeTo: base)?.absoluteString else {
            return trimmed
        }
        return resolved
    }

    // MARK: - Combinators & Regex

    private func evaluateRuleChainString(_ rule: String, in content: String) throws -> String {
        if rule.contains("||") {
            for branch in rule.components(separatedBy: "||") {
                let val = try evaluateRuleChainString(branch.trimmingCharacters(in: .whitespaces), in: content)
                if !val.isEmpty { return val }
            }
            return ""
        }

        if rule.contains("&&") {
            let parts = try rule.components(separatedBy: "&&").map {
                try evaluateRuleChainString($0.trimmingCharacters(in: .whitespaces), in: content)
            }.filter { !$0.isEmpty }
            return parts.joined(separator: "\n")
        }

        // Split regex suffix: `selector##pattern##replacement`
        let (baseRule, regexPattern, regexReplacement) = splitRegexSuffix(rule)
        var extracted: String

        if baseRule.isEmpty {
            extracted = content
        } else if isJSONRule(baseRule) {
            let path = stripPrefix(baseRule, prefixes: ["@json:", "json:"])
            extracted = evaluateJSONPathString(rule: path, in: content)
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
        let components = rule.components(separatedBy: "##")
        guard components.count >= 2 else {
            return (rule, nil, nil)
        }
        let base = components[0].trimmingCharacters(in: .whitespaces)
        let pattern = components[1]
        let replacement = components.count >= 3 ? components[2] : ""
        return (base, pattern, replacement)
    }

    func applyRegex(pattern: String, replacement: String, to input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return input
        }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: replacement)
    }

    // MARK: - JS Extraction & Template Expansion

    private func extractJSSection(from rule: String) -> (mainRule: String, js: String?) {
        if let range = rule.range(of: "@js:") {
            let main = String(rule[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let js = String(rule[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (main, js)
        }
        if let start = rule.range(of: "<js>"), let end = rule.range(of: "</js>", range: start.upperBound..<rule.endIndex) {
            let main = String(rule[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let js = String(rule[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (main, js)
        }
        return (rule, nil)
    }

    private func expandTemplates(in template: String, content: String) throws -> String {
        let pattern = #"\{\{(.*?)\}\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return template
        }
        let ns = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: ns.length))
        var result = template
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let expr = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let evaluated = try evaluateString(rule: expr, in: content)
            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: evaluated)
            }
        }
        return result
    }

    // MARK: - HTML / CSS / Legado Shorthand

    private func selectHTMLFragments(selectorChain: String, in html: String) throws -> [String] {
        let doc = try SwiftSoup.parseBodyFragment(html, baseUrl)
        guard let root = doc.body() else { return [] }
        let elements = try resolveElements(chain: selectorChain, from: [root])
        return try elements.map { try $0.outerHtml() }
    }

    private func extractHTMLString(selectorChain: String, attribute forcedAttr: String?, in html: String) throws -> String {
        let doc = try SwiftSoup.parseBodyFragment(html, baseUrl)
        guard let root = doc.body() else { return "" }

        var parts = selectorChain.components(separatedBy: "@").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var attr = forcedAttr

        if attr == nil, let last = parts.last, isTerminalAttributeToken(last) {
            attr = parts.removeLast()
        }

        let elements: [Element]
        if parts.isEmpty {
            elements = [root]
        } else {
            elements = try resolveElements(chain: parts.joined(separator: "@"), from: [root])
        }

        guard !elements.isEmpty else { return "" }

        let targetAttr = attr ?? "text"
        switch targetAttr.lowercased() {
        case "text":
            let lines = try elements.map { try extractCleanText(from: $0) }.filter { !$0.isEmpty }
            return lines.joined(separator: "\n")
        case "textnodes":
            let texts = elements.flatMap { $0.textNodes().map { $0.text().trimmingCharacters(in: .whitespacesAndNewlines) } }.filter { !$0.isEmpty }
            return texts.joined(separator: "\n")
        case "owntext":
            return elements.map { $0.ownText().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        case "html":
            return try elements.map { try $0.html() }.joined(separator: "\n")
        case "outerhtml", "all":
            return try elements.map { try $0.outerHtml() }.joined(separator: "\n")
        default:
            for el in elements {
                let v = try el.attr(targetAttr).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { return v }
            }
            return ""
        }
    }

    private func extractCleanText(from element: Element) throws -> String {
        guard let clone = element.copy() as? Element else {
            return try element.text()
        }
        try clone.select("script, style").remove()
        for br in try clone.select("br") {
            try br.after("\n")
        }
        let blocks = try clone.select("p, div")
        if blocks.size() > 1 {
            var lines: [String] = []
            for block in blocks {
                // Prefer leaf paragraphs to avoid duplicating parent div + child p
                if try block.select("p, div").size() <= 1 {
                    let t = try block.text().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { lines.append(t) }
                }
            }
            if !lines.isEmpty {
                return lines.joined(separator: "\n")
            }
        }
        let raw = try clone.text()
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isTerminalAttributeToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        let known: Set<String> = [
            "text", "textnodes", "owntext", "html", "outerhtml", "all",
            "href", "src", "data-src", "data-original", "title", "alt", "content", "value"
        ]
        if known.contains(lower) { return true }
        // Single bare identifier with no CSS/Legado operators
        return !token.contains(".") && !token.contains("#") && !token.contains("[") && !token.contains(" ") && !token.contains(">") && !token.contains(":") && !token.contains("!")
    }

    /// Resolves `@`-chained Legado/CSS steps like `class.list@tag.li!0@tag.a.0`.
    private func resolveElements(chain: String, from roots: [Element]) throws -> [Element] {
        let steps = chain.components(separatedBy: "@").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var current = roots

        for step in steps {
            let (cssSelector, includeIndex, excludeIndices) = parseLegadoSelectorStep(step)
            var next: [Element] = []

            for el in current {
                let matched: [Element]
                if cssSelector.isEmpty {
                    matched = [el]
                } else {
                    matched = try el.select(cssSelector).array()
                }
                next.append(contentsOf: filterElements(matched, includeIndex: includeIndex, excludeIndices: excludeIndices))
            }
            current = next
            if current.isEmpty { break }
        }

        return current
    }

    private func parseLegadoSelectorStep(_ rawStep: String) -> (css: String, includeIndex: Int?, excludeIndices: Set<Int>) {
        var step = rawStep
        var excludeIndices: Set<Int> = []

        // Parse exclusion suffix like `tag.li!0:1` or `li!0`
        if let bangIdx = step.firstIndex(of: "!") {
            let suffix = String(step[step.index(after: bangIdx)...])
            step = String(step[..<bangIdx])
            for token in suffix.components(separatedBy: CharacterSet(charactersIn: ":,")) {
                if let idx = Int(token.trimmingCharacters(in: .whitespaces)) {
                    excludeIndices.insert(idx)
                }
            }
        }

        // Handle Legado shorthand: `class.foo.0`, `tag.a.-1`, `id.main`, `children`
        if step == "children" {
            return (":root > *", nil, excludeIndices)
        }

        let prefixes: [(prefix: String, transform: (String) -> String)] = [
            ("class.", { name in
                let classes = name.split(separator: " ").map { ".\($0)" }.joined()
                return classes
            }),
            ("id.", { "#\($0)" }),
            ("tag.", { $0 }),
            ("text.", { ":contains(\($0))" })
        ]

        for item in prefixes {
            if step.hasPrefix(item.prefix) {
                let remainder = String(step.dropFirst(item.prefix.count))
                let (core, index) = splitTrailingIndex(remainder)
                return (item.transform(core), index, excludeIndices)
            }
        }

        // Standard CSS selector with optional Legado trailing `.0` or `.-1` index (only when digits follow last dot)
        let (core, index) = splitTrailingIndex(step)
        return (core, index, excludeIndices)
    }

    private func splitTrailingIndex(_ text: String) -> (core: String, index: Int?) {
        guard let lastDot = text.lastIndex(of: ".") else {
            return (text, nil)
        }
        let tail = String(text[text.index(after: lastDot)...])
        if let idx = Int(tail), !tail.isEmpty {
            let head = String(text[..<lastDot])
            if !head.isEmpty {
                return (head, idx)
            }
        }
        return (text, nil)
    }

    private func filterElements(_ elements: [Element], includeIndex: Int?, excludeIndices: Set<Int>) -> [Element] {
        var result = elements
        if !excludeIndices.isEmpty {
            let count = result.count
            let resolvedExcludes = Set(excludeIndices.map { $0 < 0 ? count + $0 : $0 })
            result = result.enumerated().compactMap { idx, el in
                resolvedExcludes.contains(idx) ? nil : el
            }
        }
        if let includeIndex {
            let resolved = includeIndex < 0 ? result.count + includeIndex : includeIndex
            if result.indices.contains(resolved) {
                return [result[resolved]]
            }
            return []
        }
        return result
    }

    // MARK: - Lightweight XPath Translator

    private func isXPathRule(_ rule: String) -> Bool {
        rule.hasPrefix("//") || rule.hasPrefix("./") || rule.hasPrefix("@XPath:") || rule.hasPrefix("@xpath:") || rule.hasPrefix("xpath:")
    }

    /// Translates mainstream Legado XPath expressions (e.g. `//div[@class='list']/a[1]/@href`, `//p/text()`)
    /// into CSS selector + terminal attribute for SwiftSoup.
    func translateXPath(_ rawXPath: String) -> (selector: String, attribute: String?) {
        var path = rawXPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var attribute: String?

        if path.hasSuffix("/text()") {
            attribute = "text"
            path = String(path.dropLast("/text()".count))
        } else if let attrRange = path.range(of: #"/(@[a-zA-Z0-9_\-]+)$"#, options: .regularExpression) {
            let attrSegment = String(path[attrRange])
            attribute = String(attrSegment.dropFirst(2)) // drop `/@`
            path = String(path[..<attrRange.lowerBound])
        } else if path.hasPrefix("@") {
            return ("", String(path.dropFirst()))
        }

        if path.hasPrefix("./") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("//") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("/") { path = String(path.dropFirst(1)) }

        // Split on `//` (descendant) vs `/` (direct child)
        let descendantGroups = path.components(separatedBy: "//")
        let cssGroups = descendantGroups.map { group -> String in
            let segments = group.components(separatedBy: "/").filter { !$0.isEmpty }
            return segments.map { translateXPathSegment($0) }.joined(separator: " > ")
        }.filter { !$0.isEmpty }

        return (cssGroups.joined(separator: " "), attribute)
    }

    private func translateXPathSegment(_ segment: String) -> String {
        var result = segment
        // Handle contains(@attr, 'val')
        if let regex = try? NSRegularExpression(pattern: #"\[contains\(@([a-zA-Z0-9_\-]+)\s*,\s*['"]([^'"]+)['"]\)\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1*=\"$2\"]")
        }
        // Handle [@attr='val']
        if let regex = try? NSRegularExpression(pattern: #"\[@([a-zA-Z0-9_\-]+)=['"]([^'"]+)['"]\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1=\"$2\"]")
        }
        // Handle 1-based XPath index `[1]` -> `:nth-of-type(1)`
        if let regex = try? NSRegularExpression(pattern: #"\[(\d+)\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: ":nth-of-type($1)")
        }
        return result
    }

    // MARK: - Lightweight JSONPath Evaluator

    private func isJSONRule(_ rule: String) -> Bool {
        rule.hasPrefix("$.") || rule.hasPrefix("$[") || rule.hasPrefix("@json:") || rule.hasPrefix("json:")
    }

    private func evaluateJSONPathList(rule: String, in jsonString: String) -> [String] {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let values = resolveJSONPath(rule, in: root)
        var serialized: [String] = []
        for value in values {
            if let arr = value as? [Any] {
                for item in arr {
                    serialized.append(stringifyJSONValue(item))
                }
            } else {
                serialized.append(stringifyJSONValue(value))
            }
        }
        return serialized
    }

    private func evaluateJSONPathString(rule: String, in jsonString: String) -> String {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return ""
        }
        let values = resolveJSONPath(rule, in: root)
        return values.map { stringifyJSONValue($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func resolveJSONPath(_ rawPath: String, in root: Any) -> [Any] {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "$" { return [root] }
        if path.hasPrefix("$") { path = String(path.dropFirst()) }

        var current: [Any] = [root]
        var cursor = path.startIndex

        while cursor < path.endIndex {
            // Recursive descent `..key`
            if path[cursor...].hasPrefix("..") {
                cursor = path.index(cursor, offsetBy: 2)
                let key = readIdentifier(in: path, from: &cursor)
                guard !key.isEmpty else { break }
                current = current.flatMap { collectRecursive(key: key, in: $0) }
                continue
            }

            if path[cursor] == "." {
                cursor = path.index(after: cursor)
                if cursor < path.endIndex && path[cursor] == "*" {
                    cursor = path.index(after: cursor)
                    current = current.flatMap { expandWildcard($0) }
                } else {
                    let key = readIdentifier(in: path, from: &cursor)
                    guard !key.isEmpty else { break }
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            if path[cursor] == "[" {
                cursor = path.index(after: cursor)
                guard let close = path[cursor...].firstIndex(of: "]") else { break }
                let token = String(path[cursor..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                cursor = path.index(after: close)

                if token == "*" {
                    current = current.flatMap { expandWildcard($0) }
                } else if let idx = Int(token) {
                    current = current.compactMap { item -> Any? in
                        guard let arr = item as? [Any] else { return nil }
                        let resolved = idx < 0 ? arr.count + idx : idx
                        return arr.indices.contains(resolved) ? arr[resolved] : nil
                    }
                } else {
                    let key = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            // Bare property name at start (e.g. `title` inside an item)
            let key = readIdentifier(in: path, from: &cursor)
            if key.isEmpty { break }
            current = current.compactMap { ($0 as? [String: Any])?[key] }
        }

        return current
    }

    private func readIdentifier(in text: String, from cursor: inout String.Index) -> String {
        let start = cursor
        while cursor < text.endIndex, text[cursor] != ".", text[cursor] != "[" {
            cursor = text.index(after: cursor)
        }
        return String(text[start..<cursor])
    }

    private func expandWildcard(_ node: Any) -> [Any] {
        if let arr = node as? [Any] { return arr }
        if let dict = node as? [String: Any] { return Array(dict.values) }
        return []
    }

    private func collectRecursive(key: String, in node: Any) -> [Any] {
        var found: [Any] = []
        if let dict = node as? [String: Any] {
            if let direct = dict[key] { found.append(direct) }
            for value in dict.values {
                found.append(contentsOf: collectRecursive(key: key, in: value))
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                found.append(contentsOf: collectRecursive(key: key, in: item))
            }
        }
        return found
    }

    private func stringifyJSONValue(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return ""
    }

    private func stripPrefix(_ text: String, prefixes: [String]) -> String {
        for p in prefixes {
            if text.hasPrefix(p) {
                return String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }
}
