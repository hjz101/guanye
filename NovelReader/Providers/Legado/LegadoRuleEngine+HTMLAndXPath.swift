import Foundation
import SwiftSoup

extension LegadoRuleEngine {
    func isBareJSONKeyPath(_ rule: String) -> Bool {
        guard !rule.isEmpty else { return false }
        if rule.hasPrefix(".") || rule.hasPrefix("#") || rule.hasPrefix("/") { return false }
        if rule.contains("@") || rule.contains("/") || rule.contains(" ") || rule.contains(":") { return false }
        return true
    }

    // MARK: - HTML / CSS / Legado Shorthand

    private func parseHTMLRoot(_ html: String) throws -> Element? {
        let lowerPrefix = html.prefix(512).lowercased()
        if lowerPrefix.contains("<html") || lowerPrefix.contains("<head") || lowerPrefix.contains("<!doctype") {
            return try SwiftSoup.parse(html, baseUrl)
        }
        let doc = try SwiftSoup.parseBodyFragment(html, baseUrl)
        return doc.body()
    }

    func selectHTMLFragments(selectorChain: String, in html: String) throws -> [String] {
        guard let root = try parseHTMLRoot(html) else { return [] }
        let elements = try resolveElements(chain: selectorChain, from: [root])
        return try elements.map { try $0.outerHtml() }
    }

