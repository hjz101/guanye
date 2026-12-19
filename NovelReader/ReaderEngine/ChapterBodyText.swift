import Foundation

struct InBookSearchMatch: Identifiable, Equatable, Sendable {
    let id = UUID()
    let chapterIndex: Int
    let chapterTitle: String
    let bodyParagraphIndex: Int
    let paragraphOccurrence: Int
    let paragraphText: String
    /// UTF-16 range within the stripped, trimmed raw body paragraph.
    let localHitRange: NSRange
    let needle: String
    let snippet: String
    var relevanceScore: Double? = nil
}

struct ChapterBodyPosition: Equatable {
    let paragraphIndex: Int
    let localUTF16Offset: Int
}

/// The search and renderer share the same body paragraphs, while replacements still run on the whole chapter.
enum ChapterBodyText {
    struct Paragraph {
        let text: String
        /// UTF-16 range in the original string, before removing empty lines or trimming whitespace.
        let range: NSRange
    }

    struct Prepared {
        let cleanedText: String
        let displayText: String
        let searchPosition: ChapterBodyPosition?
    }

    static func paragraphs(in text: String) -> [Paragraph] {
        let lines = text.components(separatedBy: "\n")
        var offset = 0
        var result: [Paragraph] = []
        for (index, rawLine) in lines.enumerated() {
            // Preserve original offsets and CRLF semantics for whole-chapter regular expressions.
            let line = index < lines.count - 1 && rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                let local = (line as NSString).range(of: trimmed, options: .literal)
                result.append(Paragraph(text: trimmed, range: NSRange(location: offset + local.location, length: local.length)))
            }
            offset += rawLine.utf16.count + (index < lines.count - 1 ? 1 : 0)
        }
        return result
    }

    static func searchMatches(
        chapterIndex: Int,
        chapterTitle: String,
        content: String,
        needle: String,
        scriptMode: ChineseScriptMode = .original,
        limit: Int = 4
    ) -> [InBookSearchMatch] {
        guard !needle.isEmpty, limit > 0 else { return [] }
        let displayNeedle = scriptMode.convert(needle)
        guard !displayNeedle.isEmpty else { return [] }
        let body = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: chapterTitle, content: content)
        var result: [InBookSearchMatch] = []
        for (paragraphIndex, paragraph) in paragraphs(in: body).enumerated() {
            let convertedParagraph = scriptMode.convert(paragraph.text)
            let text = convertedParagraph as NSString
            var start = 0
            var occurrence = 0
            while start < text.length, result.count < limit {
                let hit = text.range(of: displayNeedle, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: start, length: text.length - start))
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                let snippetStart = max(0, hit.location - 20)
                let snippetEnd = min(text.length, NSMaxRange(hit) + 45)
                let snippetRange = text.rangeOfComposedCharacterSequences(for: NSRange(location: snippetStart, length: snippetEnd - snippetStart))
                result.append(InBookSearchMatch(
                    chapterIndex: chapterIndex, chapterTitle: scriptMode.convert(chapterTitle),
                    bodyParagraphIndex: paragraphIndex, paragraphOccurrence: occurrence,
                    paragraphText: paragraph.text, localHitRange: hit, needle: displayNeedle,
                    snippet: (snippetRange.location > 0 ? "…" : "") + text.substring(with: snippetRange)
                        + (NSMaxRange(snippetRange) < text.length ? "…" : "")
                ))
                occurrence += 1
                start = NSMaxRange(hit)
            }
            if result.count >= limit { break }
        }
        return result
    }

    static func prepare(_ body: String, rules: [ReplaceRuleSnapshot], bookTitle: String, scriptMode: ChineseScriptMode, searchMatch: InBookSearchMatch? = nil) -> Prepared {
        let source = paragraphs(in: body)
        guard let match = searchMatch, !source.isEmpty else {
            let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle)
            let cleaned = WebNovelSmartFormatter.applyIfEnabled(to: replaced)
            return Prepared(cleanedText: cleaned, displayText: scriptMode.convert(cleaned), searchPosition: nil)
        }
        let sourceIndex = min(max(0, match.bodyParagraphIndex), source.count - 1)
        let selected = source[sourceIndex]
        let selectedText = selected.text as NSString
        var tracked = [selected.range]
        let convertedSelectedText = scriptMode.convert(selected.text) as NSString
        let convertedNeedle = scriptMode.convert(match.needle)
        if selected.text == match.paragraphText,
           match.localHitRange.location >= 0, match.localHitRange.location <= selectedText.length,
           match.localHitRange.location <= convertedSelectedText.length,
           match.localHitRange.length > 0, match.localHitRange.length <= selectedText.length - match.localHitRange.location,
           match.localHitRange.length <= convertedSelectedText.length - match.localHitRange.location,
           convertedSelectedText.compare(convertedNeedle, options: [.caseInsensitive, .diacriticInsensitive], range: match.localHitRange) == .orderedSame {
            tracked.append(NSRange(location: selected.range.location + match.localHitRange.location, length: match.localHitRange.length))
        }
        let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle, tracking: tracked)
        let displayed = scriptMode.convert(replaced.text)
        let cleanedParagraphs = paragraphs(in: replaced.text)
        let displayedParagraphs = paragraphs(in: displayed)
        guard !cleanedParagraphs.isEmpty else {
            return Prepared(cleanedText: replaced.text, displayText: displayed, searchPosition: nil)
        }

        var position: ChapterBodyPosition?
        if replaced.ranges.count == 2, !replaced.ranges[1].wasReplaced {
            let hit = replaced.ranges[1].range
            if let index = cleanedParagraphs.firstIndex(where: { $0.range.location <= hit.location && NSMaxRange($0.range) >= NSMaxRange(hit) }),
               displayedParagraphs.indices.contains(index) {
                let paragraph = cleanedParagraphs[index]
                let prefix = (paragraph.text as NSString).substring(to: hit.location - paragraph.range.location)
                let convertedPrefixLength = scriptMode.convert(prefix).utf16.count
                let convertedHit = scriptMode.convert((replaced.text as NSString).substring(with: hit))
                if let local = nearestOccurrence(of: convertedHit, in: displayedParagraphs[index].text, near: convertedPrefixLength) {
                    position = ChapterBodyPosition(paragraphIndex: index, localUTF16Offset: local)
                }
            }
        }
        if position == nil {
            // A removed/replaced hit stays with its source paragraph. A removed paragraph falls forward, then back at chapter end.
            let mapped = replaced.ranges[0].range
            let overlapping = mapped.length > 0 ? cleanedParagraphs.firstIndex {
                $0.range.location < NSMaxRange(mapped) && NSMaxRange($0.range) > mapped.location
            } : nil
            let index = overlapping ?? cleanedParagraphs.firstIndex { NSMaxRange($0.range) > mapped.location } ?? cleanedParagraphs.count - 1
            if displayedParagraphs.indices.contains(index) {
                position = ChapterBodyPosition(paragraphIndex: index, localUTF16Offset: 0)
            }
        }
        return Prepared(cleanedText: replaced.text, displayText: displayed, searchPosition: position)
    }

    static func renderedOffset(for position: ChapterBodyPosition, in attributed: NSAttributedString) -> Int? {
        var remaining = max(0, position.localUTF16Offset)
        var result: Int?
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, stop in
            guard attributes[.novelParagraphIndex] as? Int == position.paragraphIndex,
                  attributes[.novelChapterTitleLine] == nil, attributes[.novelCommentAnchorID] == nil,
                  attributes[.novelCommentBubbleKind] == nil else { return }
            if remaining < range.length {
                result = range.location + remaining
                stop.pointee = true
            } else {
                remaining -= range.length
            }
        }
        return result
    }

    private static func nearestOccurrence(of needle: String, in text: String, near offset: Int) -> Int? {
        guard !needle.isEmpty else { return nil }
        let string = text as NSString
        var start = 0
        var closest: Int?
        while start < string.length {
            let hit = string.range(of: needle, options: .caseInsensitive, range: NSRange(location: start, length: string.length - start))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            if closest == nil || abs(hit.location - offset) < abs(closest! - offset) { closest = hit.location }
            start = NSMaxRange(hit)
        }
        return closest
    }
}
