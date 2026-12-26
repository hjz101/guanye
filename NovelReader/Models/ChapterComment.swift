import Foundation
import SwiftData
import SwiftSoup
import WebKit

enum CommentAnchorKind: String, Codable, Sendable {
    case paragraph
    case godComment
    case chapter
}

struct ChapterCommentItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let author: String
    let content: String
    let likes: Int
    let isGodComment: Bool
    let createdAt: String

    init(
        id: String = UUID().uuidString,
        author: String,
        content: String,
        likes: Int = 0,
        isGodComment: Bool = false,
        createdAt: String = "刚刚"
    ) {
        self.id = id
        self.author = author
        self.content = content
        self.likes = likes
        self.isGodComment = isGodComment
        self.createdAt = createdAt
    }
}

struct CommentAnchor: Identifiable, Codable, Hashable, Sendable {
    let id: String
    /// 0-based paragraph index inside cleaned chapter text (`-1` for chapter-level 本章说).
    let paragraphIndex: Int
    let kind: CommentAnchorKind
    let count: Int
    /// Excerpt of the paragraph or the God Comment text itself.
    let previewText: String
    /// Live remote URL for Legado 3.0 comment pages (番茄/七猫/书旗/起点 etc.).
    let remoteURL: String?
    let title: String
    let nativeComments: [ChapterCommentItem]

    init(
        id: String = UUID().uuidString,
        paragraphIndex: Int,
        kind: CommentAnchorKind,
        count: Int,
        previewText: String = "",
        remoteURL: String? = nil,
        title: String = "段评",
        nativeComments: [ChapterCommentItem] = []
    ) {
        self.id = id
        self.paragraphIndex = paragraphIndex
        self.kind = kind
        self.count = count
        self.previewText = previewText
        self.remoteURL = remoteURL
        self.title = title
        self.nativeComments = nativeComments
    }
}

struct ChapterCommentsBundle: Codable, Hashable, Sendable {
    var anchors: [CommentAnchor]

    static let empty = ChapterCommentsBundle(anchors: [])

    var paragraphAnchorsByIndex: [Int: CommentAnchor] {
        var map: [Int: CommentAnchor] = [:]
        for a in anchors where a.kind == .paragraph {
            map[a.paragraphIndex] = a
        }
        return map
    }

    var godCommentsByParagraphIndex: [Int: [CommentAnchor]] {
        var map: [Int: [CommentAnchor]] = [:]
        for a in anchors where a.kind == .godComment {
            map[a.paragraphIndex, default: []].append(a)
        }
        return map
    }

    var chapterAnchor: CommentAnchor? {
        anchors.first { $0.kind == .chapter }
    }

    func anchor(withID id: String) -> CommentAnchor? {
        anchors.first { $0.id == id }
    }

    /// Selects up to `limit` deduplicated top chapter comments ("本章说") for the chapter-end glass bar:
    /// uses ONLY real chapter comments (`chapterAnchor.nativeComments`) and local chapter notes —
    /// never falls back to inline paragraph god-comments (`godAnchors`) so 本章说 and 神评 stay strictly distinct.
    func hotCommentPreviews(limit: Int, localNotes: [String] = []) -> [ChapterHotCommentPreview] {
        guard limit > 0 else { return [] }
        var result: [ChapterHotCommentPreview] = []
        var seen = Set<String>()

        func appendIfUnique(_ item: ChapterHotCommentPreview) {
            guard result.count < limit else { return }
            let clean = item.content.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            let key = String(clean.prefix(36)).lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(ChapterHotCommentPreview(
                id: item.id,
                author: item.author.trimmingCharacters(in: .whitespacesAndNewlines),
                content: clean,
                likes: max(0, item.likes),
                isGodComment: item.isGodComment
            ))
        }

        if let chapterNative = chapterAnchor?.nativeComments, !chapterNative.isEmpty {
            let sorted = chapterNative.sorted { lhs, rhs in
                if lhs.likes != rhs.likes { return lhs.likes > rhs.likes }
                return lhs.isGodComment && !rhs.isGodComment
            }
            for item in sorted {
                appendIfUnique(ChapterHotCommentPreview(
                    id: item.id,
                    author: item.author,
                    content: item.content,
                    likes: item.likes,
                    isGodComment: item.isGodComment
                ))
            }
        }

        for (idx, note) in localNotes.enumerated() {
            appendIfUnique(ChapterHotCommentPreview(
                id: "note-\(idx)",
                author: "我的批注",
                content: note,
                likes: 0,
                isGodComment: false
            ))
        }

        return result
    }

    /// Returns a new bundle with fetched remote chapter comments attached to `chapterAnchor`.
    func withInjectedChapterComments(_ items: [ChapterCommentItem]) -> ChapterCommentsBundle {
        guard !items.isEmpty,
              let idx = anchors.firstIndex(where: { $0.kind == .chapter }) else {
            return self
        }
        var updated = anchors
        let old = updated[idx]
        updated[idx] = CommentAnchor(
            id: old.id,
            paragraphIndex: old.paragraphIndex,
            kind: .chapter,
            count: max(old.count, items.count),
            previewText: old.previewText,
            remoteURL: old.remoteURL,
            title: old.title,
            nativeComments: items
        )
        return ChapterCommentsBundle(anchors: updated)
    }

    /// Returns a new bundle with truncated god-comment preview texts replaced by their full fetched content.
    func withExpandedGodComments(_ expandedByAnchorID: [String: String]) -> ChapterCommentsBundle {
        guard !expandedByAnchorID.isEmpty else { return self }
        var changed = false
        let updated = anchors.map { anchor -> CommentAnchor in
            guard anchor.kind == .godComment,
                  let fullText = expandedByAnchorID[anchor.id],
                  !fullText.isEmpty,
                  fullText != anchor.previewText else {
                return anchor
            }
            changed = true
            return CommentAnchor(
                id: anchor.id,
                paragraphIndex: anchor.paragraphIndex,
                kind: .godComment,
                count: anchor.count,
                previewText: fullText,
                remoteURL: anchor.remoteURL,
                title: anchor.title,
                nativeComments: anchor.nativeComments
            )
        }
        return changed ? ChapterCommentsBundle(anchors: updated) : self
    }

