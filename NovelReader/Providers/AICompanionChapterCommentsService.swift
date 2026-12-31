import Foundation
import Observation

struct AISimulatedGodComment: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let paragraphIndex: Int
    let authorName: String
    let content: String

    init(
        id: UUID = UUID(),
        paragraphIndex: Int,
        authorName: String,
        content: String
    ) {
        self.id = id
        self.paragraphIndex = paragraphIndex
        self.authorName = authorName
        self.content = content
    }

    /// Parses lines in format: `段号｜书友昵称｜神评内容` (1-based or 0-based tolerant, bounded to `0...maxParagraphIndex`).
    nonisolated static func parse(
        _ raw: String,
        maxParagraphIndex: Int,
        allowedParagraphIndices: Set<Int>? = nil
    ) -> [AISimulatedGodComment] {
        guard maxParagraphIndex >= 0 else { return [] }
        var out: [AISimulatedGodComment] = []
        var usedParagraphs = Set<Int>()

        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = line.first, "-*•·# ".contains(first) {
                line.removeFirst()
            }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }

            let digits = parts[0].filter(\.isNumber)
            guard let rawNumber = Int(digits), rawNumber >= 1 else { continue }
            let paraIdx = min(max(0, rawNumber - 1), maxParagraphIndex)
            if let allowedParagraphIndices, !allowedParagraphIndices.contains(paraIdx) {
                continue
            }
            guard !usedParagraphs.contains(paraIdx) else { continue }

            let author: String
            let body: String
            if parts.count >= 3 {
                author = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "「」【】\"' *"))
                body = parts[2...].joined(separator: "，")
            } else {
                author = "伴读书友"
                body = parts[1]
            }
            let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleanBody.count >= 4 else { continue }

            usedParagraphs.insert(paraIdx)
            out.append(
                AISimulatedGodComment(
                    paragraphIndex: paraIdx,
                    authorName: author.isEmpty ? "伴读书友" : String(author.prefix(14)),
                    content: String(cleanBody.prefix(120))
                )
            )
            if out.count >= 5 { break }
        }
        return out.sorted { $0.paragraphIndex < $1.paragraphIndex }
    }
}

/// Persists on-demand AI-generated "陪看模拟神评" per book chapter so local TXT/EPUB and niche books
/// can enjoy inline god-comment atmosphere reusing the reader's native `.godComment` rendering style.
@Observable
@MainActor
final class AICompanionSimulatedCommentsStore {
    static let shared = AICompanionSimulatedCommentsStore()

