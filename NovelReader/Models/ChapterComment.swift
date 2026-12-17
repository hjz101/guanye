import Foundation
import SwiftData
import SwiftSoup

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

    /// Selects up to `limit` deduplicated top hot comments for the chapter-end glass bar:
    /// prefers native chapter comments, then inline chapter god-comment highlights, then paragraph
    /// native comments, and finally local chapter notes.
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
                if lhs.isGodComment != rhs.isGodComment { return lhs.isGodComment }
                return lhs.likes > rhs.likes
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

        let godAnchors = anchors
            .filter { $0.kind == .godComment && !$0.previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.count > $1.count }
        for god in godAnchors {
            let tag = god.title.trimmingCharacters(in: .whitespacesAndNewlines)
            appendIfUnique(ChapterHotCommentPreview(
                id: "god-\(god.id)",
                author: tag.isEmpty ? "热评" : tag,
                content: god.previewText,
                likes: god.count,
                isGodComment: true
            ))
        }

        let paraNative = anchors
            .filter { $0.kind == .paragraph && !$0.nativeComments.isEmpty }
            .flatMap(\.nativeComments)
            .sorted { lhs, rhs in
                if lhs.isGodComment != rhs.isGodComment { return lhs.isGodComment }
                return lhs.likes > rhs.likes
            }
        for item in paraNative {
            appendIfUnique(ChapterHotCommentPreview(
                id: "para-\(item.id)",
                author: item.author,
                content: item.content,
                likes: item.likes,
                isGodComment: item.isGodComment
            ))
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
