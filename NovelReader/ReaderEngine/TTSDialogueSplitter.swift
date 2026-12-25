import Foundation

enum TTSDialogueRole: String, Equatable, Sendable {
    case narration
    case dialogue
}

/// Subtle delivery cue inferred from narration verbs and punctuation around a quoted line.
enum TTSDialogueEmotionCue: String, Equatable, Sendable, CaseIterable {
    case neutral
    case whisper
    case angry
    case cheerful
    case sad
    case tense

    nonisolated var rateScale: Double {
        switch self {
        case .neutral: return 1.0
        case .whisper: return 0.92
        case .angry: return 1.08
        case .cheerful: return 1.05
        case .sad: return 0.90
        case .tense: return 1.06
        }
    }

    nonisolated var pitchScale: Float {
        switch self {
        case .neutral: return 1.0
        case .whisper: return 0.97
        case .angry: return 1.06
        case .cheerful: return 1.05
        case .sad: return 0.95
        case .tense: return 1.04
        }
    }

    nonisolated var volumeScale: Float {
        switch self {
        case .neutral: return 1.0
        case .whisper: return 0.86
        case .angry: return 1.0
        case .cheerful: return 1.0
        case .sad: return 0.94
        case .tense: return 1.0
        }
    }

    nonisolated var badgeLabel: String? {
        switch self {
        case .neutral: return nil
        case .whisper: return "轻声"
        case .angry: return "怒喝"
        case .cheerful: return "欢快"
        case .sad: return "悲叹"
        case .tense: return "急切"
        }
    }

    nonisolated static func infer(dialogue: String, before: String, after: String) -> TTSDialogueEmotionCue {
        let context = String(before.suffix(24)) + " " + String(after.prefix(24))
        let angryCues = ["怒道", "怒喝", "怒吼", "咆哮", "暴怒", "冷喝", "厉声", "喝道", "大骂", "咬牙切齿", "拍案"]
        if angryCues.contains(where: { context.contains($0) }) { return .angry }

        let whisperCues = ["轻声", "低声", "低语", "耳语", "呢喃", "喃喃", "小声", "悄悄", "窃窃私语", "压低声音"]
        if whisperCues.contains(where: { context.contains($0) }) { return .whisper }

        let sadCues = ["哽咽", "泣声", "哭道", "悲伤", "叹息", "叹道", "长叹", "黯然", "凄然", "苦笑", "泪流"]
        if sadCues.contains(where: { context.contains($0) }) { return .sad }

        let cheerfulCues = ["大笑", "笑道", "微笑", "欢呼", "欣喜", "喜道", "乐道", "调侃", "打趣", "哈哈"]
        if cheerfulCues.contains(where: { context.contains($0) }) { return .cheerful }

        let tenseCues = ["惊呼", "急声", "急道", "惊道", "骇然", "厉喝", "警惕", "沉声", "慌忙", "大喊", "喊道"]
        if tenseCues.contains(where: { context.contains($0) }) { return .tense }

        if dialogue.contains("？！") || dialogue.contains("?!") || dialogue.filter({ $0 == "！" || $0 == "!" }).count >= 2 {
            return .tense
        }
        return .neutral
    }
}

/// One ordered piece of a paragraph, spoken in one voice.
struct TTSDialogueSegment: Equatable, Sendable {
    let role: TTSDialogueRole
    let text: String
    let speakerName: String?
    let emotion: TTSDialogueEmotionCue

    init(
        role: TTSDialogueRole,
        text: String,
        speakerName: String? = nil,
        emotion: TTSDialogueEmotionCue = .neutral
    ) {
        self.role = role
        self.text = text
        self.speakerName = speakerName
        self.emotion = emotion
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
        for (idx, range) in ranges.enumerated() {
            // `dialogueRanges` is non-overlapping and ascending, but a defensive guard keeps a future
            // regex change from producing a reversed substring and trapping.
            guard range.lowerBound >= cursor else { continue }
            let beforeText = String(text[cursor..<range.lowerBound])
            let afterUpper = (idx + 1 < ranges.count) ? ranges[idx + 1].lowerBound : text.endIndex
            let afterText = String(text[range.upperBound..<afterUpper])
            let line = String(text[range])
            let emotion = TTSDialogueEmotionCue.infer(dialogue: line, before: beforeText, after: afterText)
            append(.narration, beforeText, speaker: nil, emotion: .neutral, into: &segments)
            append(.dialogue, line, speaker: nil, emotion: emotion, into: &segments)
            cursor = range.upperBound
        }
        append(.narration, String(text[cursor...]), speaker: nil, emotion: .neutral, into: &segments)

        guard segments.contains(where: { $0.role == .dialogue }) else { return nil }
        return segments
    }

