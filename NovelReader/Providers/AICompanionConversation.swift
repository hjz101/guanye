import Foundation

/// One exchange in a follow-up conversation, kept in memory only.
struct AICompanionTurn: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    /// What the reader sees. Kept short even when the wire text carries a 10k-character excerpt.
    var displayText: String
    /// What the model receives. Equals `displayText` for follow-ups.
    var wireText: String
    /// True while the assistant turn is still receiving streamed deltas.
    var isStreaming: Bool

    init(
        id: UUID = UUID(),
        role: Role,
        displayText: String,
        wireText: String? = nil,
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.displayText = displayText
        self.wireText = wireText ?? displayText
        self.isStreaming = isStreaming
    }
}

/// Keeps follow-up history bounded and spoiler-aligned.
///
/// The first exchange is the mode's own answer; follow-ups are appended on top of the *same*
/// already-read excerpt, so every turn inherits the same spoiler ceiling.
struct AICompanionConversation {
    /// 12 messages = 6 rounds. Whole turns are dropped, never truncated, so no answer is half-kept.
    static let maximumMessages = 12

    private(set) var turns: [AICompanionTurn] = []

    var isStreaming: Bool { turns.last?.isStreaming ?? false }

    var isEmpty: Bool { turns.isEmpty }

    /// Appends the user turn plus the assistant placeholder that streamed deltas land in.
    mutating func beginTurn(displayText: String, wireText: String) {
        turns.append(AICompanionTurn(role: .user, displayText: displayText, wireText: wireText))
        turns.append(AICompanionTurn(role: .assistant, displayText: "", wireText: ""))
        turns[turns.count - 1].isStreaming = true
        trim()
    }

    /// Appends a streamed delta to the in-flight assistant turn.
    mutating func appendToCurrentReply(_ delta: String) {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        turns[index].displayText += delta
    }

    mutating func finishCurrentReply() {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        turns[index].isStreaming = false
        turns[index].wireText = turns[index].displayText
    }

    /// Drops the empty answer bubble but keeps the question so the reader can retry or rephrase it.
    mutating func failCurrentReply() {
        guard let index = turns.lastIndex(where: { $0.isStreaming }) else { return }
        if turns[index].displayText.isEmpty {
            turns.remove(at: index)
        } else {
            turns[index].isStreaming = false
            turns[index].wireText = turns[index].displayText
        }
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

    private mutating func trim() {
        guard turns.count > Self.maximumMessages else { return }
        turns.removeFirst(turns.count - Self.maximumMessages)
        // Never keep an answer whose question was trimmed away.
        while let first = turns.first, first.role == .assistant {
            turns.removeFirst()
        }
    }
}
