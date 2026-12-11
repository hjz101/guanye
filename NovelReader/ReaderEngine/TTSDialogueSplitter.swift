import Foundation

enum TTSDialogueRole: String, Equatable, Sendable {
    case narration
    case dialogue
}

/// One ordered piece of a paragraph, spoken in one voice.
struct TTSDialogueSegment: Equatable, Sendable {
    let role: TTSDialogueRole
    let text: String
    let speakerName: String?

    init(role: TTSDialogueRole, text: String, speakerName: String? = nil) {
        self.role = role
        self.text = text
        self.speakerName = speakerName
    }
}

/// Splits a paragraph into narration and quoted-dialogue pieces.
///
/// Paragraphs stay the unit that progress, previous/next and the lock screen are anchored to; segments
/// are a sub-level order only, so a paragraph that becomes 5 segments still advances as one paragraph.
enum TTSDialogueSplitter {
    /// Segments for `text`, or `nil` when the paragraph would not gain anything from two voices.
    ///
    /// Narration-only paragraphs keep the original path. A single dialogue segment still needs its
    /// configured dialogue voice, even when there is no surrounding narration.
    static func segments(in text: String) -> [TTSDialogueSegment]? {
        let ranges = TextPaginator.dialogueRanges(in: text)
        guard !ranges.isEmpty else { return nil }

        var segments: [TTSDialogueSegment] = []
        var cursor = text.startIndex
        for range in ranges {
            // `dialogueRanges` is non-overlapping and ascending, but a defensive guard keeps a future
            // regex change from producing a reversed substring and trapping.
            guard range.lowerBound >= cursor else { continue }
            append(.narration, String(text[cursor..<range.lowerBound]), speaker: nil, into: &segments)
            append(.dialogue, String(text[range]), speaker: nil, into: &segments)
            cursor = range.upperBound
        }
        append(.narration, String(text[cursor...]), speaker: nil, into: &segments)

        guard segments.contains(where: { $0.role == .dialogue }) else { return nil }
        return segments
    }

    /// Multi-character theater splitter that attributes each quoted dialogue segment to a speaker
    /// inferred from surrounding narration cues and known character names.
    static func attributedSegments(
        in text: String,
        knownCharacters: [String] = []
    ) -> [TTSDialogueSegment]? {
        let ranges = TextPaginator.dialogueRanges(in: text)
        guard !ranges.isEmpty else { return nil }

        var segments: [TTSDialogueSegment] = []
        var cursor = text.startIndex
        var lastSpeaker: String? = nil

        for (idx, range) in ranges.enumerated() {
            guard range.lowerBound >= cursor else { continue }
            let beforeText = String(text[cursor..<range.lowerBound])
            let afterUpper = (idx + 1 < ranges.count) ? ranges[idx + 1].lowerBound : text.endIndex
            let afterText = String(text[range.upperBound..<afterUpper])

            let inferred = TTSMultiCharacterCastStore.inferSpeaker(
                before: beforeText,
                after: afterText,
                knownCharacters: knownCharacters
            )
            let resolvedSpeaker = inferred.name ?? lastSpeaker
            if let name = inferred.name {
                lastSpeaker = name
            }

            append(.narration, beforeText, speaker: nil, into: &segments)
            append(.dialogue, String(text[range]), speaker: resolvedSpeaker, into: &segments)
            cursor = range.upperBound
        }
        append(.narration, String(text[cursor...]), speaker: nil, into: &segments)

        guard segments.contains(where: { $0.role == .dialogue }) else { return nil }
        return segments
    }

    /// Drops pieces that carry no speakable character, e.g. the `。` left between two quotes.
    ///
    /// A whitespace-only or punctuation-only piece would open an utterance that produces silence, and
    /// for a remote engine it would also spend a synthesis request on it.
    private static func append(
        _ role: TTSDialogueRole,
        _ raw: String,
        speaker: String?,
        into segments: inout [TTSDialogueSegment]
    ) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: isSpeakable) else { return }
        segments.append(TTSDialogueSegment(role: role, text: text, speakerName: speaker))
    }

    private static func isSpeakable(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.isSymbol
    }

    /// Total quote characters of `text`, used by the settings preview to show what will be split.
    static func dialogueCount(in text: String) -> Int {
        TextPaginator.dialogueRanges(in: text).count
    }
}