    /// Multi-character theater splitter that attributes each quoted dialogue segment to a speaker
    /// inferred from surrounding narration cues and known character names.
    ///
    /// Also folds ultra-short micro-replies (<= `minDialogueChars` speakable chars when adjacent
    /// to narration) and merges consecutive same-voice segments to cut remote TTS roundtrips.
    static func attributedSegments(
        in text: String,
        knownCharacters: [String] = [],
        minDialogueChars: Int = 4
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

            let dialogueText = String(text[range])
            let emotion = TTSDialogueEmotionCue.infer(dialogue: dialogueText, before: beforeText, after: afterText)
            append(.narration, beforeText, speaker: nil, emotion: .neutral, into: &segments)
            append(.dialogue, dialogueText, speaker: resolvedSpeaker, emotion: emotion, into: &segments)
            cursor = range.upperBound
        }
        append(.narration, String(text[cursor...]), speaker: nil, emotion: .neutral, into: &segments)

        let coalesced = coalesceMicroSegments(segments, minDialogueChars: minDialogueChars)
        guard coalesced.contains(where: { $0.role == .dialogue }) else { return nil }
        return coalesced
    }

    /// Folds ultra-short interjections (e.g. “是。” / “好。”) into adjacent narration when narration
    /// is present, and merges adjacent segments sharing the exact same `(role, speakerName)`.
    static func coalesceMicroSegments(
        _ raw: [TTSDialogueSegment],
        minDialogueChars: Int = 4
    ) -> [TTSDialogueSegment] {
        guard raw.count > 1 else { return raw }
        let hasNarration = raw.contains { $0.role == .narration }
        var normalized: [TTSDialogueSegment] = []
        normalized.reserveCapacity(raw.count)

        for seg in raw {
            let effectiveRole: TTSDialogueRole
            let effectiveSpeaker: String?
            let effectiveEmotion: TTSDialogueEmotionCue
            if hasNarration && minDialogueChars > 0 && seg.role == .dialogue {
                let speakableCount = seg.text.filter(isSpeakable).count
                if speakableCount <= minDialogueChars {
                    effectiveRole = .narration
                    effectiveSpeaker = nil
                    effectiveEmotion = .neutral
                } else {
                    effectiveRole = seg.role
                    effectiveSpeaker = seg.speakerName
                    effectiveEmotion = seg.emotion
                }
            } else {
                effectiveRole = seg.role
                effectiveSpeaker = seg.speakerName
                effectiveEmotion = seg.role == .dialogue ? seg.emotion : .neutral
            }

            if let prev = normalized.last,
               prev.role == effectiveRole,
               prev.speakerName == effectiveSpeaker,
               prev.emotion == effectiveEmotion {
                normalized[normalized.count - 1] = TTSDialogueSegment(
                    role: effectiveRole,
                    text: prev.text + seg.text,
                    speakerName: effectiveSpeaker,
                    emotion: effectiveEmotion
                )
            } else {
                normalized.append(TTSDialogueSegment(
                    role: effectiveRole,
                    text: seg.text,
                    speakerName: effectiveSpeaker,
                    emotion: effectiveEmotion
                ))
            }
        }
        return normalized
    }

    /// Computes a quantized effective rate incorporating optional dialogue emotion modulation so
    /// playback, rolling prefetch, and offline disk caching share identical cache keys.
    nonisolated static func effectiveRate(
        baseRate: Double,
        emotion: TTSDialogueEmotionCue,
        emotionEnabled: Bool
    ) -> Double {
        let raw = emotionEnabled ? (baseRate * emotion.rateScale) : baseRate
        let clamped = min(max(raw, 0.5), 2.0)
        return (clamped * 100).rounded() / 100
    }

    /// Drops pieces that carry no speakable character, e.g. the `。` left between two quotes.
    ///
    /// A whitespace-only or punctuation-only piece would open an utterance that produces silence, and
    /// for a remote engine it would also spend a synthesis request on it.
    private static func append(
        _ role: TTSDialogueRole,
        _ raw: String,
        speaker: String?,
        emotion: TTSDialogueEmotionCue,
        into segments: inout [TTSDialogueSegment]
    ) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: isSpeakable) else { return }
        segments.append(TTSDialogueSegment(role: role, text: text, speakerName: speaker, emotion: emotion))
    }

    private static func isSpeakable(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.isSymbol
    }

    /// Total quote characters of `text`, used by the settings preview to show what will be split.
    static func dialogueCount(in text: String) -> Int {
        TextPaginator.dialogueRanges(in: text).count
    }
}
