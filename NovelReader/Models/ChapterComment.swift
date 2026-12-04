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
}

struct ParsedStructuredChapter: Sendable {
    let plainText: String
    let comments: ChapterCommentsBundle
}

/// Persists user's own local paragraph notes & chapter reviews for any book (local TXT/EPUB or online).
@Model
final class LocalReaderNote {
    @Attribute(.unique) var id: UUID
    var bookID: UUID
    var chapterIndex: Int
    /// `-1` means chapter review (章评); `>= 0` means paragraph note (段评).
    var paragraphIndex: Int
    var paragraphExcerpt: String
    var content: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        bookID: UUID,
        chapterIndex: Int,
        paragraphIndex: Int,
        paragraphExcerpt: String = "",
        content: String,
        createdAt: Date = .now
    ) {
        self.id = id
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.paragraphIndex = paragraphIndex
        self.paragraphExcerpt = paragraphExcerpt
        self.content = content
        self.createdAt = createdAt
    }
}

/// Parses advanced Legado 3.0 chapter HTML/markup into clean paragraphs + structured
/// Paragraph Comments (段评), God Comment cards (神评), and Chapter Comments (章评/本章说).
enum ChapterCommentParser {
    static func parse(_ raw: String) -> ParsedStructuredChapter {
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

        func handleImageCard(_ img: Element) {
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

            // Chapter comment card (`showFanqieComment("url","本章说")` or `qtbzs`)
            if src.contains("showFanqieComment") || src.contains("本章说") || src.contains("qtbzs") {
                if let url = extractFirstHTTPURL(in: src) {
                    anchors.append(CommentAnchor(
                        id: "chapter-main",
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: 1,
                        previewText: "查看本章说与读者热评",
                        remoteURL: url,
                        title: "本章说"
                    ))
                }
                return
            }

            // God comment card (`神评论` base64 SVG or `shuqi_god_card_svg`)
            if src.contains("showCmt") || src.contains("shuqi_god_card_svg") || src.contains("data:image/svg+xml;base64,") {
                let godText = extractGodCommentText(fromImgSrc: src)
                let targetURL = extractFirstHTTPURL(in: src)
                if !godText.isEmpty || targetURL != nil {
                    let attachedParagraph = max(0, paragraphs.count - 1)
                    anchors.append(CommentAnchor(
                        id: "god-\(attachedParagraph)-\(anchors.count)",
                        paragraphIndex: attachedParagraph,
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
            // 1. Inspect any nested <img> cards inside this block (e.g. `<div rs-native><img ...></div>`)
            if let imgs = try? element.select("img"), !imgs.isEmpty() {
                for img in imgs {
                    handleImageCard(img)
                }
                _ = try? imgs.remove()
            }

            // 2. Inspect `<comment count="12" onPress="java.showReadingBrowser('url','番茄段评')">`
            var paraCount: Int?
            var paraURL: String?
            var paraTitle = "段评"
            if let commentEl = try? element.select("comment").first() {
                let countStr = (try? commentEl.attr("count")) ?? ""
                paraCount = Int(countStr.filter(\.isNumber)) ?? (countStr.isEmpty ? nil : 1)
                let onPress = (try? commentEl.attr("onPress")) ?? (try? commentEl.attr("ident")) ?? ""
                paraURL = extractFirstHTTPURL(in: onPress)
                if let extractedTitle = extractSecondQuotedArg(in: onPress), !extractedTitle.isEmpty {
                    paraTitle = extractedTitle
                }
                _ = try? commentEl.remove()
            }

            if let brs = try? element.select("br") {
                for br in brs { _ = try? br.after("\n") }
            }

            let rawText = (try? element.text()) ?? ""
            let lines = rawText
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            for line in lines {
                let idx = paragraphs.count
                paragraphs.append(line)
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
                let lines = textNode.text()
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

    private static func protectRawImageTags(in html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) else {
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
            .replacingOccurrences(of: "\\/", with: "/")
        let pattern = #"https?://[^\s'"\\,)}>]+"#
        guard let range = unescaped.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(unescaped[range])
    }

    private static func extractSecondQuotedArg(in text: String) -> String? {
        let pattern = #"['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges >= 3 else {
            return nil
        }
        return (text as NSString).substring(with: match.range(at: 2))
    }

    private static func extractGodCommentText(fromImgSrc src: String) -> String {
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
        if let b64Start = src.range(of: "data:image/svg+xml;base64,") {
            let tail = String(src[b64Start.upperBound...])
            let b64 = tail.components(separatedBy: CharacterSet(charactersIn: ",\"'>")).first ?? ""
            if let svgData = Data(base64Encoded: b64),
               let svgStr = String(data: svgData, encoding: .utf8),
               let svgDoc = try? SwiftSoup.parse(svgStr),
               let textEls = try? svgDoc.select("text") {
                let texts = textEls.array().compactMap { try? $0.text().trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != "神评论" && $0 != "神评" }
                if !texts.isEmpty {
                    return texts.joined(separator: " ")
                }
            }
        }
        return ""
    }
}
