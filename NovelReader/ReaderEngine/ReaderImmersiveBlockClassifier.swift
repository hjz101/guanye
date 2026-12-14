import Foundation

/// Semantic presentation block assigned to a chapter paragraph when Liquid Glass
/// immersive contextual typesetting is active.
enum ReaderImmersiveBlockKind: Equatable, Sendable {
    /// WeChat-style alternating Liquid Glass dialogue bubble.
    case dialogueBubble(side: DialogueBubbleSide, displayText: String)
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
        case .dialogueBubble: return "dialogue"
        case .thoughtBubble: return "thought"
        case .systemHUDCard: return "system"
        case .letterCard: return "letter"
        case .poetryCard: return "poetry"
        case .sceneTransition: return "transition"
        }
    }

    var displayText: String {
        switch self {
        case .dialogueBubble(_, let text),
             .thoughtBubble(let text),
             .systemHUDCard(let text),
             .letterCard(let text),
             .poetryCard(let text):
            return text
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

    static func classify(
        paragraphs: [String],
        dialogueStyle: DialogueHighlightStyle,
        stripDialogueQuotes: Bool,
        effects: ImmersiveReadingEffectsConfig
    ) -> [ReaderImmersiveBlockKind?] {
        let useDialogue = (dialogueStyle == .liquidGlassBubbles)
        guard useDialogue || effects.anyEnabled else {
            return Array(repeating: nil, count: paragraphs.count)
        }

        var result: [ReaderImmersiveBlockKind?] = []
        result.reserveCapacity(paragraphs.count)
        var dialogueTurnIndex = 0

        for raw in paragraphs {
            let trimmed = raw.trimmingCharacters(in: trimSet)
            guard !trimmed.isEmpty else {
                result.append(nil)
                continue
            }

            // 1. Cinematic Scene / Time Transition Divider
            if effects.sceneTransitionDividersEnabled, let transition = matchSceneTransition(trimmed) {
                result.append(transition)
                continue
            }

            // 2. WeChat-style Alternating Liquid Glass Dialogue Bubble
            if useDialogue,
               let dialogue = TextPaginator.standaloneDialogueText(from: trimmed, stripQuotes: stripDialogueQuotes) {
                let side: DialogueBubbleSide = (dialogueTurnIndex % 2 == 0) ? .right : .left
                dialogueTurnIndex += 1
                result.append(.dialogueBubble(side: side, displayText: dialogue))
                continue
            }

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
}
