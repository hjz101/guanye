import Foundation
import UniformTypeIdentifiers

/// Parses external `.styles` and `.css` files (including JSON-wrapped multi-rule style bundles
/// and raw CSS stylesheets) into ready-to-import library entries or scoped editor snippets.
enum ExternalStylesImporter {

    struct ParsedEntry: Identifiable, Sendable {
        let id: String
        let name: String
        let css: String
        let scope: ReaderCSSScope?
    }

    enum ImportError: LocalizedError {
        case unreadableFile
        case emptyContent

        var errorDescription: String? {
            switch self {
            case .unreadableFile:
                return "无法以 UTF-8 文本读取该样式文件"
            case .emptyContent:
                return "所选样式文件中未检测到可用的 CSS 规则"
            }
        }
    }

    /// Supported file types for both `.css` and `.styles` pickers.
    static var supportedStyleTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .sourceCode, .json, .data]
        if let stylesType = UTType(filenameExtension: "styles") {
            types.insert(stylesType, at: 0)
        }
        if let cssType = UTType(filenameExtension: "css") {
            types.insert(cssType, at: 0)
        }
        return types
    }

    /// Parses raw file bytes (either `.styles` JSON / `.styles` CSS / plain `.css`) into one or more entries.
    static func parse(data: Data, defaultName: String) throws -> [ParsedEntry] {
        guard let text = decodeText(from: data) else {
            throw ImportError.unreadableFile
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.emptyContent }

        let baseName = defaultName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "导入样式"
            : defaultName.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try JSON-wrapped .styles formats (object or array of style definitions)
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let json = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) {
            let jsonEntries = extractEntries(fromJSON: json, baseName: baseName)
            if !jsonEntries.isEmpty {
                return jsonEntries
            }
        }

        // 2. Fallback: raw CSS or multi-section `.styles` text
        let entries = splitRawStylesText(trimmed, baseName: baseName)
        guard !entries.isEmpty else { throw ImportError.emptyContent }
        return entries
    }

    /// Convenience helper for importing a single file URL directly into `ThemeAssetStore`.
    @MainActor
    static func importIntoLibrary(
        from url: URL,
        assetStore: ThemeAssetStore,
        preferredScope: ReaderCSSScope? = nil
    ) throws -> [ThemeLibraryAsset] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let baseName = url.deletingPathExtension().lastPathComponent
        let entries = try parse(data: data, defaultName: baseName)
        var saved: [ThemeLibraryAsset] = []
        for entry in entries {
            let asset = try assetStore.saveLibraryCSS(
                name: entry.name,
                rawCSS: entry.css,
                scope: entry.scope ?? preferredScope,
                groupName: entries.count > 1 ? baseName : nil
            )
            saved.append(asset)
        }
        return saved
    }

    /// Picks the best CSS string for a specific target scope when importing directly inside the Theme Editor.
    static func pickBestCSS(from entries: [ParsedEntry], for scope: ReaderCSSScope) -> String {
        if let exact = entries.first(where: { $0.scope == scope }) {
            return exact.css
        }
        if entries.count == 1, let only = entries.first {
            return only.css
        }
        return entries.map(\.css).joined(separator: "\n\n")
    }

    // MARK: - Private Parsing Helpers

    private static func decodeText(from data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        return String(data: data, encoding: String.Encoding(rawValue: gbEncoding))
    }

    private static func extractEntries(fromJSON json: Any, baseName: String) -> [ParsedEntry] {
        var results: [ParsedEntry] = []

        if let dict = json as? [String: Any] {
            let groupTitle = (dict["name"] as? String ?? dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = (groupTitle?.isEmpty == false) ? groupTitle! : baseName

            // Known keyed slots from popular reader `.styles` / `.qtheme` JSON exports
            let keyedSlots: [(keys: [String], suffix: String, scope: ReaderCSSScope?)] = [
                (["chapterTitleCSS", "chapterTitle", "titleCSS", "heading", "h1"], "章节标题", .chapterTitle),
                (["commentBubbleCSS", "commentBubble", "bubbleCSS", "bubble", "paragraphComment"], "段评气泡", .commentBubble),
                (["godCommentCSS", "godComment", "hotCommentCSS", "hotComment"], "神评卡片", .godComment),
                (["css", "style", "customCSS", "content"], "样式", nil)
            ]

            for slot in keyedSlots {
                for key in slot.keys {
                    if let css = dict[key] as? String {
                        let cleaned = css.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            let scope = slot.scope ?? inferScope(fromCSS: cleaned, nameHint: key)
                            results.append(ParsedEntry(
                                id: UUID().uuidString,
                                name: "\(prefix) · \(slot.suffix)",
                                css: cleaned,
                                scope: scope
                            ))
                            break
                        }
                    }
                }
            }

            // Nested `styles` / `rules` / `items` arrays
            for arrayKey in ["styles", "items", "rules", "presets"] {
                if let arr = dict[arrayKey] as? [[String: Any]] {
                    for (idx, item) in arr.enumerated() {
                        if let css = (item["css"] as? String ?? item["content"] as? String ?? item["style"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !css.isEmpty {
                            let itemName = (item["name"] as? String ?? item["title"] as? String)?
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            let finalName = (itemName?.isEmpty == false) ? itemName! : "\(prefix) #\(idx + 1)"
                            let scopeHint = (item["scope"] as? String ?? item["type"] as? String ?? "") + " " + finalName
                            results.append(ParsedEntry(
                                id: UUID().uuidString,
                                name: finalName,
                                css: css,
                                scope: inferScope(fromCSS: css, nameHint: scopeHint)
                            ))
                        }
                    }
                }
            }
        } else if let arr = json as? [[String: Any]] {
            for (idx, item) in arr.enumerated() {
                if let css = (item["css"] as? String ?? item["content"] as? String ?? item["style"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !css.isEmpty {
                    let itemName = (item["name"] as? String ?? item["title"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = (itemName?.isEmpty == false) ? itemName! : "\(baseName) #\(idx + 1)"
                    let scopeHint = (item["scope"] as? String ?? item["type"] as? String ?? "") + " " + finalName
                    results.append(ParsedEntry(
                        id: UUID().uuidString,
                        name: finalName,
                        css: css,
                        scope: inferScope(fromCSS: css, nameHint: scopeHint)
                    ))
                }
            }
        }

        return results
    }

    private static func splitRawStylesText(_ raw: String, baseName: String) -> [ParsedEntry] {
        // Detect if the CSS naturally spans multiple distinct scopes (e.g. chapterTitle + commentBubble + godComment)
        let lower = raw.lowercased()
        let hasChapter = lower.contains("h1") || lower.contains(".chapter") || lower.contains("chapter-title")
        let hasBubble = lower.contains(".comment-bubble") || lower.contains(".bubble") || lower.contains("paragraph-comment")
        let hasGod = lower.contains(".god-comment") || lower.contains(".hot-comment")

        let detectedCount = [hasChapter, hasBubble, hasGod].filter { $0 }.count
        if detectedCount <= 1 {
            let scope = inferScope(fromCSS: raw, nameHint: baseName)
            return [ParsedEntry(id: UUID().uuidString, name: baseName, css: raw, scope: scope)]
        }

        // Partition top-level rule blocks by inferred scope
        var buckets: [ReaderCSSScope: [String]] = [:]
        var generalBlocks: [String] = []
        let blocks = extractTopLevelBlocks(from: raw)
        for block in blocks {
            if let scope = inferScope(fromCSS: block, nameHint: "") {
                buckets[scope, default: []].append(block)
            } else {
                generalBlocks.append(block)
            }
        }

        var entries: [ParsedEntry] = []
        let orderedScopes: [(ReaderCSSScope, String)] = [
            (.chapterTitle, "章节标题"),
            (.commentBubble, "段评气泡"),
            (.godComment, "神评卡片")
        ]
        for (scope, label) in orderedScopes {
            if let parts = buckets[scope], !parts.isEmpty {
                entries.append(ParsedEntry(
                    id: UUID().uuidString,
                    name: "\(baseName) · \(label)",
                    css: parts.joined(separator: "\n\n"),
                    scope: scope
                ))
            }
        }
        if !generalBlocks.isEmpty {
            entries.append(ParsedEntry(
                id: UUID().uuidString,
                name: "\(baseName) · 通用",
                css: generalBlocks.joined(separator: "\n\n"),
                scope: nil
            ))
        }
        if entries.isEmpty {
            return [ParsedEntry(id: UUID().uuidString, name: baseName, css: raw, scope: inferScope(fromCSS: raw, nameHint: baseName))]
        }
        return entries
    }

    private static func extractTopLevelBlocks(from css: String) -> [String] {
        var blocks: [String] = []
        var current = ""
        var depth = 0
        var inString: Character? = nil
        var inComment = false
        let chars = Array(css)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            let next: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil
            current.append(ch)

            if inComment {
                if ch == "*" && next == "/" {
                    current.append("/")
                    inComment = false
                    i += 2
                    continue
                }
                i += 1
                continue
            }

            if let q = inString {
                if ch == "\\" && next != nil {
                    current.append(next!)
                    i += 2
                    continue
                }
                if ch == q { inString = nil }
                i += 1
                continue
            }

            if ch == "/" && next == "*" {
                current.append("*")
                inComment = true
                i += 2
                continue
            }
            if ch == "\"" || ch == "'" {
                inString = ch
                i += 1
                continue
            }

            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth = max(0, depth - 1)
                if depth == 0 {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { blocks.append(trimmed) }
                    current = ""
                }
            }
            i += 1
        }

        let leftover = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !leftover.isEmpty {
            blocks.append(leftover)
        }
        return blocks
    }

    static func inferScope(fromCSS css: String, nameHint: String) -> ReaderCSSScope? {
        let lowerCSS = css.lowercased()
        let lowerHint = nameHint.lowercased()

        if lowerCSS.contains(".god-comment") || lowerCSS.contains(".hot-comment")
            || lowerHint.contains("神评") || lowerHint.contains("god") || lowerHint.contains("hotcomment") {
            return .godComment
        }
        if lowerCSS.contains(".comment-bubble") || lowerCSS.contains("text-offset-")
            || lowerHint.contains("气泡") || lowerHint.contains("段评") || lowerHint.contains("bubble") {
            return .commentBubble
        }
        if lowerCSS.contains(".chapter-kicker") || lowerCSS.contains(".chapter-title")
            || lowerCSS.contains("h1") || lowerHint.contains("章") || lowerHint.contains("标题")
            || lowerHint.contains("chapter") || lowerHint.contains("title") {
            return .chapterTitle
        }
        return nil
    }
}
