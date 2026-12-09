import Foundation

enum BookmarkPositionKind: String, Codable, Sendable, CaseIterable {
    case textUTF16
    case ttsParagraph
    case audioSeconds

    var label: String {
        switch self {
        case .textUTF16: "正文位置"
        case .ttsParagraph: "朗读段落"
        case .audioSeconds: "音频秒数"
        }
    }
}

struct TXTSourceAnchor: Hashable, Sendable {
    let absoluteUTF8: Int
    let positionKind: BookmarkPositionKind
    /// A source character at this byte is different from an explicit end
    /// boundary at the same byte after that character has been removed.
    var isEndBoundary: Bool = false
    /// Only populated after an explicit choice in this immutable directory preview.
    /// This also permits selecting text produced by a non-invertible replacement.
    var confirmedChapter: Int? = nil
    var confirmedParagraph: Int? = nil
}

/// UTF-16 indices carry source UTF-8 provenance through provider cleanup,
/// whole-chapter replacements and conversion. Repeated occurrences stay distinct.
struct TXTSourceMap: Sendable {
    struct Paragraph: Sendable {
        let text: String
        let range: NSRange
        let absoluteUTF8: Int?
    }
    let chapter: ChapterMeta
    let text: String
    let provenance: [Int]
    let paragraphs: [Paragraph]
    /// The boundary immediately after the last surviving source scalar. A
    /// generated suffix has no such boundary; chapter end is not a substitute.
    private let sourceEndUTF8: Int?

