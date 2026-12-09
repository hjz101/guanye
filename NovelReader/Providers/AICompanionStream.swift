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

/// Parses one SSE line into the text delta it carries, for all 4 supported AI protocols.
///
/// Frame shapes are pure data, so they are unit-tested instead of network-tested. Line splitting itself
/// is delegated to `URLSession.AsyncBytes.lines`, which decodes UTF-8 across chunk boundaries, so a
/// multi-byte Chinese character split between two TCP reads can never be corrupted.
struct AICompanionSSEParser {
    private(set) var isDone = false

    /// Returns the text carried by one SSE line, or nil for keep-alives, announcements and the terminal frame.
    mutating func consume(line rawLine: String) -> String? {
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
        return Self.deltaText(fromJSON: data)
    }

    /// Dispatches on the payload's own `type` first, then on each protocol's known envelope.
    static func deltaText(fromJSON data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        switch json["type"] as? String {
        case "response.output_text.delta":
            return nonEmpty(json["delta"] as? String)
        case "content_block_delta":
            return nonEmpty((json["delta"] as? [String: Any])?["text"] as? String)
        // Announcements and terminal frames: their text already arrived as deltas.
        case "response.output_text.done", "response.completed", "response.created", "response.in_progress",
             "content_block_start", "content_block_stop", "message_start", "message_stop", "message_delta":
            return nil
        default:
            break
        }

        // OpenAI Chat Completions: `choices[0].delta.content`
        if let choices = json["choices"] as? [[String: Any]],
           let delta = choices.first?["delta"] as? [String: Any] {
            if let blocks = delta["content"] as? [[String: Any]] {
                return nonEmpty(blocks.compactMap { $0["text"] as? String }.joined())
            }
            return nonEmpty(delta["content"] as? String)
        }

        // Gemini native: `candidates[0].content.parts[].text`
        if let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            return nonEmpty(parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined())
        }

        return nil
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}
