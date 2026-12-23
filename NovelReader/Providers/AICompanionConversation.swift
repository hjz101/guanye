import Foundation

/// One exchange in a follow-up conversation (persisted per book via `AICompanionMemoryStore`).
struct AICompanionTurn: Identifiable, Equatable, Codable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    /// What the reader sees. Kept short even when the wire text carries a 10k-character excerpt.
    var displayText: String
    /// What the model receives. Equals `displayText` for follow-ups.
    var wireText: String
    /// Optional reasoning/thinking trace separated from the visible reply.
    var thinkingText: String
    /// Wall-clock seconds spent in the thinking phase before visible output settled.
    var thinkingDurationSeconds: Double?
    /// True while the assistant turn is still receiving streamed deltas.
    var isStreaming: Bool
    /// Chapter index active when this turn was created (for progress badges & history audit).
    var chapterIndex: Int?
    /// Follow-up prompt suggestions parsed or synthesized for this assistant turn.
    var suggestedFollowUps: [String]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        role: Role,
        displayText: String,
        wireText: String? = nil,
        thinkingText: String = "",
        thinkingDurationSeconds: Double? = nil,
        isStreaming: Bool = false,
        chapterIndex: Int? = nil,
        suggestedFollowUps: [String] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.displayText = displayText
        self.wireText = wireText ?? displayText
        self.thinkingText = thinkingText
        self.thinkingDurationSeconds = thinkingDurationSeconds
        self.isStreaming = isStreaming
        self.chapterIndex = chapterIndex
        self.suggestedFollowUps = suggestedFollowUps
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .user
        displayText = try c.decodeIfPresent(String.self, forKey: .displayText) ?? ""
        wireText = try c.decodeIfPresent(String.self, forKey: .wireText) ?? displayText
        thinkingText = try c.decodeIfPresent(String.self, forKey: .thinkingText) ?? ""
        thinkingDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .thinkingDurationSeconds)
        isStreaming = false
        chapterIndex = try c.decodeIfPresent(Int.self, forKey: .chapterIndex)
        suggestedFollowUps = try c.decodeIfPresent([String].self, forKey: .suggestedFollowUps) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Keeps follow-up history bounded and spoiler-aligned.
///
/// The first exchange is the mode's own answer; follow-ups are appended on top of the *same*
/// already-read excerpt, so every turn inherits the same spoiler ceiling.
struct AICompanionConversation: Equatable, Codable, Sendable {
    /// 12 messages = 6 rounds. Whole turns are dropped, never truncated, so no answer is half-kept.
    static let maximumMessages = 12

    private(set) var turns: [AICompanionTurn] = []

    init(turns: [AICompanionTurn] = []) {
        self.turns = turns
    }

    var isStreaming: Bool { turns.last?.isStreaming ?? false }

    var isEmpty: Bool { turns.isEmpty }

    /// Appends the user turn plus the assistant placeholder that streamed deltas land in.
    mutating func beginTurn(displayText: String, wireText: String, chapterIndex: Int? = nil) {
        turns.append(AICompanionTurn(role: .user, displayText: displayText, wireText: wireText, chapterIndex: chapterIndex))
        turns.append(AICompanionTurn(role: .assistant, displayText: "", wireText: "", isStreaming: true, chapterIndex: chapterIndex))
        trim()
    }

    /// Appends a streamed delta to the in-flight assistant turn.
    mutating func appendToCurrentReply(_ delta: String) {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        turns[index].displayText += delta
    }

    /// Appends a streamed thinking/reasoning delta to the in-flight assistant turn.
    mutating func appendToCurrentThinking(_ delta: String) {
        guard !delta.isEmpty, let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        turns[index].thinkingText += delta
    }

