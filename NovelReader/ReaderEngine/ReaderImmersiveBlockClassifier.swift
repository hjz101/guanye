import Foundation

/// Emotion-based micro-typography intensity detected from dialogue punctuation (`？！`, `……`).
enum DialogueEmotionVolume: Int, Equatable, Sendable {
    case normal = 0
    /// Exclamation / tense rhetorical questions (`？！`, `!?`, `!!`, `！` at end).
    case intense = 1
    /// Ellipsis / whispered trailing lines (`……`, `...`).
    case whisper = -1
}

/// A single visual sub-segment produced when a paragraph mixes narration and spoken dialogue.
struct DialogueParagraphSegment: Equatable, Sendable {
    let text: String
    let isDialogueBubble: Bool
}

/// Semantic presentation block assigned to a chapter paragraph when Liquid Glass
/// immersive contextual typesetting is active.
enum ReaderImmersiveBlockKind: Equatable, Sendable {
    /// Styled dialogue block (pure dialogue paragraph).
    case dialogueBubble(side: DialogueBubbleSide, speaker: String? = nil, displayText: String)
    /// Mixed narration + styled dialogue segments within one paragraph.
    case mixedDialogue(side: DialogueBubbleSide, speaker: String? = nil, segments: [DialogueParagraphSegment])
    /// Frosted dashed-rim inner monologue / telepathy bubble (`（…）`, `‘…’`, `〈…〉`).
    case thoughtBubble(displayText: String)
    /// System prompt / HUD status card (`【…】`, `[…]`).
    case systemHUDCard(displayText: String)
    /// Formal letter / imperial edict / notice stationery card.
    case letterCard(displayText: String)
    /// Centered classical poetry / couplet / inscription stationery card.
    case poetryCard(displayText: String)
    /// Cinematic fading divider + centered Liquid Glass transition capsule.
    case sceneTransition(label: String?)

    var coreTextTag: String {
        switch self {
        case .dialogueBubble, .mixedDialogue: return "dialogue"
        case .thoughtBubble: return "thought"
        case .systemHUDCard: return "system"
        case .letterCard: return "letter"
        case .poetryCard: return "poetry"
        case .sceneTransition: return "transition"
        }
    }

    var dialogueSpeaker: String? {
        switch self {
        case .dialogueBubble(_, let speaker, _), .mixedDialogue(_, let speaker, _):
            return speaker
        default:
            return nil
        }
    }

    var displayText: String {
        switch self {
        case .dialogueBubble(_, _, let text),
             .thoughtBubble(let text),
             .systemHUDCard(let text),
             .letterCard(let text),
             .poetryCard(let text):
            return text
        case .mixedDialogue(_, _, let segments):
            return segments.map(\.text).joined(separator: "\n")
        case .sceneTransition(let label):
            return label ?? "✦"
        }
    }
}

