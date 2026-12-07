import Foundation

enum TTSDialogueRole: String, Equatable, Sendable {
    case narration
    case dialogue
}

/// One ordered piece of a paragraph, spoken in one voice.
struct TTSDialogueSegment: Equatable, Sendable {
    let role: TTSDialogueRole
    let text: String
}

/// Splits a paragraph into narration and quoted-dialogue pieces.
///
/// Paragraphs stay the unit that progress, previous/next and the lock screen are anchored to; segments
/// are a sub-level order only, so a paragraph that becomes 5 segments still advances as one paragraph.
enum TTSDialogueSplitter {
    /// Segments for `text`, or `nil` when the paragraph would not gain anything from two voices.
    ///
    /// Returning nil for a single-voice paragraph keeps the caller on the original path, so enabling the
    /// feature never changes how a paragraph without dialogue is spoken or cached.
    static func segments(in text: String) -> [TTSDialogueSegment]? {
        let ranges = TextPaginator.dialogueRanges(in: text)
        guard !ranges.isEmpty else { return nil }

        var segments: [TTSDialogueSegment] = []
        var cursor = text.startIndex
        for range in ranges {
            // `dialogueRanges` is non-overlapping and ascending, but a defensive guard keeps a future
            // regex change from producing a reversed substring and trapping.
            guard range.lowerBound >= cursor else { continue }
            append(.narration, String(text[cursor..<range.lowerBound]), into: &segments)
            append(.dialogue, String(text[range]), into: &segments)
            cursor = range.upperBound
        }
        append(.narration, String(text[cursor...]), into: &segments)

        guard segments.contains(where: { $0.role == .dialogue }) else { return nil }
        guard segments.count > 1 else { return nil }
        return segments
    }

    /// Drops pieces that carry no speakable character, e.g. the `。` left between two quotes.
    ///
    /// A whitespace-only or punctuation-only piece would open an utterance that produces silence, and
    /// for a remote engine it would also spend a synthesis request on it.
    private static func append(_ role: TTSDialogueRole, _ raw: String, into segments: inout [TTSDialogueSegment]) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: isSpeakable) else { return }
        segments.append(TTSDialogueSegment(role: role, text: text))
    }

    private static func isSpeakable(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.isSymbol
    }

    /// Total quote characters of `text`, used by the settings preview to show what will be split.
    static func dialogueCount(in text: String) -> Int {
        TextPaginator.dialogueRanges(in: text).count
    }
}