    func extractHTMLString(selectorChain: String, attribute forcedAttr: String?, in html: String) throws -> String {
        guard let root = try parseHTMLRoot(html) else { return "" }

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
                // When evaluating bare attributes (`href` / `src`) on an HTML fragment like `<a href="...">`,
                // SwiftSoup wraps it inside `<body>`, so check the first child element as well.
                if parts.isEmpty, let firstChild = el.children().first() {
                    let childVal = try firstChild.attr(targetAttr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !childVal.isEmpty { return childVal }
                }
            }
            return ""
        }
    }

    private static let structuredBlockTags: Set<String> = [
        "h1", "h2", "h3", "h4", "h5", "h6",
        "p", "div", "li", "blockquote", "pre",
        "section", "article", "header", "footer", "tr", "dt", "dd"
    ]

    private static let terminalAttributeTokens: Set<String> = [
        "text", "textnodes", "owntext", "html", "outerhtml", "all",
        "href", "src", "data-src", "data-original", "title", "alt", "content", "value"
    ]

    static func extractStructuredPlainText(from root: Element, removingSelectors: String = "script, style") throws -> String {
        guard let clone = root.copy() as? Element else {
            return try root.text().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !removingSelectors.isEmpty {
            _ = try? clone.select(removingSelectors).remove()
        }

        let blockTags = Self.structuredBlockTags
        var paragraphs: [String] = []
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            let collapsed = Self.collapseWhitespace(buffer)
            if !collapsed.isEmpty {
                paragraphs.append(collapsed)
            }
            buffer = ""
        }

        func walk(_ node: Node) {
            if let textNode = node as? TextNode {
                buffer.append(textNode.getWholeText())
                return
            }
            guard let el = node as? Element else { return }
            let tag = el.tagName().lowercased()
            if tag == "br" {
                flushBuffer()
                return
            }
            let isBlock = blockTags.contains(tag)
            if isBlock { flushBuffer() }
            for child in el.getChildNodes() {
                walk(child)
            }
            if isBlock { flushBuffer() }
        }

        for child in clone.getChildNodes() {
            walk(child)
        }
        flushBuffer()

        if !paragraphs.isEmpty {
            return paragraphs.joined(separator: "\n")
        }
        return try clone.text().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func collapseWhitespace(_ input: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(input.unicodeScalars.count)
        var pendingSpace = false
        for scalar in input.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" || scalar == "\u{00A0}" {
                if !scalars.isEmpty {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    scalars.append(" ")
                    pendingSpace = false
                }
                scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractCleanText(from element: Element) throws -> String {
        try Self.extractStructuredPlainText(from: element, removingSelectors: "script, style")
    }

    private func isTerminalAttributeToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        if Self.terminalAttributeTokens.contains(lower) { return true }
        if lower.hasPrefix("data-") || lower.hasPrefix("aria-") {
            return !lower.contains(".") && !lower.contains("#") && !lower.contains("[")
                && !lower.contains(" ") && !lower.contains(">") && !lower.contains(":") && !lower.contains("!")
        }
        return false
    }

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

        if let bangIdx = Self.findTopLevelExcludeBang(in: step) {
            let suffix = String(step[step.index(after: bangIdx)...])
            step = String(step[..<bangIdx])
            for token in suffix.components(separatedBy: CharacterSet(charactersIn: ":,")) {
                if let idx = Int(token.trimmingCharacters(in: .whitespaces)) {
                    excludeIndices.insert(idx)
                }
            }
        }

        if step == "children" {
            return (":root > *", nil, excludeIndices)
        }

        let prefixes: [(prefix: String, transform: (String) -> String)] = [
            ("class.", { name in
                name.split(separator: " ").map { ".\($0)" }.joined()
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

        let (core, index) = splitTrailingIndex(step)
        return (Self.normalizeQuotedContainsPseudoSelectors(core), index, excludeIndices)
    }

    private static let quotedContainsPseudoRegex = try? NSRegularExpression(
        pattern: #":(contains|containsOwn|containsData)\(\s*(['"])((?:\\.|(?!\2).)*)\2\s*\)"#,
        options: []
    )

    /// SwiftSoup / jSoup `:contains(text)` treats surrounding quotes literally, whereas jQuery/源阅 rules
    /// often write `:contains('年份')` or `:contains("导演")`. Strip outer quotes before querying SwiftSoup.
    private static func normalizeQuotedContainsPseudoSelectors(_ selector: String) -> String {
        guard selector.contains(":contains"), let regex = Self.quotedContainsPseudoRegex else {
            return selector
        }
        let nsRange = NSRange(selector.startIndex..., in: selector)
        return regex.stringByReplacingMatches(in: selector, range: nsRange, withTemplate: ":$1($3)")
    }

    /// Finds Legado's trailing `!<index>([:,]<index>)*` exclusion modifier only outside `[...]` / `(...)` / quotes,
    /// so valid CSS inequality attribute selectors like `a[href!="#"]` remain intact.
    private static func findTopLevelExcludeBang(in step: String) -> String.Index? {
        var cursor = step.startIndex
        var bracketDepth = 0
        var parenDepth = 0
        var quote: Character?
        var escaped = false
        while cursor < step.endIndex {
            let ch = step[cursor]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                bracketDepth = max(0, bracketDepth - 1)
            } else if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
            } else if ch == "!" && bracketDepth == 0 && parenDepth == 0 {
                let tail = step[step.index(after: cursor)...].trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty,
                   tail.allSatisfy({ $0.isNumber || $0 == "-" || $0 == ":" || $0 == "," || $0.isWhitespace }) {
                    return cursor
                }
            }
            cursor = step.index(after: cursor)
        }
        return nil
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

    func isXPathRule(_ rule: String) -> Bool {
        rule.hasPrefix("//") || rule.hasPrefix("./") || rule.hasPrefix("@XPath:") || rule.hasPrefix("@xpath:") || rule.hasPrefix("xpath:")
    }

    func translateXPath(_ rawXPath: String) -> (selector: String, attribute: String?) {
        var path = rawXPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var attribute: String?

        if path.hasSuffix("/text()") {
            attribute = "text"
            path = String(path.dropLast("/text()".count))
        } else if let regex = Self.xpathTrailingAttrRegex,
                  let match = regex.firstMatch(in: path, range: NSRange(location: 0, length: (path as NSString).length)),
                  let attrRange = Range(match.range, in: path) {
            let attrSegment = String(path[attrRange])
            attribute = String(attrSegment.dropFirst(2))
            path = String(path[..<attrRange.lowerBound])
        } else if path.hasPrefix("@") {
            return ("", String(path.dropFirst()))
        }

        if path.hasPrefix("./") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("//") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("/") { path = String(path.dropFirst(1)) }

        let descendantGroups = path.components(separatedBy: "//")
        let cssGroups = descendantGroups.map { group -> String in
            let segments = group.components(separatedBy: "/").filter { !$0.isEmpty }
            return segments.map { translateXPathSegment($0) }.joined(separator: " > ")
        }.filter { !$0.isEmpty }

        return (cssGroups.joined(separator: " "), attribute)
    }

    private static let xpathTrailingAttrRegex = try? NSRegularExpression(pattern: #"/(@[a-zA-Z0-9_\-]+)$"#)
    private static let xpathContainsAttrRegex = try? NSRegularExpression(pattern: #"\[contains\(@([a-zA-Z0-9_\-]+)\s*,\s*['"]([^'"]+)['"]\)\]"#)
    private static let xpathExactAttrRegex = try? NSRegularExpression(pattern: #"\[@([a-zA-Z0-9_\-]+)=['"]([^'"]+)['"]\]"#)
    private static let xpathIndexRegex = try? NSRegularExpression(pattern: #"\[(\d+)\]"#)

    private func translateXPathSegment(_ segment: String) -> String {
        var result = segment
        if let regex = Self.xpathContainsAttrRegex {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1*=\"$2\"]")
        }
        if let regex = Self.xpathExactAttrRegex {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1=\"$2\"]")
        }
        if let regex = Self.xpathIndexRegex {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: ":nth-of-type($1)")
        }
        return result
    }
}