    init(data: Data, chapter: ChapterMeta, rules: [ReplaceRuleSnapshot], bookTitle: String, scriptMode: ChineseScriptMode,
         cancellation: TXTScanCancellation = TXTScanCancellation(), deadline: TimeInterval = .greatestFiniteMagnitude) throws {
        func check() throws {
            if cancellation.isCancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw TXTRepairError.timedOut }
        }
        try check()
        let start = Int(chapter.byteOffset)
        guard start >= 0, chapter.byteLength >= 0, start <= data.count, chapter.byteLength <= data.count - start,
              let raw = String(data: data.subdata(in: start..<(start + chapter.byteLength)), encoding: .utf8) else { throw TXTRepairError.invalidDirectory }
        self.chapter = chapter
        var source = ChapterBodyText.paragraphs(in: raw)
        if source.first?.text == chapter.title.trimmingCharacters(in: .whitespaces) { source.removeFirst() }
        var body = source.map { $0.text }.joined(separator: "\n")
        var map: [Int] = []
        var cursor = raw.utf8.startIndex
        var sourceByte = start
        for (index, paragraph) in source.enumerated() {
            try check()
            guard let range = Range(paragraph.range, in: raw),
                  let target = range.lowerBound.samePosition(in: raw.utf8) else { throw TXTRepairError.invalidDirectory }
            sourceByte += raw.utf8.distance(from: cursor, to: target)
            cursor = target
            var byte = sourceByte
            for (scalarIndex, scalar) in paragraph.text.unicodeScalars.enumerated() {
                if scalarIndex.isMultiple(of: 1024) { try check() }
                map.append(contentsOf: repeatElement(byte, count: scalar.utf16.count))
                byte += scalar.utf8.count
            }
            if index + 1 < source.count { map.append(byte) }
        }
        if body.isEmpty {
            body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let range = (raw as NSString).range(of: body, options: .literal)
            var byte = start + (raw as NSString).substring(to: range.location == NSNotFound ? 0 : range.location).utf8.count
            map = []
            for (scalarIndex, scalar) in body.unicodeScalars.enumerated() {
                if scalarIndex.isMultiple(of: 1024) { try check() }
                map.append(contentsOf: repeatElement(byte, count: scalar.utf16.count))
                byte += scalar.utf8.count
            }
        }
        let stripped = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: chapter.title, content: body)
        if stripped != body {
            if let first = ChapterBodyText.paragraphs(in: body).first {
                let end = min(map.count, NSMaxRange(first.range) + (NSMaxRange(first.range) < map.count ? 1 : 0))
                map.removeSubrange(first.range.location..<end)
            }
            body = stripped
        }
        for rule in rules where rule.isEnabled && !rule.pattern.isEmpty && ReplaceRuleEngine.matchesScope(rule.scope, bookTitle: bookTitle) {
            try check()
            let before = body as NSString
            let regex = rule.isRegex ? try? NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines]) : nil
            var replacements: [(NSRange, String)] = []
            if let regex {
                regex.enumerateMatches(in: body, options: [.reportProgress, .reportCompletion], range: NSRange(location: 0, length: before.length)) { hit, _, stop in
                    if cancellation.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { stop.pointee = true; return }
                    if let hit { replacements.append((hit.range, regex.replacementString(for: hit, in: body, offset: 0, template: rule.replacement))) }
                }
                try check()
            } else if !rule.isRegex {
                var offset = 0
                while offset < before.length {
                    try check()
                    let range = before.range(of: rule.pattern, range: NSRange(location: offset, length: before.length - offset))
                    guard range.location != NSNotFound, range.length > 0 else { break }
                    replacements.append((range, rule.replacement))
                    offset = NSMaxRange(range)
                }
            }
            let replacedBody = NSMutableString(string: body)
            for (range, replacement) in replacements.reversed() {
                try check()
                if before.substring(with: range) == replacement { continue }
                // Generated text has no unique inverse character. It must be
                // confirmed by paragraph rather than silently taking its first copy.
                map.replaceSubrange(range.location..<NSMaxRange(range), with: repeatElement(-1, count: replacement.utf16.count))
                replacedBody.replaceCharacters(in: range, with: replacement)
            }
            body = replacedBody as String
        }
        let converted = scriptMode.convert(body)
        if scriptMode != .original && converted != body {
            var charCache: [Character: String] = [:]
            var convertedMap: [Int] = []
            convertedMap.reserveCapacity(converted.utf16.count)
            var pieces = ""
            pieces.reserveCapacity(converted.utf8.count)
            var utf16 = 0
            for (idx, character) in body.enumerated() {
                if idx.isMultiple(of: 1024) { try check() }
                let output: String
                if let cached = charCache[character] {
                    output = cached
                } else {
                    let convertedChar = scriptMode.convert(String(character))
                    charCache[character] = convertedChar
                    output = convertedChar
                }
                pieces += output
                let origin = utf16 < map.count ? map[utf16] : -1
                convertedMap.append(contentsOf: repeatElement(origin, count: output.utf16.count))
                utf16 += character.utf16.count
            }
            // Context-dependent transliteration cannot be inverted by guessing.
            map = pieces == converted ? convertedMap : Array(repeating: -1, count: converted.utf16.count)
        }
        text = converted
        provenance = map
        if let last = map.last, last >= 0, last < data.count {
            let firstByte = data[last]
            let scalarLength = firstByte < 0x80 ? 1 : (firstByte < 0xE0 ? 2 : (firstByte < 0xF0 ? 3 : 4))
            sourceEndUTF8 = last + scalarLength
        } else { sourceEndUTF8 = nil }
        paragraphs = ChapterBodyText.paragraphs(in: converted).map { paragraph in
            let byte = map.dropFirst(paragraph.range.location).prefix(paragraph.range.length).first(where: { $0 >= 0 })
            return Paragraph(text: paragraph.text, range: paragraph.range, absoluteUTF8: byte)
        }
    }

    func anchor(paragraphIndex: Int, kind: BookmarkPositionKind) -> TXTSourceAnchor? {
        if kind == .ttsParagraph && paragraphIndex == 0 { return TXTSourceAnchor(absoluteUTF8: Int(chapter.byteOffset), positionKind: kind) }
        let index = paragraphIndex - (kind == .ttsParagraph ? 1 : 0)
        guard paragraphs.indices.contains(index), let byte = paragraphs[index].absoluteUTF8 else { return nil }
        return TXTSourceAnchor(absoluteUTF8: byte, positionKind: kind)
    }

    func anchor(bodyUTF16Offset: Int, kind: BookmarkPositionKind = .textUTF16) -> TXTSourceAnchor? {
        guard bodyUTF16Offset >= 0, bodyUTF16Offset <= provenance.count else { return nil }
        if bodyUTF16Offset == provenance.count {
            return sourceEndUTF8.map { TXTSourceAnchor(absoluteUTF8: $0, positionKind: kind, isEndBoundary: true) }
        }
        let byte = provenance[bodyUTF16Offset]
        return byte >= 0 ? TXTSourceAnchor(absoluteUTF8: byte, positionKind: kind) : nil
    }

    func position(for anchor: TXTSourceAnchor) -> ChapterBodyPosition? {
        guard !paragraphs.isEmpty else { return nil }
        if anchor.confirmedChapter != nil || anchor.confirmedParagraph != nil {
            guard anchor.confirmedChapter == chapter.index, let paragraph = anchor.confirmedParagraph, paragraphs.indices.contains(paragraph) else { return nil }
            return ChapterBodyPosition(paragraphIndex: paragraph, localUTF16Offset: 0)
        }
        // A later/earlier surviving character is not evidence for a removed
        // position. Only exact provenance or its known end boundary is safe.
        guard let index = provenance.firstIndex(of: anchor.absoluteUTF8)
                ?? (anchor.isEndBoundary && anchor.absoluteUTF8 == sourceEndUTF8 ? provenance.count : nil),
              let paragraphIndex = paragraphs.firstIndex(where: { $0.range.contains(index) })
                ?? paragraphs.lastIndex(where: { NSMaxRange($0.range) == index }) else { return nil }
        let paragraph = paragraphs[paragraphIndex]
        return ChapterBodyPosition(paragraphIndex: paragraphIndex,
            localUTF16Offset: min(paragraph.range.length, max(0, index - paragraph.range.location)))
    }
}