    /// Merges prefetched hot paragraph comments into inline `.godComment` anchors up to `maxPerParagraph` per paragraph,
    /// upgrading truncated existing god comments in place and deduplicating overlapping previews.
    func withAppendedGodComments(
        _ extraByParagraph: [Int: [ChapterCommentItem]],
        maxPerParagraph: Int
    ) -> ChapterCommentsBundle {
        let cap = max(1, maxPerParagraph)
        guard !extraByParagraph.isEmpty else { return self }

        var updated = anchors
        var changed = false
        let paraURLMap = paragraphAnchorsByIndex.mapValues(\.remoteURL)

        func normalizedStem(_ text: String) -> String {
            text.replacingOccurrences(of: "...", with: "")
                .replacingOccurrences(of: "…", with: "")
                .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }

        for (paraIndex, rawItems) in extraByParagraph.sorted(by: { $0.key < $1.key }) {
            let sortedItems = rawItems.sorted { lhs, rhs in
                if lhs.isGodComment != rhs.isGodComment { return lhs.isGodComment && !rhs.isGodComment }
                return lhs.likes > rhs.likes
            }
            guard !sortedItems.isEmpty else { continue }

            var existingIndices: [Int] = []
            var seenStems: [String] = []
            for idx in updated.indices where updated[idx].kind == .godComment && updated[idx].paragraphIndex == paraIndex {
                existingIndices.append(idx)
                seenStems.append(normalizedStem(updated[idx].previewText))
            }

            // First, upgrade any truncated existing god comment whose stem matches a full fetched item.
            for idx in existingIndices {
                let existing = updated[idx]
                let stem = normalizedStem(existing.previewText)
                guard !stem.isEmpty else { continue }
                let matchPrefix = String(stem.prefix(min(10, stem.count)))
                if let fullMatch = sortedItems.first(where: { item in
                    let candStem = normalizedStem(item.content)
                    return !matchPrefix.isEmpty
                        && candStem.contains(matchPrefix)
                        && item.content.count > existing.previewText.count
                }) {
                    updated[idx] = CommentAnchor(
                        id: existing.id,
                        paragraphIndex: existing.paragraphIndex,
                        kind: .godComment,
                        count: max(existing.count, fullMatch.likes),
                        previewText: fullMatch.content,
                        remoteURL: existing.remoteURL ?? paraURLMap[paraIndex] ?? nil,
                        title: existing.title,
                        nativeComments: existing.nativeComments
                    )
                    seenStems.append(normalizedStem(fullMatch.content))
                    changed = true
                }
            }

            var currentCount = existingIndices.count
            guard currentCount < cap else { continue }

            let fallbackURL: String? = existingIndices.compactMap { updated[$0].remoteURL }.first
                ?? (paraURLMap[paraIndex] ?? nil)

            var appendedOffset = 0
            for item in sortedItems {
                guard currentCount < cap else { break }
                let cleanContent = item.content
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanContent.isEmpty, !RemoteChapterCommentFetcher.isUINoiseText(cleanContent) else { continue }

                let candStem = normalizedStem(cleanContent)
                let candPrefix = String(candStem.prefix(min(14, candStem.count)))
                let isDup = seenStems.contains { existingStem in
                    guard !existingStem.isEmpty && !candPrefix.isEmpty else { return false }
                    let existingPrefix = String(existingStem.prefix(min(14, existingStem.count)))
                    return existingStem.contains(candPrefix) || candStem.contains(existingPrefix)
                }
                guard !isDup else { continue }

                seenStems.append(candStem)
                updated.append(CommentAnchor(
                    id: "god-extra-\(paraIndex)-\(appendedOffset)-\(candPrefix.hashValue)",
                    paragraphIndex: paraIndex,
                    kind: .godComment,
                    count: max(1, item.likes),
                    previewText: cleanContent,
                    remoteURL: fallbackURL,
                    title: "神评"
                ))
                appendedOffset += 1
                currentCount += 1
                changed = true
            }
        }

        return changed ? ChapterCommentsBundle(anchors: updated) : self
    }
}

struct ChapterHotCommentPreview: Identifiable, Hashable, Sendable {
    let id: String
    let author: String
    let content: String
    let likes: Int
    let isGodComment: Bool
}

struct ParsedStructuredChapter: Sendable {
    let plainText: String
    let comments: ChapterCommentsBundle
}

/// 4 curated Bookcraft highlight ink colors for paragraph underlining & excerpt cards.
enum HighlightInkColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case cinnabar = "#B83D2B"
    case amber = "#C68A2E"
    case celadon = "#2F7A5F"
    case indigo = "#365C7D"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cinnabar: return "朱砂"
        case .amber: return "琥珀"
        case .celadon: return "青瓷"
        case .indigo: return "松烟"
        }
    }

    var hex: String { rawValue }
}

/// Persists user's own local paragraph highlights, notes & chapter reviews for any book (local TXT/EPUB or online).
@Model
final class LocalReaderNote {
    #Index<LocalReaderNote>([\.bookID], [\.createdAt])

    @Attribute(.unique) var id: UUID
    var bookID: UUID
    var chapterIndex: Int
    /// `-1` means chapter review (章评); `>= 0` means paragraph note / highlight (段评/划线).
    var paragraphIndex: Int
    var paragraphExcerpt: String
    var content: String
    /// Non-empty hex string (e.g. `#B83D2B`) when this note carries a visible highlight underline.
    var highlightColorHex: String = ""
    var bookTitle: String = ""
    var chapterTitle: String = ""
    var createdAt: Date

    var highlightColor: HighlightInkColor? {
        HighlightInkColor(rawValue: highlightColorHex)
    }

    init(
        id: UUID = UUID(),
        bookID: UUID,
        chapterIndex: Int,
        paragraphIndex: Int,
        paragraphExcerpt: String = "",
        content: String,
        highlightColorHex: String = "",
        bookTitle: String = "",
        chapterTitle: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.paragraphIndex = paragraphIndex
        self.paragraphExcerpt = paragraphExcerpt
        self.content = content
        self.highlightColorHex = highlightColorHex
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.createdAt = createdAt
    }
}