    mutating func finishCurrentReply(thinkingDurationSeconds: Double? = nil) {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        let extracted = Self.extractFollowUpSuggestions(from: turns[index].displayText)
        turns[index].displayText = extracted.cleanedBody
        turns[index].suggestedFollowUps = extracted.suggestions
        if let thinkingDurationSeconds, !turns[index].thinkingText.isEmpty {
            turns[index].thinkingDurationSeconds = thinkingDurationSeconds
        }
        turns[index].isStreaming = false
        turns[index].wireText = turns[index].displayText
    }

    /// Drops the empty answer bubble but keeps the question so the reader can retry or rephrase it.
    mutating func failCurrentReply() {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        if turns[index].displayText.isEmpty && turns[index].thinkingText.isEmpty {
            turns.remove(at: index)
        } else {
            turns[index].isStreaming = false
            turns[index].wireText = turns[index].displayText
        }
    }

    /// Removes the last assistant reply (if any) and returns the preceding user turn so the caller can regenerate it.
    @discardableResult
    mutating func prepareRegenerateLastTurn() -> AICompanionTurn? {
        while let last = turns.last, last.role == .assistant {
            turns.removeLast()
        }
        guard let lastUser = turns.last, lastUser.role == .user else { return nil }
        turns.removeLast()
        return lastUser
    }

    mutating func replaceTurns(_ newTurns: [AICompanionTurn]) {
        turns = newTurns.map { turn in
            var copy = turn
            copy.isStreaming = false
            return copy
        }
        trim()
    }

    mutating func reset() {
        turns.removeAll()
    }

    /// Messages to send, in wire order. The in-flight placeholder is never included.
    var requestMessages: [(role: String, content: String)] {
        var merged: [(role: String, content: String)] = []
        for turn in turns where !turn.isStreaming {
            let text = turn.wireText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // Anthropic rejects consecutive same-role turns (e.g. a question retried after a failed reply).
            if let last = merged.last, last.role == turn.role.rawValue {
                merged[merged.count - 1].content = last.content + "\n\n" + text
            } else {
                merged.append((turn.role.rawValue, text))
            }
        }
        return merged
    }

    /// Extracts optional `【可继续追问】` / `> 追问：` trailing suggestion lines emitted by the model.
    static func extractFollowUpSuggestions(from rawText: String) -> (cleanedBody: String, suggestions: [String]) {
        let lines = rawText.components(separatedBy: "\n")
        guard let markerIndex = lines.lastIndex(where: { line in
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.hasPrefix("【可继续追问】") || t.hasPrefix("【猜你想问】") || t == "可继续追问：" || t == "可继续追问:"
        }) else {
            return (rawText, [])
        }
        let body = lines[..<markerIndex].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return (rawText, []) }
        var suggestions: [String] = []
        let markerLine = lines[markerIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let afterMarker = markerLine
            .replacingOccurrences(of: "【可继续追问】", with: "")
            .replacingOccurrences(of: "【猜你想问】", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "：: "))
        if !afterMarker.isEmpty {
            for part in afterMarker.components(separatedBy: CharacterSet(charactersIn: "|｜/")) {
                let clean = cleanSuggestionLine(part)
                if !clean.isEmpty { suggestions.append(clean) }
            }
        }
        for line in lines[(markerIndex + 1)...] {
            let clean = cleanSuggestionLine(line)
            if !clean.isEmpty { suggestions.append(clean) }
        }
        return (body, Array(suggestions.prefix(3)))
    }

    private static func cleanSuggestionLine(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["- ", "• ", "* ", "1. ", "2. ", "3. ", "1、", "2、", "3、", "> "]
        for p in prefixes where s.hasPrefix(p) {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("「") && s.hasSuffix("」") && s.count > 2 {
            s = String(s.dropFirst().dropLast())
        }
        guard s.count >= 4, s.count <= 42 else { return "" }
        return s
    }

    private mutating func trim() {
        guard turns.count > Self.maximumMessages else { return }
        turns.removeFirst(turns.count - Self.maximumMessages)
        // Never keep an answer whose question was trimmed away.
        while let first = turns.first, first.role == .assistant {
            turns.removeFirst()
        }
    }
}
