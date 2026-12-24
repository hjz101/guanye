import CoreGraphics
import Foundation
import UIKit

// MARK: - Pure Swift CSS Parser & Resolver (Thread-Safe, Cached)

enum ReaderCSSStyleSheet {
    private final class ParseBox: NSObject {
        let parsed: ParsedReaderCSSBlock
        init(_ parsed: ParsedReaderCSSBlock) { self.parsed = parsed }
    }

    private final class ParseCache: @unchecked Sendable {
        static let shared = ParseCache()
        private let storage: NSCache<NSString, ParseBox> = {
            let c = NSCache<NSString, ParseBox>()
            c.countLimit = 96
            c.totalCostLimit = 12 * 1024 * 1024
            nonisolated(unsafe) let cacheRef = c
            NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: nil
            ) { _ in
                cacheRef.removeAllObjects()
            }
            return c
        }()
        func object(forKey key: NSString) -> ParseBox? { storage.object(forKey: key) }
        func setObject(_ obj: ParseBox, forKey key: NSString, cost: Int = 1024) {
            storage.setObject(obj, forKey: key, cost: max(1, cost))
        }
    }

    /// Parses one scoped CSS block. Supports BOTH bare declarations (`color: var(--accent);`)
    /// AND full selector rules (`.chapter-kicker { ... }`, `::before { ... }`, `.dark { ... }`,
    /// `@media (prefers-color-scheme: dark) { ... }`).
    static func parse(_ rawCSS: String, defaultScope: ReaderCSSScope) -> ParsedReaderCSSBlock {
        let key = "\(defaultScope.rawValue)|\(rawCSS.hashValue)|\(rawCSS.utf8.count)" as NSString
        if let cached = ParseCache.shared.object(forKey: key) {
            return cached.parsed
        }

        let stripped = stripComments(rawCSS)
        var rules: [ParsedReaderCSSBlock.Rule] = []
        var diagnostics: [ReaderCSSDiagnostic] = []

        parseChunk(
            stripped,
            baseLine: 1,
            defaultScope: defaultScope.rawValue,
            inheritedDark: false,
            rules: &rules,
            diagnostics: &diagnostics
        )

        // Validate declarations for user diagnostics
        for rule in rules {
            for decl in rule.declarations {
                if !isSupportedProperty(decl.property) {
                    diagnostics.append(ReaderCSSDiagnostic(
                        line: decl.line,
                        severity: .warning,
                        message: "未支持的属性「\(decl.property)」将被忽略"
                    ))
                } else if decl.property == "background-image" || decl.property == "background" {
                    if isSVGBackgroundValue(decl.value),
                       ReaderSVGRenderer.extractSVGXML(from: decl.value) == nil {
                        diagnostics.append(ReaderCSSDiagnostic(
                            line: decl.line,
                            severity: .error,
                            message: "SVG 语法无效或包含受限标签（不支持 script/外链）"
                        ))
                    } else if isRasterImageBackgroundValue(decl.value),
                              extractRasterImageData(from: decl.value) == nil {
                        diagnostics.append(ReaderCSSDiagnostic(
                            line: decl.line,
                            severity: .error,
                            message: "内嵌图片 Base64 数据无效或体积超限（上限 8MB）"
                        ))
                    }
                }
            }
        }

        let result = ParsedReaderCSSBlock(rules: rules, diagnostics: diagnostics)
        ParseCache.shared.setObject(ParseBox(result), forKey: key, cost: max(1024, rawCSS.utf8.count))
        return result
    }

    /// Resolves all 3 CSS blocks (falling back cleanly to legacy `ChapterTitleThemeConfig` / `CommentStyleThemeConfig`
    /// whenever a block is nil or empty).
    static func resolve(
        titleCSS: String?,
        bubbleCSS: String?,
        godCSS: String?,
        legacyTitle: ChapterTitleThemeConfig,
        legacyComments: CommentStyleThemeConfig,
        isDark: Bool
    ) -> ResolvedReaderCSS {
        let hasTitle = !(titleCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasBubble = !(bubbleCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasGod = !(godCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        var titleBlock = hasTitle ? baselineChapterTitleBlock(legacyTitle) : legacyChapterTitleBlock(legacyTitle, isDark: isDark)
        var kickerBlock = legacyKickerBlock(legacyTitle)
        if hasTitle, let css = titleCSS {
            let parsed = parse(css, defaultScope: .chapterTitle)
            applyParsed(parsed, isDark: isDark, primarySelector: ".chapter-title", primary: &titleBlock, secondaryMap: [
                ".chapter-kicker": { block in kickerBlock.merge(from: block) },
                ".kicker": { block in kickerBlock.merge(from: block) }
            ])
        }

        var bubbleBlock = hasBubble ? CSSStyleBlock() : legacyCommentBubbleBlock(legacyComments)
        if hasBubble, let css = bubbleCSS {
            let parsed = parse(css, defaultScope: .commentBubble)
            applyParsed(parsed, isDark: isDark, primarySelector: ".comment-bubble", primary: &bubbleBlock, secondaryMap: [:])
        }
        applyCommentBubbleGeometryOverrides(from: legacyComments, to: &bubbleBlock)

        var godBlock = hasGod ? CSSStyleBlock() : legacyGodCommentBlock(legacyComments)
        var godTagBlock = hasGod ? defaultGodTagBlock() : legacyGodTagBlock(legacyComments)
        var godTextBlock = hasGod ? defaultGodTextBlock() : legacyGodTextBlock()
        if hasGod, let css = godCSS {
            let parsed = parse(css, defaultScope: .godComment)
            var explicitTagAfter = false
            applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &godBlock, secondaryMap: [
                ".god-comment-tag": { block in
                    if block.after.text != nil { explicitTagAfter = true }
                    godTagBlock.merge(from: block)
                },
                ".tag": { block in
                    if block.after.text != nil { explicitTagAfter = true }
                    godTagBlock.merge(from: block)
                },
                ".god-comment-text": { block in godTextBlock.merge(from: block) },
                ".text": { block in godTextBlock.merge(from: block) }
            ])
            // When a theme styles `.god-comment-tag` as a badge pill (`background-color` / `border`)
            // without explicitly setting `::after`, drop the plain-text fallback separator `｜` so it
            // doesn't get trapped inside the rounded pill.
            if godTagBlock.hasBoxDecoration && !explicitTagAfter {
                godTagBlock.after.text = nil
            }
        }

        return ResolvedReaderCSS(
            chapterTitle: titleBlock,
            chapterKicker: kickerBlock,
            commentBubble: bubbleBlock,
            godComment: godBlock,
            godCommentTag: godTagBlock,
            godCommentText: godTextBlock,
            usesCustomTitleCSS: hasTitle,
            usesCustomBubbleCSS: hasBubble,
            usesCustomGodCSS: hasGod
        )
    }

    /// Resolves optional lightweight CSS box rules for themed UI cards (Settings & subpages).
    static func resolveCardBox(css: String?, isDark: Bool) -> CSSStyleBlock? {
        guard let css, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let parsed = parse(css, defaultScope: .godComment)
        var block = CSSStyleBlock()
        var cardOverride = CSSStyleBlock()
        applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &block, secondaryMap: [
            ".card": { b in cardOverride.merge(from: b) },
            ".settings-card": { b in cardOverride.merge(from: b) }
        ])
        block.merge(from: cardOverride)
        return block
    }

    /// Resolves CSS styling for card corner/header ornaments.
    /// Dedicated `css` accepts `.card-ornament`, `.ornament`, bare declarations, or any CSS library scope;
    /// `fallbackCardCSS` only extracts explicit `.card-ornament` / `.ornament` rules.
    static func resolveCardOrnament(css: String?, fallbackCardCSS: String? = nil, isDark: Bool) -> CSSStyleBlock? {
        if let css, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = parse(css, defaultScope: .godComment)
            var block = CSSStyleBlock()
            var specific = CSSStyleBlock()
            applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &block, secondaryMap: [
                ".card": { b in block.merge(from: b) },
                ".settings-card": { b in block.merge(from: b) },
                ".chapter-title": { b in block.merge(from: b) },
                ".comment-bubble": { b in block.merge(from: b) },
                ".ornament": { b in specific.merge(from: b) },
                ".card-ornament": { b in specific.merge(from: b) }
            ])
            block.merge(from: specific)
            if hasVisibleElementStyle(block) { return block }
        }
        if let fallbackCardCSS, !fallbackCardCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = parse(fallbackCardCSS, defaultScope: .godComment)
            var ignored = CSSStyleBlock()
            var specific = CSSStyleBlock()
            applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &ignored, secondaryMap: [
                ".ornament": { b in specific.merge(from: b) },
                ".card-ornament": { b in specific.merge(from: b) }
            ])
            if hasVisibleElementStyle(specific) { return specific }
        }
        return nil
    }

    /// Resolves CSS styling for themed settings/directory icon badges.
    /// Dedicated `css` accepts `.icon-badge`, `.card-icon`, bare declarations, or any CSS library scope;
    /// `fallbackCardCSS` only extracts explicit `.icon-badge` / `.card-icon` rules.
    static func resolveIconBadge(css: String?, fallbackCardCSS: String? = nil, isDark: Bool) -> CSSStyleBlock? {
        if let css, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = parse(css, defaultScope: .godComment)
            var block = CSSStyleBlock()
            var specific = CSSStyleBlock()
            applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &block, secondaryMap: [
                ".card": { b in block.merge(from: b) },
                ".settings-card": { b in block.merge(from: b) },
                ".chapter-title": { b in block.merge(from: b) },
                ".comment-bubble": { b in block.merge(from: b) },
                ".card-icon": { b in specific.merge(from: b) },
                ".icon-badge": { b in specific.merge(from: b) }
            ])
            block.merge(from: specific)
            if hasVisibleElementStyle(block) { return block }
        }
        if let fallbackCardCSS, !fallbackCardCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = parse(fallbackCardCSS, defaultScope: .godComment)
            var ignored = CSSStyleBlock()
            var specific = CSSStyleBlock()
            applyParsed(parsed, isDark: isDark, primarySelector: ".god-comment", primary: &ignored, secondaryMap: [
                ".card-icon": { b in specific.merge(from: b) },
                ".icon-badge": { b in specific.merge(from: b) }
            ])
            if hasVisibleElementStyle(specific) { return specific }
        }
        return nil
    }

    private static func hasVisibleElementStyle(_ block: CSSStyleBlock) -> Bool {
        block.hasBoxDecoration
            || block.color != nil
            || block.borderRadius != nil
            || block.borderRadiusIsCapsule
            || block.contentOverride != nil
            || block.before.text != nil
            || block.after.text != nil
    }

    // MARK: - Rule Application

    private static func applyParsed(
        _ parsed: ParsedReaderCSSBlock,
        isDark: Bool,
        primarySelector: String,
        primary: inout CSSStyleBlock,
        secondaryMap: [String: (CSSStyleBlock) -> Void]
    ) {
        // Detect `.styles`-converted chapter-title pattern where `.text { display: none; }` and
        // `::before` / `::after` use `content: js(...)` to split chapter number & title.
        let usesJSTitleSplit: Bool = (primarySelector == ".chapter-title") && parsed.rules.contains { rule in
            let sel = rule.selector.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard sel.hasSuffix("::before") || sel.hasSuffix(":before") || sel.hasSuffix("::after") || sel.hasSuffix(":after") else {
                return false
            }
            return rule.declarations.contains { $0.property == "content" && isJSContentExpression($0.value) }
        }
        if usesJSTitleSplit {
            primary.prefersSplitHeading = true
        }

        // Apply light/base rules first, then dark-mode rules so dark overrides cleanly.
        for passDark in [false, true] {
            if passDark && !isDark { continue }
            for rule in parsed.rules where rule.isDark == passDark {
                let norm = rule.selector.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isBefore = norm.hasSuffix("::before") || norm.hasSuffix(":before")
                let isAfter = norm.hasSuffix("::after") || norm.hasSuffix(":after")
                let baseSelector = norm
                    .replacingOccurrences(of: "::before", with: "")
                    .replacingOccurrences(of: ":before", with: "")
                    .replacingOccurrences(of: "::after", with: "")
                    .replacingOccurrences(of: ":after", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                let matchesPrimary = baseSelector.isEmpty
                    || baseSelector == primarySelector
                    || baseSelector == "&"
                    || baseSelector == ":root"
                    || (primarySelector == ".chapter-title" && (baseSelector == "h1" || baseSelector == "h2"))

                var block = CSSStyleBlock()
                if isBefore {
                    if usesJSTitleSplit && matchesPrimary {
                        for d in rule.declarations where d.property != "content" {
                            applyDeclaration(property: d.property, value: d.value, to: &block)
                        }
                        if let kickerHandler = secondaryMap[".chapter-kicker"] {
                            kickerHandler(block)
                        }
                        continue
                    }
                    for d in rule.declarations {
                        if d.property == "content" {
                            if !isJSContentExpression(d.value) {
                                block.before.text = parseQuotedString(d.value)
                            }
                        } else if d.property == "color" {
                            block.before.color = parseColor(d.value)
                        }
                    }
                } else if isAfter {
                    if usesJSTitleSplit && matchesPrimary {
                        for d in rule.declarations where d.property != "content" {
                            applyDeclaration(property: d.property, value: d.value, to: &block)
                        }
                        primary.merge(from: block)
                        continue
                    }
                    for d in rule.declarations {
                        if d.property == "content" {
                            if !isJSContentExpression(d.value) {
                                block.after.text = parseQuotedString(d.value)
                            }
                        } else if d.property == "color" {
                            block.after.color = parseColor(d.value)
                        }
                    }
                } else {
                    for d in rule.declarations {
                        applyDeclaration(property: d.property, value: d.value, to: &block)
                    }
                }

                if matchesPrimary {
                    primary.merge(from: block)
                } else if let handler = secondaryMap[baseSelector] {
                    handler(block)
                }
            }
        }
    }

    // MARK: - Tokenizer / Chunk Parser

    private static func stripComments(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        let chars = Array(input)
        var i = 0
        var inQuote: Character? = nil
        while i < chars.count {
            let c = chars[i]
            if let q = inQuote {
                out.append(c)
                if c == "\\" && i + 1 < chars.count {
                    i += 1
                    out.append(chars[i])
                } else if c == q {
                    inQuote = nil
                }
                i += 1
                continue
            }
            if c == "\"" || c == "'" {
                inQuote = c
                out.append(c)
                i += 1
                continue
            }
            if c == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                    if chars[i] == "\n" { out.append("\n") } // preserve line numbers!
                    i += 1
                }
                i = min(chars.count, i + 2)
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    private static func parseChunk(
        _ chunk: String,
        baseLine: Int,
        defaultScope: String,
        inheritedDark: Bool,
        depth: Int = 0,
        rules: inout [ParsedReaderCSSBlock.Rule],
        diagnostics: inout [ReaderCSSDiagnostic]
    ) {
        guard depth < 16 else { return }
        let chars = Array(chunk)
        var i = 0
        var currentLine = baseLine
        var looseDecls: [ParsedReaderCSSBlock.Declaration] = []

        func skipWhitespace() {
            while i < chars.count && chars[i].isWhitespace {
                if chars[i] == "\n" { currentLine += 1 }
                i += 1
            }
        }

        while i < chars.count {
            skipWhitespace()
            if i >= chars.count { break }

            let segmentStart = i
            let segmentStartLine = currentLine
            var inQuote: Character? = nil
            var parenDepth = 0
            var foundBrace = false
            var foundSemicolon = false

            while i < chars.count {
                let c = chars[i]
                if c == "\n" { currentLine += 1 }
                if let q = inQuote {
                    if c == "\\" && i + 1 < chars.count {
                        i += 2
                        continue
                    }
                    if c == q { inQuote = nil }
                    i += 1
                    continue
                }
                if c == "\"" || c == "'" {
                    inQuote = c
                    i += 1
                    continue
                }
                if c == "(" { parenDepth += 1 }
                else if c == ")" { parenDepth = max(0, parenDepth - 1) }
                else if parenDepth == 0 && c == "{" {
                    foundBrace = true
                    break
                } else if parenDepth == 0 && c == ";" {
                    foundSemicolon = true
                    break
                }
                i += 1
            }

            let header = String(chars[segmentStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)

            if foundBrace {
                // Consume matching balanced `{ ... }`
                i += 1 // skip '{'
                let bodyStart = i
                let bodyStartLine = currentLine
                var braceDepth = 1
                var bQuote: Character? = nil
                while i < chars.count && braceDepth > 0 {
                    let c = chars[i]
                    if c == "\n" { currentLine += 1 }
                    if let q = bQuote {
                        if c == "\\" && i + 1 < chars.count { i += 2; continue }
                        if c == q { bQuote = nil }
                        i += 1
                        continue
                    }
                    if c == "\"" || c == "'" { bQuote = c; i += 1; continue }
                    if c == "{" { braceDepth += 1 }
                    else if c == "}" {
                        braceDepth -= 1
                        if braceDepth == 0 { break }
                    }
                    i += 1
                }
                if braceDepth != 0 {
                    diagnostics.append(ReaderCSSDiagnostic(line: segmentStartLine, severity: .error, message: "缺少闭合花括号 '}'"))
                }
                let body = String(chars[bodyStart..<min(i, chars.count)])
                if i < chars.count && chars[i] == "}" { i += 1 }

                let lowerHeader = header.lowercased()
                if lowerHeader.hasPrefix("@media") {
                    let isMediaDark = lowerHeader.contains("dark")
                    if isMediaDark || !lowerHeader.contains("light") {
                        parseChunk(body, baseLine: bodyStartLine, defaultScope: defaultScope, inheritedDark: inheritedDark || isMediaDark, depth: depth + 1, rules: &rules, diagnostics: &diagnostics)
                    }
                } else if lowerHeader == "@dark" || lowerHeader.hasPrefix("@dark ") {
                    parseChunk(body, baseLine: bodyStartLine, defaultScope: defaultScope, inheritedDark: true, depth: depth + 1, rules: &rules, diagnostics: &diagnostics)
                } else {
                    for rawSel in header.split(separator: ",") {
                        var sel = rawSel.trimmingCharacters(in: .whitespacesAndNewlines)
                        var selDark = inheritedDark
                        if sel.lowercased().hasPrefix(".dark ") || sel.lowercased() == ".dark" {
                            selDark = true
                            sel = String(sel.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                        } else if sel.lowercased().hasPrefix(".dark:") {
                            selDark = true
                            sel = String(sel.dropFirst(5))
                        }
                        if sel.isEmpty { sel = defaultScope }
                        let decls = parseDeclarations(body, startLine: bodyStartLine)
                        if !decls.isEmpty {
                            rules.append(ParsedReaderCSSBlock.Rule(selector: sel, isDark: selDark, declarations: decls))
                        }
                    }
                }
            } else {
                // Bare declaration (e.g. `color: var(--accent);`)
                if foundSemicolon { i += 1 }
                if !header.isEmpty {
                    if let pair = splitDeclaration(header) {
                        looseDecls.append(ParsedReaderCSSBlock.Declaration(property: pair.0, value: pair.1, line: segmentStartLine))
                    } else {
                        diagnostics.append(ReaderCSSDiagnostic(line: segmentStartLine, severity: .warning, message: "无法解析声明「\(header.prefix(24))」"))
                    }
                }
            }
        }

        if !looseDecls.isEmpty {
            rules.insert(
                ParsedReaderCSSBlock.Rule(selector: defaultScope, isDark: inheritedDark, declarations: looseDecls),
                at: 0
            )
        }
    }

    private static func parseDeclarations(_ body: String, startLine: Int) -> [ParsedReaderCSSBlock.Declaration] {
        var result: [ParsedReaderCSSBlock.Declaration] = []
        let chars = Array(body)
        var i = 0
        var line = startLine
        var segStart = 0
        var segLine = startLine
        var inQuote: Character? = nil
        var parenDepth = 0

        func flush(_ endIdx: Int) {
            let raw = String(chars[segStart..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, let pair = splitDeclaration(raw) {
                result.append(ParsedReaderCSSBlock.Declaration(property: pair.0, value: pair.1, line: segLine))
            }
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\n" { line += 1 }
            if let q = inQuote {
                if c == "\\" && i + 1 < chars.count { i += 2; continue }
                if c == q { inQuote = nil }
                i += 1
                continue
            }
            if c == "\"" || c == "'" { inQuote = c; i += 1; continue }
            if c == "(" { parenDepth += 1 }
            else if c == ")" { parenDepth = max(0, parenDepth - 1) }
            else if parenDepth == 0 && c == ";" {
                flush(i)
                segStart = i + 1
                segLine = line
            }
            i += 1
        }
        if segStart < chars.count { flush(chars.count) }
        return result
    }

    private static func splitDeclaration(_ raw: String) -> (String, String)? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let prop = raw[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let val = raw[raw.index(after: colon)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "!important", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prop.isEmpty, !val.isEmpty else { return nil }
        return (prop, val)
    }

    private static func isSupportedProperty(_ prop: String) -> Bool {
        switch prop {
        case "color", "font-size", "font-weight", "font-style", "font-family",
             "letter-spacing", "line-height", "text-align", "opacity", "vertical-align",
             "display",
             "background", "background-color", "background-image", "background-size",
             "background-position", "background-repeat", "svg-cap-insets", "border-image-slice",
             "border", "border-top", "border-right", "border-bottom", "border-left",
             "border-width", "border-color", "border-style", "border-radius",
             "padding", "padding-top", "padding-right", "padding-bottom", "padding-left",
             "margin", "margin-top", "margin-right", "margin-bottom", "margin-left",
             "width", "min-width", "height", "min-height",
             "text-offset-x", "text-offset-y", "transform",
             "box-shadow", "content":
            return true
        default:
            return false
        }
    }

    private static func isJSContentExpression(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("js(") && lower.hasSuffix(")")
    }

    private static func isSVGBackgroundValue(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("data:image/svg") || lower.contains("<svg")
    }

    private static func isRasterImageBackgroundValue(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("data:image/png")
            || lower.contains("data:image/jpeg")
            || lower.contains("data:image/jpg")
            || lower.contains("data:image/webp")
            || lower.contains("data:image/gif")
            || lower.contains("data:image/heic")
            || lower.contains("data:image/avif")
            || lower.contains("data:image/bmp")
    }

    /// Extracts the inner string of the first `url(...)` token inside a CSS value (including
    /// shorthand `background: url(...) no-repeat center / 100% 100%` declarations).
    private static func extractFirstURLToken(from rawValue: String) -> String? {
        guard let urlRange = rawValue.range(of: "url(", options: .caseInsensitive) else {
            return nil
        }
        var idx = urlRange.upperBound
        while idx < rawValue.endIndex && rawValue[idx].isWhitespace {
            idx = rawValue.index(after: idx)
        }
        guard idx < rawValue.endIndex else { return nil }
        let firstChar = rawValue[idx]
        if firstChar == "\"" || firstChar == "'" {
            let quote = firstChar
            idx = rawValue.index(after: idx)
            let start = idx
            while idx < rawValue.endIndex {
                let c = rawValue[idx]
                if c == "\\" {
                    let next = rawValue.index(after: idx)
                    idx = next < rawValue.endIndex ? rawValue.index(after: next) : next
                    continue
                }
                if c == quote {
                    return String(rawValue[start..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                idx = rawValue.index(after: idx)
            }
            return nil
        } else {
            let start = idx
            while idx < rawValue.endIndex && rawValue[idx] != ")" {
                idx = rawValue.index(after: idx)
            }
            guard idx < rawValue.endIndex else { return nil }
            return String(rawValue[start..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func extractRasterImageData(from rawValue: String) -> Data? {
        var trimmed = extractFirstURLToken(from: rawValue)
            ?? rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
           (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            trimmed = String(trimmed.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("data:image/png")
                || lower.hasPrefix("data:image/jpeg")
                || lower.hasPrefix("data:image/jpg")
                || lower.hasPrefix("data:image/webp")
                || lower.hasPrefix("data:image/gif")
                || lower.hasPrefix("data:image/heic")
                || lower.hasPrefix("data:image/avif")
                || lower.hasPrefix("data:image/bmp"),
              let commaIdx = trimmed.firstIndex(of: ",") else {
            return nil
        }
        let meta = trimmed[..<commaIdx].lowercased()
        guard meta.contains("base64") else { return nil }
        let rawPayloadSlice = trimmed[trimmed.index(after: commaIdx)...]
        guard rawPayloadSlice.utf8.count <= 16_000_000 else { return nil }
        var payload = String(rawPayloadSlice)
        if payload.contains("%"), let unescaped = payload.removingPercentEncoding {
            guard unescaped.utf8.count <= 16_000_000 else { return nil }
            payload = unescaped
        }
        // Strip whitespace/newlines and normalize URL-safe Base64 alphabet if used.
        let sanitizedScalars = payload.unicodeScalars.compactMap { scalar -> Character? in
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return nil }
            if scalar == "-" { return "+" }
            if scalar == "_" { return "/" }
            return Character(scalar)
        }
        var normalized = String(sanitizedScalars)
        let remainder = normalized.count % 4
        if remainder > 0 {
            normalized.append(String(repeating: "=", count: 4 - remainder))
        }
        guard normalized.utf8.count <= 12_000_000,
              let data = Data(base64Encoded: normalized, options: .ignoreUnknownCharacters),
              data.count <= 8_388_608,
              !data.isEmpty else {
            return nil
        }
        return data
    }

    // MARK: - Declaration Application

    private static func applyDeclaration(property: String, value: String, to block: inout CSSStyleBlock) {
        switch property {
        case "color":
            block.color = parseColor(value)
        case "font-size":
            let v = value.lowercased()
            if v.hasSuffix("em"), let num = Double(v.dropLast(2)) {
                block.fontSizeEm = CGFloat(num)
            } else if let len = parseLength(v) {
                block.fontSize = len
            }
        case "font-weight":
            block.fontWeight = parseFontWeight(value)
        case "font-style":
            block.isItalic = value.lowercased().contains("italic") || value.lowercased().contains("oblique")
        case "font-family":
            let first = value.split(separator: ",").first.map {
                String($0).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            }
            block.fontFamilyName = first
        case "letter-spacing":
            block.letterSpacing = parseNumericPoints(value)
        case "line-height":
            block.lineHeight = parseNumericPoints(value)
        case "text-align":
            switch value.lowercased() {
            case "center": block.textAlignment = .center
            case "right", "end": block.textAlignment = .right
            default: block.textAlignment = .left
            }
        case "opacity":
            if let num = Double(value) { block.opacity = CGFloat(min(max(num, 0.05), 1.0)) }
        case "vertical-align":
            switch value.lowercased() {
            case "super": block.baselineOffset = 3.5
            case "sub": block.baselineOffset = -2.0
            case "baseline": block.baselineOffset = 0
            default:
                if let pts = parseNumericPoints(value) { block.baselineOffset = pts }
            }
        case "background-color":
            block.backgroundColor = parseColor(value)
        case "background":
            let lower = value.lowercased()
            if lower == "none" {
                block.backgroundSVGXML = nil
                block.backgroundImageData = nil
                block.backgroundGradient = nil
                block.clearsBackgroundImage = true
            } else if lower.contains("linear-gradient(") {
                block.backgroundGradient = parseLinearGradient(value)
                block.clearsBackgroundImage = false
            } else if isSVGBackgroundValue(value) {
                if let xml = ReaderSVGRenderer.extractSVGXML(from: value) {
                    block.backgroundSVGXML = xml
                    block.backgroundImageData = nil
                    block.clearsBackgroundImage = false
                }
            } else if isRasterImageBackgroundValue(value) {
                if let data = extractRasterImageData(from: value) {
                    block.backgroundImageData = data
                    block.backgroundSVGXML = nil
                    block.clearsBackgroundImage = false
                    if lower.contains("no-repeat") { block.backgroundRepeat = .noRepeat }
                    else if lower.contains("repeat-x") { block.backgroundRepeat = .repeatX }
                    else if lower.contains("repeat-y") { block.backgroundRepeat = .repeatY }
                }
            } else {
                block.backgroundColor = parseColor(value)
            }
        case "background-image":
            let lower = value.lowercased()
            if lower == "none" {
                block.backgroundSVGXML = nil
                block.backgroundImageData = nil
                block.backgroundGradient = nil
                block.clearsBackgroundImage = true
            } else if lower.contains("linear-gradient(") {
                block.backgroundGradient = parseLinearGradient(value)
                block.clearsBackgroundImage = false
            } else if isSVGBackgroundValue(value), let xml = ReaderSVGRenderer.extractSVGXML(from: value) {
                block.backgroundSVGXML = xml
                block.backgroundImageData = nil
                block.clearsBackgroundImage = false
            } else if isRasterImageBackgroundValue(value), let data = extractRasterImageData(from: value) {
                block.backgroundImageData = data
                block.backgroundSVGXML = nil
                block.clearsBackgroundImage = false
            }
        case "background-size":
            block.backgroundSize = parseBackgroundSize(value)
        case "background-position":
            block.backgroundPosition = parseBackgroundPosition(value)
        case "background-repeat":
            block.backgroundRepeat = CSSBackgroundRepeat(rawValue: value.lowercased()) ?? .noRepeat
        case "svg-cap-insets", "border-image-slice":
            block.svgCapInsets = parseBoxInsets(value)
        case "border":
            let edge = parseBorderEdge(value)
            block.borders = CSSBorders(top: edge, right: edge, bottom: edge, left: edge)
        case "border-top":
            block.borders.top = parseBorderEdge(value)
        case "border-right":
            block.borders.right = parseBorderEdge(value)
        case "border-bottom":
            block.borders.bottom = parseBorderEdge(value)
        case "border-left":
            block.borders.left = parseBorderEdge(value)
        case "border-width":
            if let w = parseNumericPoints(value) {
                block.borders.top.width = w; block.borders.right.width = w
                block.borders.bottom.width = w; block.borders.left.width = w
                if block.borders.top.style == .none {
                    block.borders.top.style = .solid; block.borders.right.style = .solid
                    block.borders.bottom.style = .solid; block.borders.left.style = .solid
                }
            }
        case "border-color":
            let c = parseColor(value)
            block.borders.top.color = c; block.borders.right.color = c
            block.borders.bottom.color = c; block.borders.left.color = c
        case "border-style":
            let st = CSSBorderLineStyle(rawValue: value.lowercased()) ?? .solid
            block.borders.top.style = st; block.borders.right.style = st
            block.borders.bottom.style = st; block.borders.left.style = st
        case "border-radius":
            let lower = value.lowercased()
            if lower.contains("999") || lower.contains("50%") {
                block.borderRadiusIsCapsule = true
                block.borderRadius = 999
            } else if let r = parseNumericPoints(lower) {
                block.borderRadius = max(0, r)
                block.borderRadiusIsCapsule = false
            }
        case "padding":
            block.padding = parseBoxInsets(value)
        case "padding-top":
            if let v = parseNumericPoints(value) { block.padding.top = max(0, v) }
        case "padding-right":
            if let v = parseNumericPoints(value) { block.padding.right = max(0, v) }
        case "padding-bottom":
            if let v = parseNumericPoints(value) { block.padding.bottom = max(0, v) }
        case "padding-left":
            if let v = parseNumericPoints(value) { block.padding.left = max(0, v) }
        case "margin":
            block.margin = parseBoxInsets(value)
        case "margin-top":
            if let v = parseNumericPoints(value) { block.margin.top = v }
        case "margin-right":
            if let v = parseNumericPoints(value) { block.margin.right = v }
        case "margin-bottom":
            if let v = parseNumericPoints(value) { block.margin.bottom = v }
        case "margin-left":
            if let v = parseNumericPoints(value) { block.margin.left = v }
        case "width":
            if let v = parseNumericPoints(value), v > 0 { block.width = min(max(v, 10), 160) }
        case "min-width":
            if let v = parseNumericPoints(value), v > 0 { block.minWidth = min(max(v, 10), 160) }
        case "height":
            if let v = parseNumericPoints(value), v > 0 { block.height = min(max(v, 10), 120) }
        case "min-height":
            if let v = parseNumericPoints(value), v > 0 { block.minHeight = min(max(v, 10), 120) }
        case "text-offset-x":
            if let v = parseNumericPoints(value) { block.textOffsetX = min(max(v, -36), 36) }
        case "text-offset-y":
            if let v = parseNumericPoints(value) { block.textOffsetY = min(max(v, -36), 36) }
        case "transform":
            applyTransform(value, to: &block)
        case "box-shadow":
            block.shadow = parseShadow(value)
        case "content":
            block.contentOverride = parseQuotedString(value)
        default:
            break
        }
    }

    // MARK: - Value Parsers

    static func parseColor(_ raw: String) -> CSSColorToken? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        if lower == "transparent" || lower == "none" { return .clear }
        if lower.hasPrefix("var("), lower.hasSuffix(")") {
            let inner = String(s.dropFirst(4).dropLast(1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let varName = inner.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? inner
            return .variable(varName)
        }
        if lower == "currentcolor" { return .variable("--accent") }
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            var val: UInt64 = 0
            guard Scanner(string: hex).scanHexInt64(&val) else { return nil }
            switch hex.count {
            case 3:
                let r = CGFloat((val & 0xF00) >> 8) / 15.0
                let g = CGFloat((val & 0x0F0) >> 4) / 15.0
                let b = CGFloat(val & 0x00F) / 15.0
                return .rgba(r: r, g: g, b: b, a: 1)
            case 6:
                let r = CGFloat((val & 0xFF0000) >> 16) / 255.0
                let g = CGFloat((val & 0x00FF00) >> 8) / 255.0
                let b = CGFloat(val & 0x0000FF) / 255.0
                return .rgba(r: r, g: g, b: b, a: 1)
            case 8:
                let r = CGFloat((val & 0xFF000000) >> 24) / 255.0
                let g = CGFloat((val & 0x00FF0000) >> 16) / 255.0
                let b = CGFloat((val & 0x0000FF00) >> 8) / 255.0
                let a = CGFloat(val & 0x000000FF) / 255.0
                return .rgba(r: r, g: g, b: b, a: a)
            default:
                return nil
            }
        }
        if (lower.hasPrefix("rgba(") || lower.hasPrefix("rgb(")), lower.hasSuffix(")") {
            let start = lower.hasPrefix("rgba(") ? 5 : 4
            let body = String(s.dropFirst(start).dropLast(1))
            let parts = body.split(whereSeparator: { $0 == "," || $0 == "/" }).compactMap {
                Double($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if parts.count >= 3 {
                let a = parts.count >= 4 ? parts[3] : 1.0
                return .rgba(
                    r: CGFloat(min(max(parts[0] / 255.0, 0), 1)),
                    g: CGFloat(min(max(parts[1] / 255.0, 0), 1)),
                    b: CGFloat(min(max(parts[2] / 255.0, 0), 1)),
                    a: CGFloat(min(max(a, 0), 1))
                )
            }
        }
        switch lower {
        case "white": return .rgba(r: 1, g: 1, b: 1, a: 1)
        case "black": return .rgba(r: 0, g: 0, b: 0, a: 1)
        default: return nil
        }
    }

    private static func parseNumericPoints(_ raw: String) -> CGFloat? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stripped = s
            .replacingOccurrences(of: "px", with: "")
            .replacingOccurrences(of: "pt", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(stripped), v.isFinite else { return nil }
        return CGFloat(min(max(v, -2048), 2048))
    }

    private static func parseLength(_ raw: String) -> CSSLength? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix("%"), let v = Double(s.dropLast()), v.isFinite {
            return .percent(CGFloat(min(max(v, -1000), 1000)))
        }
        if let pts = parseNumericPoints(s) {
            return .points(pts)
        }
        return nil
    }

    private static func parseFontWeight(_ raw: String) -> UIFont.Weight? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "100", "200", "ultralight": return .ultraLight
        case "300", "light": return .light
        case "400", "normal", "regular": return .regular
        case "500", "medium": return .medium
        case "600", "semibold": return .semibold
        case "700", "bold": return .bold
        case "800", "heavy": return .heavy
        case "900", "black": return .black
        default: return nil
        }
    }

    private static func parseBoxInsets(_ raw: String) -> CSSEdgeInsets {
        let nums = raw.split(whereSeparator: \.isWhitespace).compactMap { parseNumericPoints(String($0)) }
        switch nums.count {
        case 1: return CSSEdgeInsets(top: nums[0], right: nums[0], bottom: nums[0], left: nums[0])
        case 2: return CSSEdgeInsets(top: nums[0], right: nums[1], bottom: nums[0], left: nums[1])
        case 3: return CSSEdgeInsets(top: nums[0], right: nums[1], bottom: nums[2], left: nums[1])
        case 4...: return CSSEdgeInsets(top: nums[0], right: nums[1], bottom: nums[2], left: nums[3])
        default: return .zero
        }
    }

    private static func parseBorderEdge(_ raw: String) -> CSSBorderEdge {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "none" || lower == "0" { return CSSBorderEdge(width: 0, style: .none, color: nil) }
        let tokens = tokenizeRespectingParens(raw)
        var edge = CSSBorderEdge(width: 1, style: .solid, color: nil)
        for tok in tokens {
            let t = tok.lowercased()
            if let st = CSSBorderLineStyle(rawValue: t) {
                edge.style = st
            } else if let w = parseNumericPoints(t) {
                edge.width = max(0, w)
            } else if let c = parseColor(tok) {
                edge.color = c
            }
        }
        return edge
    }

    private static func parseLinearGradient(_ raw: String) -> CSSGradient? {
        guard let startRange = raw.range(of: "linear-gradient(", options: .caseInsensitive),
              let endIdx = raw.lastIndex(of: ")") else { return nil }
        let inner = String(raw[startRange.upperBound..<endIdx])
        let parts = splitTopLevelCommas(inner)
        guard parts.count >= 2 else { return nil }

        var angle: CGFloat = 180
        var startIdx = 0
        let first = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if first.hasSuffix("deg"), let deg = Double(first.dropLast(3)) {
            angle = CGFloat(deg)
            startIdx = 1
        } else if first.hasPrefix("to ") {
            if first.contains("right") { angle = 90 }
            else if first.contains("left") { angle = 270 }
            else if first.contains("top") { angle = 0 }
            else { angle = 180 }
            startIdx = 1
        }

        let colors = parts[startIdx...].compactMap { part -> CSSColorToken? in
            let firstToken = tokenizeRespectingParens(part).first ?? part
            return parseColor(firstToken)
        }
        guard colors.count >= 2 else { return nil }
        return CSSGradient(angleDegrees: angle, stops: colors)
    }

    private static func parseShadow(_ raw: String) -> CSSShadow? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "none" { return nil }
        let tokens = tokenizeRespectingParens(raw)
        var nums: [CGFloat] = []
        var color: CSSColorToken?
        for tok in tokens {
            if let n = parseNumericPoints(tok) { nums.append(n) }
            else if let c = parseColor(tok) { color = c }
        }
        guard nums.count >= 2 else { return nil }
        return CSSShadow(
            offsetX: nums[0],
            offsetY: nums[1],
            blur: nums.count >= 3 ? max(0, nums[2]) : 4,
            color: color ?? .rgba(r: 0, g: 0, b: 0, a: 0.18)
        )
    }

    private static func parseBackgroundSize(_ raw: String) -> CSSBackgroundSize {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "cover": return .cover
        case "contain": return .contain
        case "auto": return .auto
        case "100% 100%", "stretch": return .stretch
        default:
            let parts = lower.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.count == 1 {
                return .explicit(width: parseLength(parts[0]), height: nil)
            } else if parts.count >= 2 {
                let w = parts[0] == "auto" ? nil : parseLength(parts[0])
                let h = parts[1] == "auto" ? nil : parseLength(parts[1])
                return .explicit(width: w, height: h)
            }
            return .stretch
        }
    }

    private static func parseBackgroundPosition(_ raw: String) -> CSSBackgroundPosition {
        let parts = raw.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var pos = CSSBackgroundPosition.center
        var numericAxisIndex = 0
        for p in parts {
            switch p {
            case "left":
                pos.horizontalFraction = 0
                pos.offsetX = nil
                numericAxisIndex = max(numericAxisIndex, 1)
            case "right":
                pos.horizontalFraction = 1
                pos.offsetX = nil
                numericAxisIndex = max(numericAxisIndex, 1)
            case "top":
                pos.verticalFraction = 0
                pos.offsetY = nil
            case "bottom":
                pos.verticalFraction = 1
                pos.offsetY = nil
            case "center":
                numericAxisIndex += 1
            default:
                if p.hasSuffix("%"), let pct = Double(p.dropLast()), pct.isFinite {
                    let frac = CGFloat(min(max(pct / 100.0, 0), 1))
                    if numericAxisIndex == 0 {
                        pos.horizontalFraction = frac
                        pos.offsetX = nil
                    } else {
                        pos.verticalFraction = frac
                        pos.offsetY = nil
                    }
                    numericAxisIndex += 1
                } else if let pts = parseNumericPoints(p) {
                    if numericAxisIndex == 0 {
                        pos.offsetX = pts
                    } else {
                        pos.offsetY = pts
                    }
                    numericAxisIndex += 1
                }
            }
        }
        return pos
    }

    private static func parseQuotedString(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased() == "none" { return "" }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    private static func tokenizeRespectingParens(_ raw: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        var depth = 0
        for c in raw {
            if c == "(" { depth += 1; cur.append(c) }
            else if c == ")" { depth = max(0, depth - 1); cur.append(c) }
            else if c.isWhitespace && depth == 0 {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
            } else {
                cur.append(c)
            }
        }
        if !cur.isEmpty { tokens.append(cur) }
        return tokens
    }

    private static func splitTopLevelCommas(_ raw: String) -> [String] {
        var parts: [String] = []
        var cur = ""
        var depth = 0
        for c in raw {
            if c == "(" { depth += 1; cur.append(c) }
            else if c == ")" { depth = max(0, depth - 1); cur.append(c) }
            else if c == "," && depth == 0 {
                parts.append(cur.trimmingCharacters(in: .whitespacesAndNewlines))
                cur = ""
            } else {
                cur.append(c)
            }
        }
        if !cur.isEmpty { parts.append(cur.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return parts
    }

    // MARK: - Legacy Fallback Translators (100% Backward Compatible)

    private static func defaultKickerBlock() -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.fontSize = .points(12)
        b.fontWeight = .medium
        b.opacity = 0.66
        b.margin.bottom = 4
        return b
    }

    private static func defaultGodTagBlock() -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.color = .variable("--accent")
        b.fontWeight = .semibold
        b.contentOverride = "神评"
        b.after.text = "｜"
        return b
    }

    private static func defaultGodTextBlock() -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.color = .variable("--ink-secondary")
        return b
    }

    private static func legacyKickerBlock(_ cfg: ChapterTitleThemeConfig) -> CSSStyleBlock {
        var b = defaultKickerBlock()
        b.textAlignment = cfg.alignment.nsTextAlignment
        if let hex = cfg.colorHex { b.color = parseColor(hex) }
        b.margin.top = CGFloat(cfg.topSpacing)
        return b
    }

    private static func baselineChapterTitleBlock(_ cfg: ChapterTitleThemeConfig) -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.textAlignment = cfg.alignment.nsTextAlignment
        b.fontWeight = cfg.isBold ? .semibold : .regular
        if let hex = cfg.colorHex { b.color = parseColor(hex) }
        if let fam = cfg.fontFamily { b.fontFamilyName = fam.rawValue }
        b.margin.top = CGFloat(cfg.topSpacing)
        b.margin.bottom = CGFloat(cfg.bottomSpacing)
        return b
    }

    private static func legacyChapterTitleBlock(_ cfg: ChapterTitleThemeConfig, isDark: Bool) -> CSSStyleBlock {
        var b = baselineChapterTitleBlock(cfg)
        switch cfg.decoration {
        case .none:
            break
        case .thinLine:
            b.borders.bottom = CSSBorderEdge(width: 1.2, style: .solid, color: .variable("--accent"))
            b.padding.bottom = 7
        case .doubleBookLine:
            b.borders.bottom = CSSBorderEdge(width: 1.2, style: .double, color: .variable("--accent"))
            b.padding.bottom = 7
        case .cinnabarStamp:
            b.before = CSSPseudoContent(text: "▍ ", color: .variable("--accent"))
        case .bannerTint:
            b.backgroundColor = isDark
                ? .rgba(r: 1, g: 1, b: 1, a: 0.08)
                : .rgba(r: 0, g: 0, b: 0, a: 0.05)
            b.borderRadius = 8
            b.padding = CSSEdgeInsets(top: 6, right: 10, bottom: 6, left: 10)
        case .diamondOrnament:
            b.backgroundSVGXML = ReaderCSSTemplates.diamondDividerSVG
            b.backgroundSize = .explicit(width: .points(130), height: .points(10))
            b.backgroundPosition = cfg.alignment == .center ? .bottomCenter : CSSBackgroundPosition(horizontalFraction: 0, verticalFraction: 1)
            b.padding.bottom = 14
        }
        return b
    }

    private static let transformTranslateRegex = try? NSRegularExpression(
        pattern: #"translate(?:x|y)?\s*\(([^)]+)\)"#,
        options: [.caseInsensitive]
    )
    private static let transformScaleRegex = try? NSRegularExpression(
        pattern: #"scale\s*\(\s*([0-9.]+)\s*\)"#,
        options: [.caseInsensitive]
    )

    private static func applyTransform(_ raw: String, to block: inout CSSStyleBlock) {
        let ns = raw as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let regex = Self.transformTranslateRegex {
            for match in regex.matches(in: raw, options: [], range: full) {
                let whole = ns.substring(with: match.range).lowercased()
                let args = ns.substring(with: match.range(at: 1))
                    .split(separator: ",")
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                if whole.hasPrefix("translatex") {
                    if let x = args.first.flatMap(parseNumericPoints) { block.textOffsetX = min(max(x, -36), 36) }
                } else if whole.hasPrefix("translatey") {
                    if let y = args.first.flatMap(parseNumericPoints) { block.textOffsetY = min(max(y, -36), 36) }
                } else {
                    if let x = args.first.flatMap(parseNumericPoints) { block.textOffsetX = min(max(x, -36), 36) }
                    if args.count >= 2, let y = parseNumericPoints(args[1]) { block.textOffsetY = min(max(y, -36), 36) }
                }
            }
        }
        if let regex = Self.transformScaleRegex,
           let match = regex.firstMatch(in: raw, options: [], range: full),
           let s = Double(ns.substring(with: match.range(at: 1))) {
            block.bubbleScale = CGFloat(min(max(s, 0.5), 2.5))
        }
    }

    private static func applyCommentBubbleGeometryOverrides(from cfg: CommentStyleThemeConfig, to block: inout CSSStyleBlock) {
        if abs(cfg.bubbleScale - 1.0) > 0.005 {
            block.bubbleScale = CGFloat(min(max(cfg.bubbleScale, 0.5), 2.5))
        }
        if cfg.bubbleWidth > 0.5 {
            block.width = CGFloat(min(max(cfg.bubbleWidth, 12), 120))
        }
        if cfg.bubbleHeight > 0.5 {
            block.height = CGFloat(min(max(cfg.bubbleHeight, 12), 96))
        }
        if cfg.bubbleTextSize > 0.5 {
            block.fontSize = .points(CGFloat(min(max(cfg.bubbleTextSize, 6), 36)))
            block.fontSizeEm = nil
        }
        if abs(cfg.bubbleTextOffsetX) > 0.05 {
            block.textOffsetX = CGFloat(min(max(cfg.bubbleTextOffsetX, -36), 36))
        }
        if abs(cfg.bubbleTextOffsetY) > 0.05 {
            block.textOffsetY = CGFloat(min(max(cfg.bubbleTextOffsetY, -36), 36))
        }
        if abs(cfg.bubbleBaselineOffset) > 0.05 {
            block.baselineOffset = (block.baselineOffset ?? 0) + CGFloat(min(max(cfg.bubbleBaselineOffset, -16), 16))
        }
    }

    private static func legacyCommentBubbleBlock(_ cfg: CommentStyleThemeConfig) -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.fontSizeEm = CGFloat(min(max(cfg.bubbleFontScale, 0.58), 0.92))
        b.opacity = CGFloat(min(max(cfg.bubbleOpacity, 0.35), 1.0))
        b.color = cfg.bubbleTextHex.flatMap(parseColor) ?? .variable("--accent")
        b.fontWeight = cfg.bubbleStyle == .stamp ? .bold : .semibold
        if cfg.bubbleShowIcon {
            b.before.text = "✦"
        }
        switch cfg.bubbleStyle {
        case .brackets:
            b.before.text = "〔" + (b.before.text ?? "")
            b.after.text = "〕"
            b.baselineOffset = 1.0
        case .capsule:
            b.backgroundColor = cfg.bubbleFillHex.flatMap(parseColor)
            b.borders = CSSBorders(
                top: CSSBorderEdge(width: 0.8, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                right: CSSBorderEdge(width: 0.8, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                bottom: CSSBorderEdge(width: 0.8, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                left: CSSBorderEdge(width: 0.8, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent"))
            )
            b.borderRadius = CGFloat(min(max(cfg.bubbleCornerRadius, 4), 12))
            b.padding = CSSEdgeInsets(top: 1.5, right: 6, bottom: 1.5, left: 6)
            b.baselineOffset = 1.0
        case .stamp:
            b.backgroundColor = cfg.bubbleFillHex.flatMap(parseColor)
            b.borders = CSSBorders(
                top: CSSBorderEdge(width: 1.1, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                right: CSSBorderEdge(width: 1.1, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                bottom: CSSBorderEdge(width: 1.1, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent")),
                left: CSSBorderEdge(width: 1.1, style: .solid, color: cfg.bubbleBorderHex.flatMap(parseColor) ?? .variable("--accent"))
            )
            b.borderRadius = CGFloat(min(cfg.bubbleCornerRadius, 4))
            b.padding = CSSEdgeInsets(top: 1.5, right: 5, bottom: 1.5, left: 5)
            b.baselineOffset = 1.0
        case .minimal:
            b.baselineOffset = 3.0
        }
        return b
    }

    private static func legacyGodCommentBlock(_ cfg: CommentStyleThemeConfig) -> CSSStyleBlock {
        var b = CSSStyleBlock()
        b.padding = CSSEdgeInsets(top: 5, right: 10, bottom: 5, left: 10)
        b.margin = CSSEdgeInsets(top: 3, right: 0, bottom: 6, left: 0)
        switch cfg.godCommentStyle {
        case .accentBar:
            b.borders.left = CSSBorderEdge(width: 2.8, style: .solid, color: .variable("--accent"))
            b.padding = CSSEdgeInsets(top: 3, right: 8, bottom: 3, left: 10)
        case .tintedCard:
            b.backgroundColor = .rgba(r: 0.5, g: 0.5, b: 0.5, a: 0.08)
            b.borderRadius = 8
        case .classicBox:
            b.backgroundColor = .rgba(r: 0.5, g: 0.5, b: 0.5, a: 0.04)
            let edge = CSSBorderEdge(width: 0.8, style: .solid, color: .variable("--accent"))
            b.borders = CSSBorders(top: edge, right: edge, bottom: edge, left: edge)
            b.borderRadius = 5
        }
        return b
    }

    private static func legacyGodTagBlock(_ cfg: CommentStyleThemeConfig) -> CSSStyleBlock {
        var b = defaultGodTagBlock()
        b.color = cfg.bubbleTextHex.flatMap(parseColor) ?? .variable("--accent")
        return b
    }

    private static func legacyGodTextBlock() -> CSSStyleBlock {
        defaultGodTextBlock()
    }
}