    private let directoryURL: URL
    private var cache: [String: [AISimulatedGodComment]] = [:]
    private(set) var generatingKeys: Set<String> = []
    private(set) var revision: UInt64 = 0

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("NovelReader/AISimulatedComments", isDirectory: true)
        }
    }

    func key(bookID: UUID, chapterIndex: Int) -> String {
        "\(bookID.uuidString)-\(chapterIndex)"
    }

    func comments(for bookID: UUID, chapterIndex: Int) -> [AISimulatedGodComment] {
        let k = key(bookID: bookID, chapterIndex: chapterIndex)
        if let hit = cache[k] { return hit }
        let url = fileURL(forKey: k)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([AISimulatedGodComment].self, from: data) {
            cache[k] = decoded
            return decoded
        }
        cache[k] = []
        return []
    }

    func hasComments(for bookID: UUID, chapterIndex: Int) -> Bool {
        !comments(for: bookID, chapterIndex: chapterIndex).isEmpty
    }

    func isGenerating(bookID: UUID, chapterIndex: Int) -> Bool {
        generatingKeys.contains(key(bookID: bookID, chapterIndex: chapterIndex))
    }

    func clear(bookID: UUID, chapterIndex: Int) {
        let k = key(bookID: bookID, chapterIndex: chapterIndex)
        cache[k] = []
        try? FileManager.default.removeItem(at: fileURL(forKey: k))
        revision &+= 1
    }

    func clearBook(bookID: UUID) {
        let prefix = "\(bookID.uuidString)-"
        cache = cache.filter { !$0.key.hasPrefix(prefix) }
        if let files = try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) {
            for url in files where url.lastPathComponent.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        revision &+= 1
    }

    /// Maps the spoiler-safe visible `readText` lines onto their 0-based `chapterParagraphs` indices without
    /// ever sending unread chapter paragraphs (or unread tails of a split page-boundary paragraph) to the model.
    nonisolated static func visibleIndexedParagraphs(
        from readText: String,
        chapterParagraphs: [String] = []
    ) -> [(index: Int, text: String)] {
        let visibleLines = ChapterBodyText.paragraphs(in: readText).map(\.text)
        guard !visibleLines.isEmpty else { return [] }
        guard !chapterParagraphs.isEmpty else {
            return visibleLines.enumerated().map { ($0.offset, $0.element) }
        }
        var out: [(index: Int, text: String)] = []
        out.reserveCapacity(visibleLines.count)
        var cursor = 0
        for line in visibleLines {
            if let exactIdx = chapterParagraphs[cursor...].firstIndex(where: { $0 == line }) {
                out.append((exactIdx, line))
                cursor = exactIdx + 1
            } else if let prefixIdx = chapterParagraphs[cursor...].firstIndex(where: { $0.hasPrefix(line) }) {
                out.append((prefixIdx, line))
                cursor = prefixIdx + 1
            } else {
                let fallbackIdx = min(cursor, chapterParagraphs.count - 1)
                out.append((fallbackIdx, line))
                cursor = min(fallbackIdx + 1, chapterParagraphs.count)
            }
        }
        return out
    }

    /// Generates 4–5 lively reader-style inline god comments strictly from the current chapter's visible paragraphs (zero spoilers).
    @discardableResult
    func generate(
        bookID: UUID,
        bookTitle: String,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphs: [String],
        indexedVisibleParagraphs: [(index: Int, text: String)]? = nil
    ) async throws -> [AISimulatedGodComment] {
        let resolvedPairs: [(index: Int, text: String)] = indexedVisibleParagraphs
            ?? paragraphs.enumerated().map { ($0.offset, $0.element) }
        guard !resolvedPairs.isEmpty else { return [] }
        let k = key(bookID: bookID, chapterIndex: chapterIndex)
        guard !generatingKeys.contains(k) else { return comments(for: bookID, chapterIndex: chapterIndex) }

        generatingKeys.insert(k)
        revision &+= 1
        defer {
            generatingKeys.remove(k)
            revision &+= 1
        }

        // Sample up to 36 non-trivial visible paragraphs with explicit 1-based paragraph numbers
        let eligiblePairs = resolvedPairs.filter { $0.text.count >= 12 }
        let sampledPairs = Array((eligiblePairs.isEmpty ? resolvedPairs : eligiblePairs).prefix(36))
        let indexedLines: [String] = sampledPairs
            .map { pair in "[\(pair.index + 1)] \(String(pair.text.prefix(110)))" }

        let personaLabel = AIReadingCompanionStore.shared.persona.displayName
        let system = """
        你是「观页」书房的 AI 陪看书友团（主风格：\(personaLabel)）。
        请从下面带编号的本章段落里，挑出 4 到 5 个最有梗、最燃、最动人或暗藏细节的段落，各写一条短小精悍的「模拟段评/神评」（像真实高赞书友评论一样自然有网感，20–55 字，严禁剧透未读后续章节）。
        严格按每行一条、全角竖线「｜」分隔输出，不要标题或额外解释：
        段号｜虚构书友昵称｜神评内容
        """
        let user = """
        书名：《\(bookTitle)》
        章节：\(chapterTitle)
        本章段落：
        \(indexedLines.joined(separator: "\n"))
        """

        let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
            systemPrompt: system,
            userPrompt: user,
            maxTokens: 700,
            tier: .fast,
            usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "AI陪看神评")
        )
        let maxIdx = resolvedPairs.map(\.index).max() ?? 0
        let allowedSet: Set<Int>? = indexedVisibleParagraphs != nil ? Set(resolvedPairs.map(\.index)) : nil
        let parsed = AISimulatedGodComment.parse(
            reply,
            maxParagraphIndex: maxIdx,
            allowedParagraphIndices: allowedSet
        )
        if !parsed.isEmpty {
            cache[k] = parsed
            persist(parsed, forKey: k)
            revision &+= 1
        }
        return parsed
    }

    private func fileURL(forKey key: String) -> URL {
        directoryURL.appendingPathComponent("\(key).json")
    }

    private func persist(_ items: [AISimulatedGodComment], forKey key: String) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: fileURL(forKey: key), options: [.atomic])
        } catch {
            AppDiagnosticLog.shared.warn(.reader, "缓存 AI 陪看神评失败：\(error.localizedDescription)")
        }
    }
}
