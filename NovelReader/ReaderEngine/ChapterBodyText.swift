import Foundation

struct InBookSearchMatch: Identifiable, Equatable, Sendable {
    let id = UUID()
    let chapterIndex: Int
    let chapterTitle: String
    let bodyParagraphIndex: Int
    let paragraphOccurrence: Int
    let paragraphText: String
    /// UTF-16 range within `paragraphText`.
    let localHitRange: NSRange
    let needle: String
    let snippet: String
    var relevanceScore: Double? = nil
    /// `true` when `bodyParagraphIndex` / `paragraphText` were already produced after `ReplaceRuleEngine`
    /// and/or `WebNovelSmartFormatter`.
    var isPostPipeline: Bool = false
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
        limit: Int = 4,
        rules: [ReplaceRuleSnapshot] = [],
        bookTitle: String = "",
        smartFormatConfig: WebNovelSmartFormatConfig = WebNovelSmartFormatStore.currentSnapshot()
    ) -> [InBookSearchMatch] {
        guard !needle.isEmpty, limit > 0 else { return [] }
        let displayNeedle = scriptMode.convert(needle)
        guard !displayNeedle.isEmpty else { return [] }
        let stripped = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: chapterTitle, content: content)
        let replaced = rules.isEmpty ? stripped : ReplaceRuleEngine.apply(rules: rules, to: stripped, bookTitle: bookTitle)
        let formatted = WebNovelSmartFormatter.applyIfEnabled(to: replaced, config: smartFormatConfig)
        let displayBody = scriptMode.convert(formatted)
        let postPipeline = !rules.isEmpty || smartFormatConfig.isEnabled
        let displayTitle = scriptMode.convert(chapterTitle)

        var result: [InBookSearchMatch] = []
        for (paragraphIndex, paragraph) in paragraphs(in: displayBody).enumerated() {
            let text = paragraph.text as NSString
            var start = 0
            var occurrence = 0
            while start < text.length, result.count < limit {
                let hit = text.range(
                    of: displayNeedle,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: start, length: text.length - start)
                )
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                let snippetStart = max(0, hit.location - 20)
                let snippetEnd = min(text.length, NSMaxRange(hit) + 45)
                let snippetRange = text.rangeOfComposedCharacterSequences(
                    for: NSRange(location: snippetStart, length: snippetEnd - snippetStart)
                )
                result.append(InBookSearchMatch(
                    chapterIndex: chapterIndex,
                    chapterTitle: displayTitle,
                    bodyParagraphIndex: paragraphIndex,
                    paragraphOccurrence: occurrence,
                    paragraphText: paragraph.text,
                    localHitRange: hit,
                    needle: displayNeedle,
                    snippet: (snippetRange.location > 0 ? "…" : "") + text.substring(with: snippetRange)
                        + (NSMaxRange(snippetRange) < text.length ? "…" : ""),
                    isPostPipeline: postPipeline
                ))
                occurrence += 1
                start = NSMaxRange(hit)
            }
            if result.count >= limit { break }
        }
        return result
    }

    static func prepare(
        _ body: String,
        rules: [ReplaceRuleSnapshot],
        bookTitle: String,
        scriptMode: ChineseScriptMode,
        searchMatch: InBookSearchMatch? = nil,
        smartFormatConfig: WebNovelSmartFormatConfig = WebNovelSmartFormatStore.currentSnapshot()
    ) -> Prepared {
        guard let match = searchMatch else {
            let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle)
            let cleaned = WebNovelSmartFormatter.applyIfEnabled(to: replaced, config: smartFormatConfig)
            return Prepared(cleanedText: cleaned, displayText: scriptMode.convert(cleaned), searchPosition: nil)
        }

        if match.isPostPipeline {
            let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle)
            let cleaned = WebNovelSmartFormatter.applyIfEnabled(to: replaced, config: smartFormatConfig)
            let displayed = scriptMode.convert(cleaned)
            let displayedParagraphs = paragraphs(in: displayed)
            let pos = resolvePostPipelinePosition(
                match: match,
                displayedParagraphs: displayedParagraphs,
                scriptMode: scriptMode
            )
            return Prepared(cleanedText: cleaned, displayText: displayed, searchPosition: pos)
        }

        let source = paragraphs(in: body)
        guard !source.isEmpty else {
            let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle)
            let cleaned = WebNovelSmartFormatter.applyIfEnabled(to: replaced, config: smartFormatConfig)
            return Prepared(cleanedText: cleaned, displayText: scriptMode.convert(cleaned), searchPosition: nil)
        }

        let sourceIndex = min(max(0, match.bodyParagraphIndex), source.count - 1)
        let selected = source[sourceIndex]
        var tracked = [selected.range]
        if let rawLocalHit = resolveRawLocalHitRange(
            match: match,
            rawParagraphText: selected.text,
            scriptMode: scriptMode
        ) {
            tracked.append(
                NSRange(
                    location: selected.range.location + rawLocalHit.location,
                    length: rawLocalHit.length
                )
            )
        }

        let replaced = ReplaceRuleEngine.apply(rules: rules, to: body, bookTitle: bookTitle, tracking: tracked)
        let cleaned = WebNovelSmartFormatter.applyIfEnabled(to: replaced.text, config: smartFormatConfig)
        let displayed = scriptMode.convert(cleaned)
        let cleanedParagraphs = paragraphs(in: cleaned)
        let displayedParagraphs = paragraphs(in: displayed)
        guard !cleanedParagraphs.isEmpty, !displayedParagraphs.isEmpty else {
            return Prepared(cleanedText: cleaned, displayText: displayed, searchPosition: nil)
        }

        if cleaned != replaced.text {
            let formattedPosition = resolveSmartFormattedPosition(
                replaced: replaced,
                cleanedParagraphs: cleanedParagraphs,
                displayedParagraphs: displayedParagraphs,
                match: match,
                scriptMode: scriptMode,
                smartFormatConfig: smartFormatConfig
            )
            return Prepared(cleanedText: cleaned, displayText: displayed, searchPosition: formattedPosition)
        }

        var position: ChapterBodyPosition?
        if replaced.ranges.count == 2, !replaced.ranges[1].wasReplaced {
            let hit = replaced.ranges[1].range
            if let index = cleanedParagraphs.firstIndex(where: { $0.range.location <= hit.location && NSMaxRange($0.range) >= NSMaxRange(hit) }),
               displayedParagraphs.indices.contains(index) {
                let paragraph = cleanedParagraphs[index]
                let rawPrefixLength = max(0, hit.location - paragraph.range.location)
                let convertedPrefixLength = mapRawOffsetToConverted(
                    rawUTF16Offset: rawPrefixLength,
                    rawText: paragraph.text,
                    convertedText: displayedParagraphs[index].text,
                    scriptMode: scriptMode
                )
                let convertedHit = scriptMode.convert(safeSubstring(of: replaced.text, nsRange: hit))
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
        return Prepared(cleanedText: cleaned, displayText: displayed, searchPosition: position)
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

    // MARK: - Coordinate Mapping Helpers

    private static func isValidNSRange(_ range: NSRange, in text: NSString) -> Bool {
        range.location != NSNotFound
            && range.location >= 0
            && range.length > 0
            && range.location <= text.length
            && range.length <= text.length - range.location
    }

    private static func safeSubstring(of text: String, nsRange: NSRange) -> String {
        let ns = text as NSString
        guard ns.length > 0 else { return "" }
        let start = min(max(0, nsRange.location), ns.length)
        let end = min(max(start, nsRange.location + max(0, nsRange.length)), ns.length)
        guard end > start else { return "" }
        let safe = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        return ns.substring(with: safe)
    }

    /// Maps `match.localHitRange` (which may have been computed on either raw `rawParagraphText` or
    /// `scriptMode.convert(rawParagraphText)`) onto a valid UTF-16 `NSRange` inside `rawParagraphText`.
    private static func resolveRawLocalHitRange(
        match: InBookSearchMatch,
        rawParagraphText: String,
        scriptMode: ChineseScriptMode
    ) -> NSRange? {
        let rawNS = rawParagraphText as NSString
        let convertedParagraph = scriptMode.convert(rawParagraphText)
        let convertedNS = convertedParagraph as NSString
        let convertedNeedle = scriptMode.convert(match.needle)

        if rawParagraphText == match.paragraphText,
           isValidNSRange(match.localHitRange, in: rawNS),
           rawNS.compare(match.needle, options: [.caseInsensitive, .diacriticInsensitive], range: match.localHitRange) == .orderedSame {
            return match.localHitRange
        }

        if (convertedParagraph == match.paragraphText || rawParagraphText == match.paragraphText),
           isValidNSRange(match.localHitRange, in: convertedNS),
           convertedNS.compare(convertedNeedle, options: [.caseInsensitive, .diacriticInsensitive], range: match.localHitRange) == .orderedSame {
            return mapConvertedRangeToRaw(
                convertedRange: match.localHitRange,
                rawText: rawParagraphText,
                convertedText: convertedParagraph,
                scriptMode: scriptMode
            )
        }
        return nil
    }

    /// Maps a UTF-16 `NSRange` inside `convertedText` back to its corresponding UTF-16 `NSRange` in `rawText`,
    /// preserving exact boundaries when Simplified↔Traditional conversion changes UTF-16 length (BMP ↔ non-BMP).
    private static func mapConvertedRangeToRaw(
        convertedRange: NSRange,
        rawText: String,
        convertedText: String,
        scriptMode: ChineseScriptMode
    ) -> NSRange? {
        if scriptMode == .original && rawText == convertedText {
            return isValidNSRange(convertedRange, in: rawText as NSString) ? convertedRange : nil
        }
        let convNS = convertedText as NSString
        guard isValidNSRange(convertedRange, in: convNS) else { return nil }
        let targetStart = convertedRange.location
        let targetEnd = NSMaxRange(convertedRange)

        let rawChars = Array(rawText)
        let convChars = Array(convertedText)
        var rawCursor = 0
        var convCursor = 0
        var rawStart: Int?
        var rawEnd: Int?

        if rawChars.count == convChars.count {
            for (rCh, cCh) in zip(rawChars, convChars) {
                let rLen = String(rCh).utf16.count
                let cLen = String(cCh).utf16.count
                if rawStart == nil && convCursor + cLen > targetStart {
                    rawStart = rawCursor
                }
                rawCursor += rLen
                convCursor += cLen
                if rawStart != nil && convCursor >= targetEnd {
                    rawEnd = rawCursor
                    break
                }
            }
        } else {
            for rCh in rawChars {
                let rStr = String(rCh)
                let rLen = rStr.utf16.count
                let cLen = scriptMode.convert(rStr).utf16.count
                if rawStart == nil && convCursor + cLen > targetStart {
                    rawStart = rawCursor
                }
                rawCursor += rLen
                convCursor += cLen
                if rawStart != nil && convCursor >= targetEnd {
                    rawEnd = rawCursor
                    break
                }
            }
        }

        guard let start = rawStart, let end = rawEnd, end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// Maps a UTF-16 prefix offset in `rawText` to its UTF-16 offset in `convertedText` without slicing mid-surrogate.
    private static func mapRawOffsetToConverted(
        rawUTF16Offset: Int,
        rawText: String,
        convertedText: String,
        scriptMode: ChineseScriptMode
    ) -> Int {
        guard rawUTF16Offset > 0 else { return 0 }
        if scriptMode == .original && rawText == convertedText {
            return min(rawUTF16Offset, (convertedText as NSString).length)
        }
        let rawChars = Array(rawText)
        let convChars = Array(convertedText)
        var rawCursor = 0
        var convCursor = 0
        if rawChars.count == convChars.count {
            for (rCh, cCh) in zip(rawChars, convChars) {
                if rawCursor >= rawUTF16Offset { return convCursor }
                let rLen = String(rCh).utf16.count
                let cLen = String(cCh).utf16.count
                if rawCursor + rLen > rawUTF16Offset { return convCursor }
                rawCursor += rLen
                convCursor += cLen
            }
        } else {
            for rCh in rawChars {
                if rawCursor >= rawUTF16Offset { return convCursor }
                let rStr = String(rCh)
                let rLen = rStr.utf16.count
                let cLen = scriptMode.convert(rStr).utf16.count
                if rawCursor + rLen > rawUTF16Offset { return convCursor }
                rawCursor += rLen
                convCursor += cLen
            }
        }
        return convCursor
    }

    private static func resolvePostPipelinePosition(
        match: InBookSearchMatch,
        displayedParagraphs: [Paragraph],
        scriptMode: ChineseScriptMode
    ) -> ChapterBodyPosition? {
        guard !displayedParagraphs.isEmpty else { return nil }
        let convNeedle = scriptMode.convert(match.needle)

        func localOffset(in paragraphText: String) -> Int? {
            let ns = paragraphText as NSString
            if paragraphText == match.paragraphText,
               isValidNSRange(match.localHitRange, in: ns),
               ns.compare(convNeedle, options: [.caseInsensitive, .diacriticInsensitive], range: match.localHitRange) == .orderedSame {
                return match.localHitRange.location
            }
            if let nth = nthOccurrence(of: convNeedle, occurrence: match.paragraphOccurrence, in: paragraphText) {
                return nth
            }
            return nearestOccurrence(of: convNeedle, in: paragraphText, near: max(0, match.localHitRange.location))
        }

        if displayedParagraphs.indices.contains(match.bodyParagraphIndex) {
            let candidate = displayedParagraphs[match.bodyParagraphIndex].text
            if candidate == match.paragraphText, let offset = localOffset(in: candidate) {
                return ChapterBodyPosition(paragraphIndex: match.bodyParagraphIndex, localUTF16Offset: offset)
            }
            if let exactIdx = displayedParagraphs.firstIndex(where: { $0.text == match.paragraphText }),
               let offset = localOffset(in: displayedParagraphs[exactIdx].text) {
                return ChapterBodyPosition(paragraphIndex: exactIdx, localUTF16Offset: offset)
            }
            if let offset = localOffset(in: candidate) {
                return ChapterBodyPosition(paragraphIndex: match.bodyParagraphIndex, localUTF16Offset: offset)
            }
            return ChapterBodyPosition(paragraphIndex: match.bodyParagraphIndex, localUTF16Offset: 0)
        }

        if let exactIdx = displayedParagraphs.firstIndex(where: { $0.text == match.paragraphText }) {
            let offset = localOffset(in: displayedParagraphs[exactIdx].text) ?? 0
            return ChapterBodyPosition(paragraphIndex: exactIdx, localUTF16Offset: offset)
        }
        return ChapterBodyPosition(paragraphIndex: displayedParagraphs.count - 1, localUTF16Offset: 0)
    }

    private static func resolveSmartFormattedPosition(
        replaced: ReplaceRuleEngine.TrackedResult,
        cleanedParagraphs: [Paragraph],
        displayedParagraphs: [Paragraph],
        match: InBookSearchMatch,
        scriptMode: ChineseScriptMode,
        smartFormatConfig: WebNovelSmartFormatConfig
    ) -> ChapterBodyPosition? {
        let replacedParagraphs = paragraphs(in: replaced.text)
        guard !replacedParagraphs.isEmpty, !displayedParagraphs.isEmpty else { return nil }

        func formattedParagraphCount(before replacedIdx: Int) -> Int {
            guard replacedIdx > 0 else { return 0 }
            var total = 0
            for idx in 0..<min(replacedIdx, replacedParagraphs.count) {
                let formattedLine = WebNovelSmartFormatter.applyIfEnabled(
                    to: replacedParagraphs[idx].text,
                    config: smartFormatConfig
                )
                total += paragraphs(in: formattedLine).count
            }
            return total
        }

        if replaced.ranges.count == 2, !replaced.ranges[1].wasReplaced {
            let hit = replaced.ranges[1].range
            if let rIdx = replacedParagraphs.firstIndex(where: { $0.range.location <= hit.location && NSMaxRange($0.range) >= NSMaxRange(hit) }) {
                let baseIdx = formattedParagraphCount(before: rIdx)
                let targetFormatted = WebNovelSmartFormatter.applyIfEnabled(
                    to: replacedParagraphs[rIdx].text,
                    config: smartFormatConfig
                )
                let targetSubs = paragraphs(in: targetFormatted)
                if !targetSubs.isEmpty {
                    let rawPrefixLen = max(0, hit.location - replacedParagraphs[rIdx].range.location)
                    let rawPrefix = safeSubstring(
                        of: replacedParagraphs[rIdx].text,
                        nsRange: NSRange(location: 0, length: rawPrefixLen)
                    )
                    let prefixSubs = paragraphs(
                        in: WebNovelSmartFormatter.applyIfEnabled(to: rawPrefix, config: smartFormatConfig)
                    )
                    let approxSub = min(max(0, prefixSubs.count - 1), targetSubs.count - 1)
                    let approxNear = prefixSubs.last.map { scriptMode.convert($0.text).utf16.count } ?? 0
                    let rawHitText = safeSubstring(of: replaced.text, nsRange: hit)
                    let formattedHit = scriptMode.convert(
                        WebNovelSmartFormatter.applyIfEnabled(to: rawHitText, config: smartFormatConfig)
                    ).trimmingCharacters(in: .whitespacesAndNewlines)
                    let needleToFind = formattedHit.isEmpty ? scriptMode.convert(match.needle) : formattedHit

                    var candidateOrder = [approxSub]
                    for sIdx in 0..<targetSubs.count where sIdx != approxSub {
                        candidateOrder.append(sIdx)
                    }
                    for sIdx in candidateOrder {
                        let dispIdx = baseIdx + sIdx
                        guard displayedParagraphs.indices.contains(dispIdx) else { continue }
                        let near = (sIdx == approxSub) ? approxNear : 0
                        if let local = nearestOccurrence(of: needleToFind, in: displayedParagraphs[dispIdx].text, near: near) {
                            return ChapterBodyPosition(paragraphIndex: dispIdx, localUTF16Offset: local)
                        }
                    }
                }
            }
        }

        let mapped = replaced.ranges[0].range
        let overlapping = mapped.length > 0 ? replacedParagraphs.firstIndex {
            $0.range.location < NSMaxRange(mapped) && NSMaxRange($0.range) > mapped.location
        } : nil
        let rIdx = overlapping ?? replacedParagraphs.firstIndex { NSMaxRange($0.range) > mapped.location } ?? (replacedParagraphs.count - 1)
        let dispIdx = min(max(0, formattedParagraphCount(before: rIdx)), displayedParagraphs.count - 1)
        return ChapterBodyPosition(paragraphIndex: dispIdx, localUTF16Offset: 0)
    }

    private static func nthOccurrence(of needle: String, occurrence: Int, in text: String) -> Int? {
        guard !needle.isEmpty, occurrence >= 0 else { return nil }
        let string = text as NSString
        var start = 0
        var seen = 0
        while start < string.length {
            let hit = string.range(
                of: needle,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: NSRange(location: start, length: string.length - start)
            )
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            if seen == occurrence {
                return hit.location
            }
            seen += 1
            start = NSMaxRange(hit)
        }
        return nil
    }

    private static func nearestOccurrence(of needle: String, in text: String, near offset: Int) -> Int? {
        guard !needle.isEmpty else { return nil }
        let string = text as NSString
        var start = 0
        var closest: Int?
        while start < string.length {
            let hit = string.range(
                of: needle,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: NSRange(location: start, length: string.length - start)
            )
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            if closest == nil || abs(hit.location - offset) < abs(closest! - offset) { closest = hit.location }
            start = NSMaxRange(hit)
        }
        return closest
    }
}
