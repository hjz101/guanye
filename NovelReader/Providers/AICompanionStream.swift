import Foundation

enum AICompanionStreamError: LocalizedError {
    /// The endpoint accepted the stream request but produced no text at all.
    case emptyStream

    var errorDescription: String? {
        switch self {
        case .emptyStream: return "流式接口未返回任何内容"
        }
    }
}

/// Structured delta emitted by a streaming AI provider (separating visible reply from reasoning chain).
struct AICompanionStreamDelta: Equatable, Sendable {
    var content: String = ""
    var thinking: String = ""

    var isEmpty: Bool { content.isEmpty && thinking.isEmpty }
}

/// Incrementally separates inline `<think>...</think>` blocks from visible answer text during streaming,
/// supporting models (e.g. DeepSeek-R1 / Qwen-QwQ / relays) that emit thinking tokens inline.
struct AICompanionInlineThinkSplitter: Sendable {
    private static let openTag = "<think>"
    private static let closeTag = "</think>"

    private var insideThink = false
    private var buffer = ""

    mutating func push(_ chunk: String) -> AICompanionStreamDelta {
        guard !chunk.isEmpty else { return AICompanionStreamDelta() }
        buffer += chunk
        var out = AICompanionStreamDelta()

        while !buffer.isEmpty {
            let target = insideThink ? Self.closeTag : Self.openTag
            if let range = buffer.range(of: target) {
                let prefix = String(buffer[..<range.lowerBound])
                if !prefix.isEmpty {
                    if insideThink { out.thinking += prefix } else { out.content += prefix }
                }
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                insideThink.toggle()
                continue
            }

            // Retain a short suffix if it could be the beginning of `<think>` or `</think>`.
            let keepLen = trailingTagPrefixLength(in: buffer, tag: target)
            let safeCount = buffer.count - keepLen
            if safeCount > 0 {
                let splitIndex = buffer.index(buffer.startIndex, offsetBy: safeCount)
                let emit = String(buffer[..<splitIndex])
                if insideThink { out.thinking += emit } else { out.content += emit }
                buffer.removeSubrange(buffer.startIndex..<splitIndex)
            }
            break
        }
        return out
    }

    mutating func finish() -> AICompanionStreamDelta {
        guard !buffer.isEmpty else { return AICompanionStreamDelta() }
        var out = AICompanionStreamDelta()
        if insideThink { out.thinking = buffer } else { out.content = buffer }
        buffer.removeAll()
        return out
    }

    private func trailingTagPrefixLength(in text: String, tag: String) -> Int {
        let maxCheck = min(text.count, tag.count - 1)
        guard maxCheck > 0 else { return 0 }
        for len in stride(from: maxCheck, through: 1, by: -1) {
            if text.hasSuffix(tag.prefix(len)) {
                return len
            }
        }
        return 0
    }
}

/// Parses one SSE line into the text delta it carries, for all 4 supported AI protocols.
///
/// Frame shapes are pure data, so they are unit-tested instead of network-tested. Line splitting itself
/// is delegated to `URLSession.AsyncBytes.lines`, which decodes UTF-8 across chunk boundaries, so a
/// multi-byte Chinese character split between two TCP reads can never be corrupted.
struct AICompanionSSEParser {
    private(set) var isDone = false

    /// Returns the visible text carried by one SSE line, or nil for keep-alives, announcements, thinking-only frames and the terminal frame.
    mutating func consume(line rawLine: String) -> String? {
        guard let event = consumeEvent(line: rawLine), !event.content.isEmpty else { return nil }
        return event.content
    }

    /// Returns both visible text and reasoning/thinking text carried by one SSE line across all 4 protocols.
    mutating func consumeEvent(line rawLine: String) -> AICompanionStreamDelta? {
        guard !isDone else { return nil }
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        // `event:` / `id:` / `:comment` carry no text; all 4 protocols put the payload in `data:`.
        guard line.hasPrefix("data:") else { return nil }
        let payload = Substring(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return nil }
        if payload == "[DONE]" {
            isDone = true
            return nil
        }
        guard let data = payload.data(using: .utf8) else { return nil }
        let event = Self.deltaEvent(fromJSON: data)
        return event.isEmpty ? nil : event
    }

    /// Dispatches on the payload's own `type` first, then on each protocol's known envelope.
    static func deltaText(fromJSON data: Data) -> String? {
        let event = deltaEvent(fromJSON: data)
        return nonEmpty(event.content)
    }

    static func deltaEvent(fromJSON data: Data) -> AICompanionStreamDelta {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AICompanionStreamDelta()
        }

        switch json["type"] as? String {
        case "response.output_text.delta":
            return AICompanionStreamDelta(content: json["delta"] as? String ?? "")
        case "response.reasoning_summary_text.delta", "response.reasoning.delta":
            return AICompanionStreamDelta(thinking: json["delta"] as? String ?? "")
        case "content_block_delta":
            if let delta = json["delta"] as? [String: Any] {
                if let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                    return AICompanionStreamDelta(thinking: thinking)
                }
                if let text = delta["text"] as? String, !text.isEmpty {
                    return AICompanionStreamDelta(content: text)
                }
            }
            return AICompanionStreamDelta()
        // Announcements and terminal frames: their text already arrived as deltas.
        case "response.output_text.done", "response.completed", "response.created", "response.in_progress",
             "content_block_start", "content_block_stop", "message_start", "message_stop", "message_delta":
            return AICompanionStreamDelta()
        default:
            break
        }

        // OpenAI Chat Completions: `choices[0].delta.content` + DeepSeek/OpenRouter `reasoning_content` / `reasoning`
        if let choices = json["choices"] as? [[String: Any]],
           let delta = choices.first?["delta"] as? [String: Any] {
            var out = AICompanionStreamDelta()
            if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String),
               !reasoning.isEmpty {
                out.thinking = reasoning
            }
            if let blocks = delta["content"] as? [[String: Any]] {
                out.content = blocks.compactMap { $0["text"] as? String }.joined()
            } else if let text = delta["content"] as? String {
                out.content = text
            }
            return out
        }

        // Gemini native: `candidates[0].content.parts[].text` (with `thought: true` separated into thinking)
        if let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            var out = AICompanionStreamDelta()
            for part in parts {
                guard let text = part["text"] as? String, !text.isEmpty else { continue }
                if (part["thought"] as? Bool) == true {
                    out.thinking += text
                } else {
                    out.content += text
                }
            }
            return out
        }

        return AICompanionStreamDelta()
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}