/// Parses advanced Legado 3.0 chapter HTML/markup into clean paragraphs + structured
/// Paragraph Comments (段评), God Comment cards (神评/热评), and Chapter Comments (章评/本章说/本章讨论).
enum ChapterCommentParser {
    static func parse(_ raw: String, sourceBaseURL: String? = nil, sessionToken: String? = nil) -> ParsedStructuredChapter {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("<") && trimmed.contains(">") else {
            return ParsedStructuredChapter(plainText: trimmed, comments: .empty)
        }

        let hasKnownMarkup = trimmed.range(
            of: #"<(?:div|p|br|img|comment|note|span|script|style)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
        guard hasKnownMarkup else {
            return ParsedStructuredChapter(plainText: trimmed, comments: .empty)
        }

        var paragraphs: [String] = []
        var anchors: [CommentAnchor] = []

        // Preserve raw `<img ...>` tags losslessly before SwiftSoup parsing because Legado 3.0
        // sources embed unescaped JSON quotes inside `<img src="data:...,{\"js\":\"...\"}">`.
        let protectedHTML = protectRawImageTags(in: trimmed)

        // Parse top-level blocks cleanly using SwiftSoup while preserving order of paragraphs & god/chapter cards
        guard let doc = try? SwiftSoup.parseBodyFragment(protectedHTML), let body = doc.body() else {
            return ParsedStructuredChapter(plainText: LegadoProvider.sanitizeChapterProse(trimmed), comments: .empty)
        }
        _ = try? body.select("script, style").remove()

        func handleImageCard(_ img: Element, attachedParagraph: Int? = nil) {
            let src: String
            if let b64 = try? img.attr("data-raw-b64"), !b64.isEmpty,
               let data = Data(base64Encoded: b64),
               let decoded = String(data: data, encoding: .utf8) {
                src = decoded
            } else if let direct = try? img.attr("src"), !direct.isEmpty {
                src = direct
            } else {
                return
            }

            // Skip VIP buy-chapter button cards so they aren't mistaken for god comments
            if src.contains("buyChapter(") {
                return
            }

            let svgTexts = extractSVGTexts(fromImgSrc: src)

            // 1. Chapter comment card (`showFanqieComment`, `showQdChapter`, `showChapter`, `本章说`, `本章讨论`, `type":"chapter"`, `qtbzs`)
            let isChapterCard = src.contains("showFanqieComment")
                || src.contains("showQdChapter")
                || src.contains("showChapter(")
                || src.contains("\"type\":\"chapter\"")
                || src.contains("本章说")
                || src.contains("本章讨论")
                || src.contains("qtbzs")
                || svgTexts.contains(where: { $0.contains("本章说") || $0.contains("本章讨论") || $0.contains("章评") })

            if isChapterCard {
                let targetURL = extractFirstHTTPURL(in: src) ?? synthesizeQidianChapterURL(from: src, baseURL: sourceBaseURL)
                let count = extractChapterCommentCount(fromSVGTexts: svgTexts)
                let title = extractSecondQuotedArg(in: src) ?? "本章说"
                if targetURL != nil || count > 0 {
                    anchors.append(CommentAnchor(
                        id: "chapter-main",
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: max(0, count),
                        previewText: "查看本章说与读者热评",
                        remoteURL: targetURL,
                        title: title.isEmpty ? "本章说" : title
                    ))
                }
                return
            }

            let targetParagraph = attachedParagraph ?? max(0, paragraphs.count - 1)

            // 2. Android-style inline SVG paragraph comment bubble (`"style":"TEXT"` / `"style":"text"` / `showPara(...)`, e.g. `showQdCmt`/`showFqCmt`/`showPara`)
            let lowerSrc = src.lowercased()
            if lowerSrc.contains("\"style\":\"text\"")
                || lowerSrc.contains("style\":\"text\"")
                || src.contains("showPara(") {
                let count = svgTexts.compactMap { Int($0.filter(\.isNumber)) }.first ?? 0
                let targetURL = extractFirstHTTPURL(in: src)
                    ?? synthesizeQidianParaURL(from: src, baseURL: sourceBaseURL)
                    ?? synthesizeCloudParaURL(from: src, baseURL: sourceBaseURL, sessionToken: sessionToken)
                if count > 0 || targetURL != nil {
                    let excerpt = paragraphs.indices.contains(targetParagraph) ? String(paragraphs[targetParagraph].prefix(60)) : ""
                    anchors.append(CommentAnchor(
                        id: "para-\(targetParagraph)",
                        paragraphIndex: targetParagraph,
                        kind: .paragraph,
                        count: max(1, count),
                        previewText: excerpt,
                        remoteURL: targetURL,
                        title: "段评"
                    ))
                }
                return
            }

            // 3. God comment card (`神评论` / `热评` base64 SVG, `showCmt`, `showQdCmt`, `shuqi_god_card_svg`)
            if src.contains("showCmt")
                || src.contains("showQdCmt")
                || src.contains("showFqCmt")
                || src.contains("showQmCmt")
                || src.contains("\"type\":\"god\"")
                || src.contains("shuqi_god_card_svg")
                || src.contains("data:image/svg+xml;base64,") {
                let godText = extractGodCommentText(fromImgSrc: src, predecodedSVGTexts: svgTexts)
                let targetURL = extractFirstHTTPURL(in: src)
                    ?? synthesizeQidianParaURL(from: src, baseURL: sourceBaseURL)
                    ?? synthesizeCloudParaURL(from: src, baseURL: sourceBaseURL, sessionToken: sessionToken)
                if !godText.isEmpty || targetURL != nil {
                    anchors.append(CommentAnchor(
                        id: "god-\(targetParagraph)-\(anchors.count)",
                        paragraphIndex: targetParagraph,
                        kind: .godComment,
                        count: 1,
                        previewText: godText.isEmpty ? "精选神评" : godText,
                        remoteURL: targetURL,
                        title: "神评"
                    ))
                }
            }
        }

        func handleTextBlock(_ element: Element) {
            // 1. Collect and detach nested <img> cards BEFORE extracting paragraph text,
            //    then process them AFTER appending this block's paragraphs so they attach to THIS paragraph!
            let nestedImgs: [Element] = (try? element.select("img").array()) ?? []
            for img in nestedImgs {
                _ = try? img.remove()
            }

            // 2. Inspect `<comment count="12" onPress="..." / onClick="...">`
            var paraCount: Int?
            var paraURL: String?
            var paraTitle = "段评"
            if let commentEl = try? element.select("comment").first() {
                let countStr = (try? commentEl.attr("count")) ?? ""
                paraCount = Int(countStr.filter(\.isNumber)) ?? (countStr.isEmpty ? nil : 1)
                let handlerAttr: String = {
                    for attrName in ["onPress", "onClick", "onclick", "ident"] {
                        if let val = try? commentEl.attr(attrName), !val.isEmpty {
                            return val
                        }
                    }
                    return ""
                }()
                paraURL = extractFirstHTTPURL(in: handlerAttr)
                if let extractedTitle = extractSecondQuotedArg(in: handlerAttr), !extractedTitle.isEmpty {
                    paraTitle = extractedTitle
                }
                _ = try? commentEl.remove()
            }

            let rawText = (try? LegadoRuleEngine.extractStructuredPlainText(from: element, removingSelectors: "script, style")) ?? ((try? element.text()) ?? "")
            let lines = rawText
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var lastParagraphIdx: Int?
            for line in lines {
                let idx = paragraphs.count
                paragraphs.append(line)
                lastParagraphIdx = idx
                if let count = paraCount, count > 0, line == lines.last {
                    anchors.append(CommentAnchor(
                        id: "para-\(idx)",
                        paragraphIndex: idx,
                        kind: .paragraph,
                        count: count,
                        previewText: String(line.prefix(60)),
                        remoteURL: paraURL,
                        title: paraTitle
                    ))
                }
            }

            // 3. Now attach any nested <img> cards (e.g. Qidian iOS `<div rs-native>正文<comment .../>\n<img .../></div>`)
            //    to the exact paragraph just appended above!
            for img in nestedImgs {
                handleImageCard(img, attachedParagraph: lastParagraphIdx)
            }
        }

        // Walk child nodes in document order so interleaved text, `<div rs-native>`, `<p>`, and `<img>` stay aligned
        for node in body.getChildNodes() {
            if let el = node as? Element {
                let tag = el.tagName().lowercased()
                if tag == "img" {
                    handleImageCard(el)
                } else if tag == "div" || tag == "p" || tag == "li" || tag == "blockquote" || tag.hasPrefix("h") {
                    handleTextBlock(el)
                } else {
                    handleTextBlock(el)
                }
            } else if let textNode = node as? TextNode {
                let lines = textNode.getWholeText()
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                paragraphs.append(contentsOf: lines)
            }
        }

        let plain = paragraphs.isEmpty
            ? LegadoProvider.sanitizeChapterProse(trimmed)
            : paragraphs.joined(separator: "\n")

        return ParsedStructuredChapter(
            plainText: plain,
            comments: ChapterCommentsBundle(anchors: anchors)
        )
    }

    private static let rawImgTagRegex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive])
    private static let secondQuotedArgRegex = try? NSRegularExpression(pattern: #"\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]\s*\)"#)
    private static let qidianParaURLRegex = try? NSRegularExpression(pattern: #"showQdCmt\s*\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]"#)
    private static let qidianChapterURLRegex = try? NSRegularExpression(pattern: #"showQdChapter\s*\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]"#)
    private static let cloudShowCmtRegex = try? NSRegularExpression(pattern: #"showCmt\s*\(\s*['"]([^'"]*)['"]\s*,\s*['"]([^'"]*)['"]\s*,\s*['"]?([^'",)]*)['"]?(?:\s*,\s*['"]?([^'",)]*)['"]?)?(?:\s*,\s*['"]([^'"]*)['"])?"#)

    private static func protectRawImageTags(in html: String) -> String {
        guard let regex = Self.rawImgTagRegex else {
            return html
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return html }

        var result = html as NSString
        for match in matches.reversed() {
            let tag = result.substring(with: match.range)
            let b64 = Data(tag.utf8).base64EncodedString()
            result = result.replacingCharacters(in: match.range, with: "<img data-raw-b64=\"\(b64)\">") as NSString
        }
        return result as String
    }

    private static func extractFirstHTTPURL(in text: String) -> String? {
        let unescaped = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\\/", with: "/")
        let pattern = #"https?://[^\s'"\\,)}>]+"#
        guard let range = unescaped.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(unescaped[range])
    }

    private static func extractSecondQuotedArg(in text: String) -> String? {
        guard let regex = Self.secondQuotedArgRegex,
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges >= 3 else {
            return nil
        }
        return (text as NSString).substring(with: match.range(at: 2))
    }

    private static func extractSVGTexts(fromImgSrc src: String) -> [String] {
        guard let b64Start = src.range(of: "data:image/svg+xml;base64,") else { return [] }
        let tail = String(src[b64Start.upperBound...])
        let b64 = tail.components(separatedBy: CharacterSet(charactersIn: ",\"'>")).first ?? ""
        guard let svgData = Data(base64Encoded: b64),
              let svgStr = String(data: svgData, encoding: .utf8),
              let svgDoc = try? SwiftSoup.parse(svgStr),
              let textEls = try? svgDoc.select("text") else {
            return []
        }
        return textEls.array().compactMap { try? $0.text().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func extractChapterCommentCount(fromSVGTexts texts: [String]) -> Int {
        for t in texts {
            if t.contains("条评论") || t.contains("条热评") {
                let digits = t.filter(\.isNumber)
                if let n = Int(digits), n > 0 { return n }
            }
        }
        return 0
    }

    private static func synthesizeQidianParaURL(from src: String, baseURL: String?) -> String? {
        guard let baseURL, !baseURL.isEmpty else { return nil }
        let cleanBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let regex = Self.qidianParaURLRegex,
              let match = regex.firstMatch(in: src, range: NSRange(location: 0, length: (src as NSString).length)),
              match.numberOfRanges >= 4 else {
            return nil
        }
        let ns = src as NSString
        let bid = ns.substring(with: match.range(at: 1))
        let cid = ns.substring(with: match.range(at: 2))
        let para = ns.substring(with: match.range(at: 3))
        return "\(cleanBase)/reviews?bookId=\(bid)&chapterId=\(cid)&paragraphId=\(para)"
    }

    private static func synthesizeQidianChapterURL(from src: String, baseURL: String?) -> String? {
        guard let baseURL, !baseURL.isEmpty else { return nil }
        let cleanBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let regex = Self.qidianChapterURLRegex,
              let match = regex.firstMatch(in: src, range: NSRange(location: 0, length: (src as NSString).length)),
              match.numberOfRanges >= 3 else {
            return nil
        }
        let ns = src as NSString
        let bid = ns.substring(with: match.range(at: 1))
        let cid = ns.substring(with: match.range(at: 2))
        return "\(cleanBase)/reviews?bookId=\(bid)&chapterId=\(cid)"
    }

    private static func synthesizeCloudParaURL(from src: String, baseURL: String?, sessionToken: String?) -> String? {
        guard let baseURL,
              baseURL.lowercased().hasPrefix("http://") || baseURL.lowercased().hasPrefix("https://") else {
            return nil
        }
        let cleanBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let regex = Self.cloudShowCmtRegex,
              let match = regex.firstMatch(in: src, range: NSRange(location: 0, length: (src as NSString).length)),
              match.numberOfRanges >= 4 else {
            return nil
        }
        let ns = src as NSString
        let bid = ns.substring(with: match.range(at: 1))
        let cid = ns.substring(with: match.range(at: 2))
        let para = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty, !cid.isEmpty else { return nil }
        let rawSource: String = {
            if match.numberOfRanges >= 6, match.range(at: 5).location != NSNotFound {
                return ns.substring(with: match.range(at: 5))
            }
            return ""
        }()
        let encodedSource = rawSource.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? rawSource
        let encodedSession = (sessionToken ?? "").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return "\(cleanBase)/comment?tab=paras&book_id=\(bid)&item_id=\(cid)&para=\(para)&source=\(encodedSource)&session=\(encodedSession)"
    }

    private static func extractGodCommentText(fromImgSrc src: String, predecodedSVGTexts: [String]? = nil) -> String {
        // Case 1: `shuqi_god_card_svg?text=<encoded>&v=4`
        if let range = src.range(of: "text=") {
            let tail = String(src[range.upperBound...])
            let rawParam = tail.components(separatedBy: CharacterSet(charactersIn: "&,\"'>")).first ?? ""
            if let decoded = rawParam.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines),
               !decoded.isEmpty {
                return decoded
            }
        }

        // Case 2: `data:image/svg+xml;base64,<b64>,{meta}`
        let texts = (predecodedSVGTexts ?? extractSVGTexts(fromImgSrc: src))
            .filter { !$0.isEmpty && $0 != "神评论" && $0 != "神评" && $0 != "热评" }
        if !texts.isEmpty {
            return texts.joined(separator: " ")
        }
        return ""
    }
}

// MARK: - Background Remote 本章说 Preview Fetcher & Parser

/// Lightweight cached fetcher that resolves real chapter comments ("本章说") from a Legado
/// `chapterAnchor.remoteURL` (JSON API or mobile HTML review page) so the chapter-end glass bar
/// displays real chapter comments inline without requiring the user to tap into the WebView first.
enum RemoteChapterCommentFetcher {
    private final class CachedCommentBox: NSObject {
        let items: [ChapterCommentItem]
        init(_ items: [ChapterCommentItem]) { self.items = items }
    }

    private nonisolated(unsafe) static let cache: NSCache<NSString, CachedCommentBox> = {
        let c = NSCache<NSString, CachedCommentBox>()
        c.countLimit = 64
        return c
    }()

    static func cachedComments(for urlString: String) -> [ChapterCommentItem]? {
        cache.object(forKey: urlString as NSString)?.items
    }

    static func storeCachedComments(_ items: [ChapterCommentItem], for urlString: String) {
        guard !items.isEmpty else { return }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        cache.setObject(CachedCommentBox(items), forKey: trimmed as NSString)
    }

    static func fetchChapterComments(
        urlString: String,
        sourceKey: String?,
        limit: Int = 8
    ) async -> [ChapterCommentItem] {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") else {
            return []
        }
        if let hit = cachedComments(for: trimmed), !hit.isEmpty {
            return Array(hit.prefix(limit))
        }
        guard let url = URL(string: trimmed) else { return [] }

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let cookieHeader = LegadoRuntimeStore.shared.getCookie(for: trimmed, sourceKey: sourceKey)
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        var looksLikeJSSPA = false
        do {
            let (data, response) = try await LegadoNetwork.session.data(for: request)
            guard !Task.isCancelled else { return [] }
            if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
                return []
            }
            let payload = String(data: data, encoding: .utf8)
                ?? String(decoding: data, as: UTF8.self)
            let parsed = parseComments(from: payload, limit: max(limit, 8))
            if !parsed.isEmpty {
                storeCachedComments(parsed, for: trimmed)
                return Array(parsed.prefix(limit))
            }
            let lower = payload.lowercased()
            looksLikeJSSPA = lower.contains("<script") && (lower.contains("<html") || lower.contains("<div"))
        } catch {
            return []
        }

        // Fallback for JS-rendered SPA comment pages (e.g. Qidian/Fanqie/Legado cloud `/reviews` & `/comment`).
        if looksLikeJSSPA, !Task.isCancelled {
            let webItems = await HeadlessCommentWebExtractor.extractComments(
                urlString: trimmed,
                sourceKey: sourceKey,
                limit: max(limit, 8)
            )
            if !webItems.isEmpty {
                storeCachedComments(webItems, for: trimmed)
                return Array(webItems.prefix(limit))
            }
        }
        return []
    }

    /// Parses real chapter comments from either JSON API responses or mobile HTML review pages.
    static func parseComments(from payload: String, limit: Int = 8) -> [ChapterCommentItem] {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        // 1. Direct JSON payload
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let fromJSON = extractCommentsFromJSON(trimmed, limit: limit)
            if !fromJSON.isEmpty { return fromJSON }
        }

        // 2. Embedded JSON inside HTML `<script>` (e.g. `__INITIAL_STATE__`, `reviewList`, `commentList`)
        if trimmed.contains("<") {
            let embedded = extractCommentsFromEmbeddedScripts(trimmed, limit: limit)
            if !embedded.isEmpty { return embedded }

            // 3. Structured HTML comment DOM nodes via SwiftSoup
            let fromHTML = extractCommentsFromHTML(trimmed, limit: limit)
            if !fromHTML.isEmpty { return fromHTML }
        }

        return []
    }

    private static func extractCommentsFromJSON(_ jsonText: String, limit: Int) -> [ChapterCommentItem] {
        guard let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        var collected: [ChapterCommentItem] = []
        var seen = Set<String>()
        collectJSONComments(from: root, into: &collected, seen: &seen, limit: limit, depth: 0)
        return collected
    }

    private static func collectJSONComments(
        from node: Any,
        into result: inout [ChapterCommentItem],
        seen: inout Set<String>,
        limit: Int,
        depth: Int
    ) {
        guard result.count < limit, depth < 7 else { return }

        if let array = node as? [Any] {
            for item in array {
                if result.count >= limit { break }
                collectJSONComments(from: item, into: &result, seen: &seen, limit: limit, depth: depth + 1)
            }
            return
        }

        guard let dict = node as? [String: Any] else { return }

        let contentKeys = ["content", "comment", "reviewContent", "commentContent", "text", "body", "msg", "message"]
        if let rawContent = contentKeys.compactMap({ dict[$0] as? String })
            .map({ stripHTMLTags($0).trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { $0.count >= 2 && $0.count <= 400 && !isUINoiseText($0) }) {
            let key = String(rawContent.prefix(40)).lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                let author = extractAuthor(from: dict)
                let likes = extractLikes(from: dict)
                let created = (dict["createTime"] as? String)
                    ?? (dict["createdAt"] as? String)
                    ?? (dict["time"] as? String)
                    ?? ""
                let isGod = (dict["isGod"] as? Bool)
                    ?? (dict["isHot"] as? Bool)
                    ?? (dict["isBest"] as? Bool)
                    ?? false
                let id = (dict["id"] as? String)
                    ?? (dict["commentId"] as? String)
                    ?? (dict["reviewId"] as? String)
                    ?? "remote-\(result.count)"
                result.append(ChapterCommentItem(
                    id: id,
                    author: author.isEmpty ? "书友" : author,
                    content: rawContent,
                    likes: likes,
                    isGodComment: isGod,
                    createdAt: created
                ))
            }
        }

        // Recurse into known list containers first, then any nested dictionary/array values
        let priorityKeys = ["list", "reviewList", "commentList", "comments", "reviews", "items", "data", "records", "rows", "result"]
        for k in priorityKeys {
            if let child = dict[k] {
                collectJSONComments(from: child, into: &result, seen: &seen, limit: limit, depth: depth + 1)
            }
        }
        if result.count < limit {
            for (k, v) in dict where !priorityKeys.contains(k) {
                if v is [Any] || v is [String: Any] {
                    collectJSONComments(from: v, into: &result, seen: &seen, limit: limit, depth: depth + 1)
                }
            }
        }
    }

    private static func extractAuthor(from dict: [String: Any]) -> String {
        let directKeys = ["nickName", "nickname", "userName", "username", "author", "authorName", "user_name", "name"]
        for k in directKeys {
            if let s = dict[k] as? String {
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        if let user = dict["user"] as? [String: Any] ?? dict["userInfo"] as? [String: Any] {
            for k in directKeys {
                if let s = user[k] as? String {
                    let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { return clean }
                }
            }
        }
        return "书友"
    }

    private static func extractLikes(from dict: [String: Any]) -> Int {
        let likeKeys = ["likeCount", "likes", "diggCount", "agreeCount", "thumbUpCount", "praiseCount", "upCount", "voteCount"]
        for k in likeKeys {
            if let n = dict[k] as? Int { return max(0, n) }
            if let d = dict[k] as? Double { return max(0, Int(d)) }
            if let s = dict[k] as? String, let n = Int(s.filter(\.isNumber)) { return max(0, n) }
        }
        return 0
    }

    private static func extractCommentsFromEmbeddedScripts(_ html: String, limit: Int) -> [ChapterCommentItem] {
        guard let doc = try? SwiftSoup.parse(html),
              let scripts = try? doc.select("script").array() else { return [] }
        for script in scripts {
            let code = script.data()
            guard code.contains("content") || code.contains("comment") || code.contains("review") else { continue }
            if let start = code.firstIndex(of: "{"), let end = code.lastIndex(of: "}"), start < end {
                let candidate = String(code[start...end])
                let items = extractCommentsFromJSON(candidate, limit: limit)
                if !items.isEmpty { return items }
            }
            if let start = code.firstIndex(of: "["), let end = code.lastIndex(of: "]"), start < end {
                let candidate = String(code[start...end])
                let items = extractCommentsFromJSON(candidate, limit: limit)
                if !items.isEmpty { return items }
            }
        }
        return []
    }

    private static func extractCommentsFromHTML(_ html: String, limit: Int) -> [ChapterCommentItem] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        _ = try? doc.select("script, style, nav, header, footer, button, [role='button'], [class*='load'], [class*='more'], [class*='btn'], [class*='empty']").remove()

        let cardSelectors = [
            ".comment-item", ".review-item", ".cmt-item", ".comment-card",
            "[class*='comment-item']", "[class*='review-item']", ".comment-list li",
            "article", ".item"
        ]
        var result: [ChapterCommentItem] = []
        var seen = Set<String>()

        for selector in cardSelectors {
            guard let nodes = try? doc.select(selector).array(), !nodes.isEmpty else { continue }
            for node in nodes {
                if result.count >= limit { break }
                let contentText: String = {
                    for sel in [".comment-content", ".review-content", ".content", ".text", ".body", "p"] {
                        if let t = try? node.select(sel).first()?.text(),
                           !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return t.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    return ((try? node.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }()
                guard contentText.count >= 2, contentText.count <= 320, !isUINoiseText(contentText) else { continue }
                let key = String(contentText.prefix(40)).lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)

                let author: String = {
                    for sel in [".author", ".nickname", ".nick", ".user-name", ".username", ".name"] {
                        if let t = try? node.select(sel).first()?.text(),
                           !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return t.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    return "书友"
                }()
                let likes: Int = {
                    for sel in [".like-count", ".likes", ".digg", ".agree", "[class*='like']"] {
                        if let t = try? node.select(sel).first()?.text(),
                           let n = Int(t.filter(\.isNumber)) {
                            return n
                        }
                    }
                    return 0
                }()
                result.append(ChapterCommentItem(
                    id: "html-\(result.count)",
                    author: author,
                    content: contentText,
                    likes: likes
                ))
            }
            if !result.isEmpty { break }
        }
        return result
    }

    /// Filters out SPA skeleton / button / pagination labels (e.g. "加载更多评论") so they are never mistaken for real comments.
    static func isUINoiseText(_ raw: String) -> Bool {
        let s = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return true }
        let exactSet: Set<String> = [
            "加载中", "正在加载", "加载更多", "加载更多评论", "点击加载更多", "点击加载更多评论",
            "查看更多", "查看更多评论", "没有更多", "没有更多了", "没有更多评论", "没有更多评论了",
            "已加载全部", "已经到底了", "到底了", "暂无评论", "暂无热评", "还没有评论",
            "展开全部", "收起", "写评论", "发表评论", "写本章说", "返回", "关闭", "刷新",
            "登录", "重新加载", "点击重试", "全部评论", "热门", "最新", "热门评论", "最新评论",
            "按热度", "按时间", "本章说", "本章讨论", "段评", "神评", "热评", "回复", "点赞", "举报"
        ]
        if exactSet.contains(s) { return true }
        if s.count <= 18 {
            let shortNoisePhrases = [
                "加载更多", "正在加载", "加载中", "点击加载", "没有更多", "已加载全部",
                "暂无评论", "暂无热评", "还没有评论", "展开全部", "点击展开查看",
                "登录后查看", "请先登录", "加载失败", "网络错误", "点击重试", "快来抢沙发"
            ]
            if shortNoisePhrases.contains(where: { s.contains($0) }) {
                return true
            }
            if s.range(of: #"^(?:共\s*)?\d+\s*条(?:评论|热评|回复|本章说|段评)?$"#, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    private static func stripHTMLTags(_ raw: String) -> String {
        guard raw.contains("<") && raw.contains(">") else { return raw }
        if let doc = try? SwiftSoup.parseBodyFragment(raw), let text = try? doc.text() {
            return text
        }
        return raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }
}

/// Lightweight hidden WKWebView extractor for JS-rendered Legado comment SPA pages.
@MainActor
private enum HeadlessCommentWebExtractor {
    private static let networkHookJS = """
    (function() {
      if (window.__guanyeNetHooked) return;
      window.__guanyeNetHooked = true;
      window.__guanyeNetPayloads = [];
      function record(text) {
        try {
          if (typeof text !== 'string') return;
          var t = text.trim();
          if (t.length < 20 || t.length > 250000) return;
          if (t[0] !== '{' && t[0] !== '[') return;
          if (window.__guanyeNetPayloads.length < 12) {
            window.__guanyeNetPayloads.push(t);
          }
        } catch (e) {}
      }
      if (window.fetch) {
        var origFetch = window.fetch;
        window.fetch = function() {
          return origFetch.apply(this, arguments).then(function(resp) {
            try { resp.clone().text().then(record).catch(function(){}); } catch (e) {}
            return resp;
          });
        };
      }
      if (window.XMLHttpRequest) {
        var origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function() {
          this.addEventListener('load', function() {
            try {
              if (!this.responseType || this.responseType === 'text') {
                record(this.responseText);
              }
            } catch (e) {}
          });
          return origSend.apply(this, arguments);
        };
      }
    })();
    """

    private static let extractJS = """
    (function() {
      var results = [];
      var seen = {};
      function clean(s) { return (s || '').replace(/\\s+/g, ' ').trim(); }
      function isHidden(el) {
        try {
          if (!el) return true;
          var st = window.getComputedStyle(el);
          return !st || st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0';
        } catch (e) { return false; }
      }
      function isNoise(t) {
        if (!t || t.length < 2 || t.length > 400) return true;
        if (/^(加载中|正在加载|加载更多|加载更多评论|点击加载更多|查看更多|没有更多|没有更多了|没有更多评论|已加载全部|已经到底|暂无评论|暂无热评|还没有评论|展开全部|收起|写评论|发表评论|写本章说|返回|关闭|刷新|登录|重新加载|点击重试|全部评论|热门|最新|热门评论|最新评论|按热度|按时间|本章说|本章讨论|段评|神评|热评|回复|点赞|举报)$/.test(t)) return true;
        if (t.length <= 18 && /(加载更多|正在加载|加载中|点击加载|没有更多|已加载全部|暂无评论|暂无热评|还没有评论|展开全部|点击展开|登录后查看|请先登录|加载失败|网络错误|点击重试|快来抢沙发)/.test(t)) return true;
        if (t.length <= 18 && /^(共\\s*)?\\d+\\s*条(评论|热评|回复|本章说|段评)?$/.test(t)) return true;
        return false;
      }
      function pushItem(author, content, likes) {
        content = clean(content);
        if (isNoise(content)) return;
        var key = content.slice(0, 40).toLowerCase();
        if (seen[key]) return;
        seen[key] = true;
        results.push({ author: clean(author) || '书友', content: content, likes: likes || 0 });
      }
      var selectors = [
        '.comment-item', '.review-item', '.cmt-item', '.comment-card', '.review-card',
        '[class*="comment-item"]', '[class*="review-item"]', '[class*="cmt-item"]',
        '[class*="comment_item"]', '[class*="review_item"]', '[class*="commentCard"]',
        '[class*="reviewCard"]', '.comment-list > li', '.review-list > li',
        '.comment-list > div', '.review-list > div', '.list > .item', 'article'
      ];
      for (var s = 0; s < selectors.length; s++) {
        var nodes = document.querySelectorAll(selectors[s]);
        if (!nodes || nodes.length === 0) continue;
        for (var i = 0; i < nodes.length && results.length < 12; i++) {
          var n = nodes[i];
          if (isHidden(n) || n.closest('header,nav,footer,button,[role="button"],[class*="load"],[class*="more"],[class*="empty"]')) continue;
          var bodyEl = n.querySelector('.comment-content,.review-content,.cmt-content,[class*="content"],[class*="text"],.body,.desc,p');
          if (bodyEl && bodyEl.closest('button,[role="button"],[class*="load"],[class*="more"]')) bodyEl = null;
          var bodyText = bodyEl ? bodyEl.innerText : n.innerText;
          var authorEl = n.querySelector('.author,.nickname,.nick,.user-name,.username,[class*="author"],[class*="nick"],[class*="user"],.name');
          var authorText = authorEl ? authorEl.innerText : '';
          var likeEl = n.querySelector('.like-count,.likes,.digg,.agree,.up,[class*="like"],[class*="agree"],[class*="digg"]');
          var likeNum = likeEl ? parseInt((likeEl.innerText || '').replace(/[^0-9]/g, ''), 10) || 0 : 0;
          pushItem(authorText, bodyText, likeNum);
        }
        if (results.length > 0) break;
      }
      if (results.length === 0) {
        var ps = document.querySelectorAll('p, .content, [class*="content"], [class*="text"]');
        for (var j = 0; j < ps.length && results.length < 12; j++) {
          var el = ps[j];
          if (isHidden(el) || el.closest('header,nav,footer,button,a,[role="button"],[class*="load"],[class*="more"],[class*="btn"],[class*="empty"]')) continue;
          var t = clean(el.innerText);
          if (t.length >= 4 && t.length <= 320) pushItem('书友', t, 0);
        }
      }
      return JSON.stringify({
        items: results,
        netPayloads: Array.isArray(window.__guanyeNetPayloads) ? window.__guanyeNetPayloads : []
      });
    })();
    """

    @MainActor
    private final class SafeCommentNavigationDelegate: NSObject, WKNavigationDelegate {
        let sourceKey: String?
        init(sourceKey: String?) { self.sourceKey = sourceKey }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
            if scheme == "about" {
                decisionHandler(.allow)
            } else if (scheme == "http" || scheme == "https"),
                      let navURL = navigationAction.request.url,
                      WebArticleImporter.isAllowedBookSourceURL(navURL, sourceBaseURL: sourceKey) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }

    static func extractComments(
        urlString: String,
        sourceKey: String?,
        limit: Int
    ) async -> [ChapterCommentItem] {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: sourceKey) else { return [] }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            WKUserScript(source: networkHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        let navDelegate = SafeCommentNavigationDelegate(sourceKey: sourceKey)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 640), configuration: config)
        webView.customUserAgent = LegadoNetwork.defaultUserAgent
        webView.navigationDelegate = navDelegate
        defer {
            withExtendedLifetime(navDelegate) {
                webView.stopLoading()
                webView.loadHTMLString("", baseURL: nil)
            }
        }

        let cookieStore = config.websiteDataStore.httpCookieStore
        if let key = sourceKey, !key.isEmpty {
            for cookie in LegadoRuntimeStore.shared.allCookies(sourceKey: key) where !cookie.isHTTPOnly {
                await cookieStore.setCookie(cookie)
            }
        }
        guard !Task.isCancelled else { return [] }

        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let cookieHeader = LegadoRuntimeStore.shared.getCookie(for: urlString, sourceKey: sourceKey)
        if !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        webView.load(request)

        var bestItems: [ChapterCommentItem] = []
        var stablePolls = 0

        // Poll DOM + intercepted fetch/XHR JSON payloads up to ~4.8s for async SPA completion.
        for attempt in 0..<12 {
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 550 : 380))
            guard !Task.isCancelled else { return [] }
            guard let jsonStr = try? await webView.evaluateJavaScript(extractJS) as? String,
                  let data = jsonStr.data(using: .utf8),
                  let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            // 1. Prefer structured comments parsed directly from intercepted fetch/XHR JSON responses.
            var networkItems: [ChapterCommentItem] = []
            if let payloads = envelope["netPayloads"] as? [String] {
                for payload in payloads {
                    let parsed = RemoteChapterCommentFetcher.parseComments(from: payload, limit: max(limit, 8))
                    if parsed.count > networkItems.count {
                        networkItems = parsed
                    }
                }
            }
            if networkItems.count >= min(limit, 2) {
                return Array(networkItems.prefix(limit))
            }

            // 2. Fall back to visible rendered DOM comments.
            let raw = (envelope["items"] as? [[String: Any]]) ?? []
            let domItems: [ChapterCommentItem] = raw.prefix(limit).enumerated().compactMap { idx, obj in
                guard let content = obj["content"] as? String,
                      !content.isEmpty,
                      !RemoteChapterCommentFetcher.isUINoiseText(content) else { return nil }
                let author = (obj["author"] as? String) ?? "书友"
                let likes = (obj["likes"] as? Int) ?? 0
                return ChapterCommentItem(
                    id: "spa-\(idx)-\(content.prefix(12).hashValue)",
                    author: author.isEmpty ? "书友" : author,
                    content: content,
                    likes: max(0, likes)
                )
            }

            let candidate = networkItems.count >= domItems.count ? networkItems : domItems
            if candidate.count > bestItems.count {
                bestItems = candidate
                stablePolls = 0
            } else if !bestItems.isEmpty {
                stablePolls += 1
            }

            // Return early once we have a full preview batch, or once >= 2 items stabilize across 2 polls.
            if bestItems.count >= min(limit, 4) || (bestItems.count >= 2 && stablePolls >= 2) {
                return Array(bestItems.prefix(limit))
            }
        }
        return Array(bestItems.prefix(limit))
    }
}
