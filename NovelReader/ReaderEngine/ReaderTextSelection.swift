import Foundation

/// A UTF-16 range inside the currently rendered page's attributed string.
struct ReaderTextSelection: Equatable, Sendable {
    /// Lower bound, always <= upper bound and inside the page string.
    var start: Int
    var end: Int

    init(start: Int, end: Int) {
        self.start = min(start, end)
        self.end = max(start, end)
    }

    var isEmpty: Bool { start == end }

    /// Clamps a stale range after a re-render so a highlight never points past the new page text.
    func clamped(to length: Int) -> ReaderTextSelection {
        guard length > 0 else { return ReaderTextSelection(start: 0, end: 0) }
        return ReaderTextSelection(start: min(max(0, start), length), end: min(max(0, end), length))
    }
}

/// Pure text operations behind word selection. CoreText only supplies the tapped UTF-16 index;
/// everything here is independent of layout so it can be unit-tested.
enum ReaderTextSelectionResolver {
    /// Character classes used to decide where a "word" starts and ends.
    private static func isBoundary(_ scalar: Unicode.Scalar) -> Bool {
        // Whitespace, punctuation and symbols split a word. CJK ideographs, letters and digits don't,
        // so a double-tap on a Chinese sentence selects a contiguous run rather than one character.
        if scalar.properties.isWhitespace { return true }
        if CharacterSet.punctuationCharacters.contains(scalar) { return true }
        if CharacterSet.symbols.contains(scalar) { return true }
        return false
    }

    /// Expands an index to the word under it, handling CJK runs and Latin words alike.
    static func wordRange(at index: Int, in text: String) -> ReaderTextSelection {
        let scalars = Array(text.unicodeScalars)
        let utf16 = Array(text.utf16)
        let clamped = min(max(0, index), max(0, utf16.count - 1))
        guard utf16.count > 0 else { return ReaderTextSelection(start: 0, end: 0) }

        // Map a UTF-16 index to its unicode-scalar index so a supplementary character is never cut.
        var scalarIndex = 0
        var utf16Cursor = 0
        while scalarIndex < scalars.count, utf16Cursor + scalars[scalarIndex].utf16.count <= clamped {
            utf16Cursor += scalars[scalarIndex].utf16.count
            scalarIndex += 1
        }

        var lower = scalarIndex
        while lower > 0, !isBoundary(scalars[lower - 1]) { lower -= 1 }
        var upper = scalarIndex
        while upper < scalars.count, !isBoundary(scalars[upper]) { upper += 1 }

        func utf16Offset(ofScalar scalarPosition: Int) -> Int {
            scalars.prefix(scalarPosition).reduce(0) { $0 + $1.utf16.count }
        }
        return ReaderTextSelection(start: utf16Offset(ofScalar: lower), end: utf16Offset(ofScalar: upper))
    }

    /// Extracts the selected substring with a safe UTF-16 offset conversion.
    static func selectedText(in text: String, range: ReaderTextSelection) -> String {
        let utf16 = Array(text.utf16)
        let safe = range.clamped(to: utf16.count)
        guard safe.start < safe.end else { return "" }
        // Build from scalars so a range ending mid-emoji never produces a broken string.
        var result = ""
        var utf16Cursor = 0
        for scalar in text.unicodeScalars {
            let next = utf16Cursor + scalar.utf16.count
            if utf16Cursor >= safe.start, next <= safe.end { result.unicodeScalars.append(scalar) }
            utf16Cursor = next
            if utf16Cursor >= safe.end { break }
        }
        return result
    }

    /// A short window of plain text before and after the selection, for the "AI 解释" prompt.
    static func context(in text: String, around range: ReaderTextSelection, radius: Int = 60) -> String {
        let utf16 = Array(text.utf16)
        let safe = range.clamped(to: utf16.count)
        let lower = max(0, safe.start - radius)
        let upper = min(utf16.count, safe.end + radius)
        let before = selectedText(in: text, range: ReaderTextSelection(start: lower, end: safe.start))
        let selected = selectedText(in: text, range: safe)
        let after = selectedText(in: text, range: ReaderTextSelection(start: safe.end, end: upper))
        return "\(before)【选中：\(selected)】\(after)"
    }