/// Pure, deterministic classifier shared between CoreText paged mode (`TextPaginator`)
/// and SwiftUI vertical scroll mode (`ReaderParagraphStyler`).
enum ReaderImmersiveBlockClassifier {
    private static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))

    private static let ornamentDividerRegex = try? NSRegularExpression(
        pattern: #"^[\*\-—=·•◇✦☆◆\s]{3,24}$"#,
        options: []
    )

    private static let timeTransitionRegex = try? NSRegularExpression(
        pattern: #"^(次日|翌日|隔日|当夜|是夜|入夜|黎明|清晨|黄昏|傍晚|午后|良久|片刻后|转眼间|与此同时|另一边|另一头|一夜无话|[一二三四五六七八九十百千万两数半\d]+[日天月年载刻时辰]+之?[后前内])[^“”「」『』。！？]{0,8}$"#,
        options: []
    )

    private static let locationTransitionRegex = try? NSRegularExpression(
        pattern: #"^[\u{4E00}-\u{9FFF}]{2,6}[，,·\s]+[\u{4E00}-\u{9FFF}]{2,7}$"#,
        options: []
    )

    private static let letterPrefixes = [
        "圣旨：", "圣旨:", "诏曰：", "诏曰:", "奉天承运", "告示：", "告示:",
        "布告：", "布告:", "书信：", "书信:", "亲启：", "亲启:", "手谕：", "手谕:",
        "奏折：", "奏折:", "契约：", "契约:", "遗书：", "遗书:", "战报：", "战报:",
        "捷报：", "捷报:", "密信：", "密信:", "家书：", "家书:"
    ]

    private static let systemPrefixes = [
        "【系统", "【叮", "【任务", "【公告", "【提示", "【警告", "【属性", "【技能",
        "【成就", "【通知", "【世界公告", "[系统", "[叮", "[任务", "[属性", "[提示"
    ]

    static func detectEmotionVolume(in text: String) -> DialogueEmotionVolume {
        let trimmed = text.trimmingCharacters(in: trimSet)
        guard !trimmed.isEmpty else { return .normal }
        if trimmed.contains("？！") || trimmed.contains("！？") || trimmed.contains("?!") || trimmed.contains("!?")
            || trimmed.contains("！！") || trimmed.contains("!!")
            || trimmed.hasSuffix("！") || trimmed.hasSuffix("！”") || trimmed.hasSuffix("！」") {
            return .intense
        }
        if trimmed.contains("……") || trimmed.contains("...") || trimmed.hasSuffix("…") || trimmed.hasSuffix("…”") {
            return .whisper
        }
        return .normal
    }

    static func classify(
        paragraphs: [String],
        dialogueStyle: DialogueHighlightStyle,
        stripDialogueQuotes: Bool,
        effects: ImmersiveReadingEffectsConfig
    ) -> [ReaderImmersiveBlockKind?] {
        let useDialogue = dialogueStyle.usesBlockContainer
        guard useDialogue || effects.anyEnabled else {
            return Array(repeating: nil, count: paragraphs.count)
        }

        let effectiveStripQuotes = dialogueStyle.supportsStripQuotes && stripDialogueQuotes
        var result: [ReaderImmersiveBlockKind?] = []
        result.reserveCapacity(paragraphs.count)
        var speakerTracker = DialogueSpeakerTracker()
        var pendingSpeakerFromPrevLine: String?

        for raw in paragraphs {
            let trimmed = raw.trimmingCharacters(in: trimSet)
            guard !trimmed.isEmpty else {
                result.append(nil)
                continue
            }

            // 1. Cinematic Scene / Time Transition Divider
            if effects.sceneTransitionDividersEnabled, let transition = matchSceneTransition(trimmed) {
                speakerTracker.resetScene()
                pendingSpeakerFromPrevLine = nil
                result.append(transition)
                continue
            }

            // 2. Speaker-Aware Styled Dialogue Block (standalone or mixed narration+dialogue)
            if useDialogue {
                if let dialogue = TextPaginator.standaloneDialogueText(from: trimmed, stripQuotes: effectiveStripQuotes) {
                    let speaker = pendingSpeakerFromPrevLine
                    pendingSpeakerFromPrevLine = nil
                    let side = speakerTracker.assignSide(forSpeaker: speaker)
                    result.append(.dialogueBubble(side: side, speaker: speaker, displayText: dialogue))
                    continue
                }
                if let segments = extractMixedDialogueSegments(from: trimmed, stripQuotes: effectiveStripQuotes) {
                    let speaker = extractExplicitSpeaker(from: segments) ?? pendingSpeakerFromPrevLine
                    pendingSpeakerFromPrevLine = nil
                    let side = speakerTracker.assignSide(forSpeaker: speaker)
                    if segments.count == 1, segments[0].isDialogueBubble {
                        result.append(.dialogueBubble(side: side, speaker: speaker, displayText: segments[0].text))
                    } else {
                        result.append(.mixedDialogue(side: side, speaker: speaker, segments: segments))
                    }
                    continue
                }
            }

            // Capture speaker hint if a narration line ends with a speech colon (`沈清辞轻声道：`)
            if trimmed.hasSuffix("：") || trimmed.hasSuffix(":") {
                pendingSpeakerFromPrevLine = extractExplicitSpeaker(fromText: trimmed)
            } else {
                pendingSpeakerFromPrevLine = nil
            }
            speakerTracker.noteNonDialogueParagraph()

            // 3. Soft Frosted Thought / Telepathy Bubble
            if effects.thoughtBubblesEnabled,
               let thought = matchThoughtBubble(trimmed, stripOuterDelimiters: stripDialogueQuotes) {
                result.append(.thoughtBubble(displayText: thought))
                continue
            }

            // 4. System HUD / Letter Stationery Cards
            if effects.systemAndLetterCardsEnabled {
                if isSystemHUD(trimmed) {
                    result.append(.systemHUDCard(displayText: trimmed))
                    continue
                }
                if isLetterOrEdict(trimmed) {
                    result.append(.letterCard(displayText: trimmed))
                    continue
                }
            }

            // 5. Classical Poetry / Inscription Stationery Card
            if effects.poetryCardsEnabled, isClassicalPoetry(trimmed) {
                result.append(.poetryCard(displayText: trimmed))
                continue
            }

            result.append(nil)
        }

        return result
    }

    static func matchSceneTransition(_ trimmed: String) -> ReaderImmersiveBlockKind? {
        let fullRange = NSRange(location: 0, length: trimmed.utf16.count)
        if let regex = ornamentDividerRegex, regex.firstMatch(in: trimmed, range: fullRange) != nil {
            return .sceneTransition(label: nil)
        }
        guard trimmed.count >= 2, trimmed.count <= 14 else { return nil }
        let forbidden = CharacterSet(charactersIn: "“”「」『』。（）()【】[]：:！？?!")
        if trimmed.rangeOfCharacter(from: forbidden) != nil { return nil }

        if let regex = timeTransitionRegex, regex.firstMatch(in: trimmed, range: fullRange) != nil {
            return .sceneTransition(label: trimmed)
        }
        if let regex = locationTransitionRegex, regex.firstMatch(in: trimmed, range: fullRange) != nil {
            return .sceneTransition(label: trimmed)
        }
        return nil
    }

    static func matchThoughtBubble(_ trimmed: String, stripOuterDelimiters: Bool) -> String? {
        guard trimmed.count >= 3 else { return nil }
        let pairs: [(Character, Character)] = [("（", "）"), ("(", ")"), ("‘", "’"), ("〈", "〉")]
        guard let first = trimmed.first, let last = trimmed.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) else {
            return nil
        }
        let innerStart = trimmed.index(after: trimmed.startIndex)
        let innerEnd = trimmed.index(before: trimmed.endIndex)
        guard innerStart < innerEnd else { return nil }
        let inner = String(trimmed[innerStart..<innerEnd])
        if inner.contains(last) { return nil }
        let cleaned = inner.trimmingCharacters(in: trimSet)
        guard cleaned.count >= 2 else { return nil }
        // Exclude pure short chapter annotations like "(未完待续)" or "(求月票)"
        let lower = cleaned.lowercased()
        if lower.contains("月票") || lower.contains("推荐票") || lower.contains("求订阅") || lower.contains("未完待续") {
            return nil
        }
        return stripOuterDelimiters ? cleaned : trimmed
    }

    static func isSystemHUD(_ trimmed: String) -> Bool {
        if systemPrefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return true
        }
        guard trimmed.count >= 5 else { return false }
        if (trimmed.hasPrefix("【") && trimmed.hasSuffix("】")) ||
           (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            let inner = trimmed.dropFirst().dropLast()
            if !inner.contains("】") && !inner.contains("]") {
                return true
            }
        }
        return false
    }

    static func isLetterOrEdict(_ trimmed: String) -> Bool {
        guard trimmed.count >= 12 else { return false }
        return letterPrefixes.contains { trimmed.hasPrefix($0) }
    }

    static func isClassicalPoetry(_ trimmed: String) -> Bool {
        guard trimmed.count >= 10, trimmed.count <= 72 else { return false }
        let forbidden = CharacterSet(charactersIn: "“”「」『』（）()【】[]：:")
        if trimmed.rangeOfCharacter(from: forbidden) != nil { return false }

        let separators = CharacterSet(charactersIn: "，。；？！,.;?!、\n ")
        let clauses = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: trimSet) }
            .filter { !$0.isEmpty }
        guard clauses.count >= 2, clauses.count <= 8 else { return false }

        // Require clauses to be pure CJK characters and mostly 4 / 5 / 7-character classical meters
        var classicCount = 0
        for clause in clauses {
            guard clause.count >= 3, clause.count <= 9 else { return false }
            let allCJK = clause.unicodeScalars.allSatisfy { scalar in
                (0x4E00...0x9FFF).contains(scalar.value)
            }
            guard allCJK else { return false }
            if clause.count == 4 || clause.count == 5 || clause.count == 7 {
                classicCount += 1
            }
        }
        let lengths = Set(clauses.map(\.count))
        // Either all clauses share identical 4/5/7 length (couplet/quatrain/octave) or >=75% are 4/5/7 (Ci poetry)
        if lengths.count == 1, let single = lengths.first, (single == 4 || single == 5 || single == 7) {
            return true
        }
        return clauses.count >= 3 && Double(classicCount) / Double(clauses.count) >= 0.75
    }

    // MARK: - Mixed Narration + Dialogue Splitter

    private static let quotePairs: [(Character, Character)] = [
        ("“", "”"), ("「", "」"), ("『", "』"), ("\"", "\"")
    ]

    private static let speechPunctuationSet = CharacterSet(
        charactersIn: "。！？…，；—.!?,~～"
    )

    private static let nonSpeechSuffixes = [
        "二字", "三字", "四字", "几个字", "两个字", "三个字", "四个字",
        "之名", "之称", "这", "的", "是", "为"
    ]

    /// Splits a paragraph that mixes narration and spoken quotes (e.g.
    /// `“想外放吗？”赵玖终于抬头。“你若外放……”` or `马伸冷笑一声：“我自然知道……”`)
    /// into ordered narration and dialogue-bubble segments while keeping inline scare-quotes
    /// (like `所谓“天子仁念”四个字`) intact inside prose.
    static func extractMixedDialogueSegments(
        from trimmed: String,
        stripQuotes: Bool
    ) -> [DialogueParagraphSegment]? {
        guard trimmed.count >= 4 else { return nil }

        // Multi-paragraph speech continuation: starts with an opening quote (`“`, `「`, `『`)
        // and has no matching closing quote anywhere in this paragraph.
        if let first = trimmed.first,
           let pair = quotePairs.first(where: { $0.0 == first && $0.0 != "\"" }),
           !trimmed.dropFirst().contains(pair.1) {
            let body = stripQuotes
                ? String(trimmed.dropFirst()).trimmingCharacters(in: trimSet)
                : trimmed
            if !body.isEmpty {
                return [DialogueParagraphSegment(text: body, isDialogueBubble: true)]
            }
        }

        struct QuoteSpan {
            let fullRange: Range<String.Index>
            let innerRange: Range<String.Index>
        }

        var spans: [QuoteSpan] = []
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex {
            let ch = trimmed[cursor]
            if let pair = quotePairs.first(where: { $0.0 == ch }) {
                let openIdx = cursor
                let searchStart = trimmed.index(after: openIdx)
                if searchStart < trimmed.endIndex,
                   let closeIdx = trimmed[searchStart...].firstIndex(of: pair.1) {
                    let afterClose = trimmed.index(after: closeIdx)
                    spans.append(QuoteSpan(
                        fullRange: openIdx..<afterClose,
                        innerRange: searchStart..<closeIdx
                    ))
                    cursor = afterClose
                    continue
                } else if pair.0 != "\"", searchStart < trimmed.endIndex {
                    // Recover common web-novel typo: narration + colon + unclosed opening quote at paragraph end
                    let pre = String(trimmed[trimmed.startIndex..<openIdx]).trimmingCharacters(in: trimSet)
                    if let lastPre = pre.last, lastPre == "：" || lastPre == ":" {
                        spans.append(QuoteSpan(
                            fullRange: openIdx..<trimmed.endIndex,
                            innerRange: searchStart..<trimmed.endIndex
                        ))
                        break
                    }
                }
            }
            cursor = trimmed.index(after: cursor)
        }

        guard !spans.isEmpty else { return nil }

        var qualifying: [QuoteSpan] = []
        for span in spans {
            let inner = String(trimmed[span.innerRange]).trimmingCharacters(in: trimSet)
            guard !inner.isEmpty else { continue }
            let preceding = String(trimmed[trimmed.startIndex..<span.fullRange.lowerBound])
                .trimmingCharacters(in: trimSet)
            let following = String(trimmed[span.fullRange.upperBound..<trimmed.endIndex])
                .trimmingCharacters(in: trimSet)
            if isSpokenDialogueSpan(inner: inner, preceding: preceding, following: following) {
                qualifying.append(span)
            }
        }

        guard !qualifying.isEmpty else { return nil }

        var segments: [DialogueParagraphSegment] = []
        var segmentCursor = trimmed.startIndex
        for span in qualifying {
            if segmentCursor < span.fullRange.lowerBound {
                let narration = String(trimmed[segmentCursor..<span.fullRange.lowerBound])
                    .trimmingCharacters(in: trimSet)
                if !narration.isEmpty {
                    segments.append(DialogueParagraphSegment(text: narration, isDialogueBubble: false))
                }
            }
            let bubbleText: String = {
                if stripQuotes {
                    return String(trimmed[span.innerRange]).trimmingCharacters(in: trimSet)
                }
                return String(trimmed[span.fullRange]).trimmingCharacters(in: trimSet)
            }()
            if !bubbleText.isEmpty {
                segments.append(DialogueParagraphSegment(text: bubbleText, isDialogueBubble: true))
            }
            segmentCursor = span.fullRange.upperBound
        }

        if segmentCursor < trimmed.endIndex {
            let tail = String(trimmed[segmentCursor..<trimmed.endIndex]).trimmingCharacters(in: trimSet)
            if !tail.isEmpty {
                segments.append(DialogueParagraphSegment(text: tail, isDialogueBubble: false))
            }
        }

        guard segments.contains(where: \.isDialogueBubble) else { return nil }
        return segments
    }

    private static func isSpokenDialogueSpan(
        inner: String,
        preceding: String,
        following: String
    ) -> Bool {
        if let lastPre = preceding.last, lastPre == "：" || lastPre == ":" {
            return true
        }
        if inner.rangeOfCharacter(from: speechPunctuationSet) != nil {
            return true
        }
        if nonSpeechSuffixes.contains(where: { following.hasPrefix($0) }) {
            return false
        }
        if inner.count >= 6 {
            if preceding.isEmpty || following.isEmpty {
                return true
            }
            if let lastPre = preceding.last, "。！？…；".contains(lastPre) {
                return true
            }
        }
        return false
    }

    // MARK: - Speaker-Aware Bubble Side Assignment

    private static let leadingSpeakerRegex = try? NSRegularExpression(
        pattern: #"^([\u{4E00}-\u{9FFF}]{2,4})(?:冷笑|微笑|轻笑|苦笑|嗤笑|皱眉|抬头|低头|沉声|轻声|冷声|厉声|朗声|叹了口气|叹道|问道|答道|笑道|怒道|喝道|喊道|说道|道|说|问|答|回|叫|喊|叹|哼|笑|看|盯|望|继续|终于|缓缓|连忙|急忙|淡淡|微微|轻轻|忽然|突然)"#,
        options: []
    )

    private static let invalidSpeakerTokens: Set<String> = [
        "此时", "此刻", "这时", "此时此刻", "片刻", "良久", "忽然", "突然", "随后", "接着",
        "于是", "只是", "但是", "然而", "不过", "其实", "众人", "大家", "周围", "一旁",
        "门外", "屋内", "厅内", "殿内", "心中", "心里", "耳边", "身后", "眼前", "对面"
    ]

    private static func extractExplicitSpeaker(from segments: [DialogueParagraphSegment]) -> String? {
        for seg in segments where !seg.isDialogueBubble {
            if let found = extractExplicitSpeaker(fromText: seg.text) {
                return found
            }
        }
        return nil
    }

    static func extractExplicitSpeaker(fromText text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: trimSet)
        guard cleaned.count >= 3 else { return nil }
        let range = NSRange(location: 0, length: cleaned.utf16.count)
        if let match = leadingSpeakerRegex?.firstMatch(in: cleaned, range: range),
           let nameRange = Range(match.range(at: 1), in: cleaned) {
            let candidate = String(cleaned[nameRange])
            if !invalidSpeakerTokens.contains(candidate) {
                return candidate
            }
        }
        return nil
    }

    private struct DialogueSpeakerTracker {
        private var rightSpeaker: String?
        private var leftSpeaker: String?
        private var lastSide: DialogueBubbleSide?
        private var nonDialogueStreak: Int = 0

        mutating func resetScene() {
            rightSpeaker = nil
            leftSpeaker = nil
            lastSide = nil
            nonDialogueStreak = 0
        }

        mutating func noteNonDialogueParagraph() {
            nonDialogueStreak += 1
            if nonDialogueStreak >= 4 {
                resetScene()
            }
        }

        mutating func assignSide(forSpeaker speaker: String?) -> DialogueBubbleSide {
            nonDialogueStreak = 0
            if let speaker {
                if speaker == rightSpeaker {
                    lastSide = .right
                    return .right
                }
                if speaker == leftSpeaker {
                    lastSide = .left
                    return .left
                }
                if rightSpeaker == nil {
                    rightSpeaker = speaker
                    lastSide = .right
                    return .right
                }
                if leftSpeaker == nil {
                    leftSpeaker = speaker
                    lastSide = .left
                    return .left
                }
                // Third character enters: take the side opposite the previous speaker
                let nextSide: DialogueBubbleSide = (lastSide == .right) ? .left : .right
                if nextSide == .right {
                    rightSpeaker = speaker
                } else {
                    leftSpeaker = speaker
                }
                lastSide = nextSide
                return nextSide
            }
            let nextSide: DialogueBubbleSide = (lastSide == .right) ? .left : .right
            lastSide = nextSide
            return nextSide
        }
    }
}