    /// Returns true when an attributed run belongs to an inline paragraph comment badge,
    /// embedded hot/god comment, or chapter comment bar that must never enter selection or AI prompts.
    static func isCommentAttributes(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        attributes[.novelCommentAnchorID] != nil
            || attributes[.novelCommentBubbleKind] != nil
            || attributes[.novelCommentBubblePayload] != nil
    }

    /// Strips all embedded comment runs (`.novelCommentAnchorID` / `.novelCommentBubbleKind`) from an
    /// attributed page string and maps a UTF-16 `NSRange` onto the stripped plain string.
    static func stripCommentRuns(
        from attributedText: NSAttributedString,
        mapping rawRange: NSRange
    ) -> (text: String, range: NSRange) {
        let totalLength = attributedText.length
        guard totalLength > 0 else {
            return ("", NSRange(location: 0, length: 0))
        }
        let rawStart = min(max(0, rawRange.location), totalLength)
        let rawSpan = max(0, rawRange.length)
        let rawEnd = min(max(rawStart, rawStart + rawSpan), totalLength)
        let nsString = attributedText.string as NSString

        var cleanText = ""
        cleanText.reserveCapacity(totalLength)
        var mappedStart = 0
        var mappedEnd = 0

        attributedText.enumerateAttributes(
            in: NSRange(location: 0, length: totalLength),
            options: []
        ) { attributes, runRange, _ in
            guard runRange.length > 0, !isCommentAttributes(attributes) else { return }
            let runStart = runRange.location
            let runEnd = runRange.location + runRange.length
            mappedStart += max(0, min(runEnd, rawStart) - runStart)
            mappedEnd += max(0, min(runEnd, rawEnd) - runStart)
            cleanText.append(nsString.substring(with: runRange))
        }

        return (
            cleanText,
            NSRange(location: mappedStart, length: max(0, mappedEnd - mappedStart))
        )
    }

    /// Strips all embedded comment runs and maps a `ReaderTextSelection` onto the stripped plain string.
    static func stripCommentRuns(
        from attributedText: NSAttributedString,
        mapping rawSelection: ReaderTextSelection
    ) -> (text: String, range: ReaderTextSelection) {
        let rawNSRange = NSRange(
            location: max(0, rawSelection.start),
            length: max(0, rawSelection.end - max(0, rawSelection.start))
        )
        let stripped = stripCommentRuns(from: attributedText, mapping: rawNSRange)
        return (
            stripped.text,
            ReaderTextSelection(
                start: stripped.range.location,
                end: stripped.range.location + stripped.range.length
            )
        )
    }

    /// Strips all embedded comment runs and maps a hit-tested UTF-16 character index onto the stripped string.
    /// Returns `mappedIndex == nil` when `rawIndex` falls inside an embedded comment badge or hot/chapter comment.
    static func stripCommentRuns(
        from attributedText: NSAttributedString,
        mappingUTF16Offset rawIndex: Int
    ) -> (text: String, mappedIndex: Int?) {
        let totalLength = attributedText.length
        guard totalLength > 0 else { return ("", nil) }
        let nsString = attributedText.string as NSString

        var cleanText = ""
        cleanText.reserveCapacity(totalLength)
        var cleanOffset = 0
        var mappedIndex: Int?

        attributedText.enumerateAttributes(
            in: NSRange(location: 0, length: totalLength),
            options: []
        ) { attributes, runRange, _ in
            guard runRange.length > 0 else { return }
            let runStart = runRange.location
            let runEnd = runRange.location + runRange.length
            if isCommentAttributes(attributes) {
                return
            }
            if rawIndex >= runStart && rawIndex < runEnd {
                mappedIndex = cleanOffset + (rawIndex - runStart)
            }
            cleanText.append(nsString.substring(with: runRange))
            cleanOffset += runRange.length
        }

        return (cleanText, mappedIndex)
    }

    /// Builds a comment-free surrounding excerpt around a raw UTF-16 selection on a rendered attributed page.
    static func context(
        in attributedText: NSAttributedString,
        around rawRange: ReaderTextSelection,
        radius: Int = 60
    ) -> String {
        let stripped = stripCommentRuns(from: attributedText, mapping: rawRange)
        return context(in: stripped.text, around: stripped.range, radius: radius)
    }
}
