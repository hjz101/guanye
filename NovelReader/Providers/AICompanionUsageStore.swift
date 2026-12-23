import Foundation
import Observation

/// Lightweight token & cost-awareness ledger for AI Reading Companion calls.
struct AICompanionUsageRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let bookID: UUID?
    let bookTitle: String
    let profileName: String
    let modelName: String
    let taskTag: String
    let inputTokens: Int
    let outputTokens: Int
    let isEstimated: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        bookID: UUID? = nil,
        bookTitle: String = "",
        profileName: String,
        modelName: String,
        taskTag: String,
        inputTokens: Int,
        outputTokens: Int,
        isEstimated: Bool = true
    ) {
        self.id = id
        self.timestamp = timestamp
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.profileName = profileName
        self.modelName = modelName
        self.taskTag = taskTag
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.isEstimated = isEstimated
    }

    var totalTokens: Int { inputTokens + outputTokens }
}

enum AICompanionTokenEstimator {
    /// Estimates LLM token count for mixed CJK + Latin text without external tokenizer bundles.
    nonisolated static func estimate(text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjkCount = 0
        var otherCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3000...0x303F).contains(v)
                || (0xFF00...0xFFEF).contains(v) {
                cjkCount += 1
            } else {
                otherCount += 1
            }
        }
        let estimated = Double(cjkCount) * 1.45 + Double(otherCount) * 0.28
        return max(1, Int(ceil(estimated)))
    }

    /// Parses exact token counts when the provider returns `usage` / `usageMetadata` JSON.
    nonisolated static func extractAPIUsage(from data: Data) -> (input: Int, output: Int)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return extractAPIUsage(fromJSON: json)
    }

    nonisolated static func extractAPIUsage(fromJSON json: [String: Any]) -> (input: Int, output: Int)? {
        if let usage = json["usage"] as? [String: Any] {
            let input = (usage["prompt_tokens"] as? Int)
                ?? (usage["input_tokens"] as? Int)
            let output = (usage["completion_tokens"] as? Int)
                ?? (usage["output_tokens"] as? Int)
            if let input, let output {
                return (max(0, input), max(0, output))
            }
        }
        if let meta = json["usageMetadata"] as? [String: Any] {
            let input = meta["promptTokenCount"] as? Int
            let output = meta["candidatesTokenCount"] as? Int
            if let input, let output {
                return (max(0, input), max(0, output))
            }
        }
        return nil
    }
}

struct AICompanionModelUsageSummary: Identifiable, Equatable, Sendable {
    var id: String { modelName }
    let modelName: String
    let requestCount: Int
    let totalTokens: Int
}

struct AICompanionBookUsageSummary: Identifiable, Equatable, Sendable {
    var id: String { bookTitle }
    let bookTitle: String
    let requestCount: Int
    let totalTokens: Int
}

@Observable
@MainActor
final class AICompanionUsageStore {
    static let shared = AICompanionUsageStore()
    static let maxStoredRecords = 500

    private let fileURL: URL
    private(set) var records: [AICompanionUsageRecord] = []

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("NovelReader/AICompanionUsage", isDirectory: true)
                .appendingPathComponent("ledger.json")
        }
        load()
    }

    func record(
        bookID: UUID? = nil,
        bookTitle: String = "",
        profileName: String,
        modelName: String,
        taskTag: String,
        inputTokens: Int,
        outputTokens: Int,
        isEstimated: Bool
    ) {
        let entry = AICompanionUsageRecord(
            bookID: bookID,
            bookTitle: bookTitle,
            profileName: profileName,
            modelName: modelName.isEmpty ? "unknown" : modelName,
            taskTag: taskTag,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            isEstimated: isEstimated
        )
        records.insert(entry, at: 0)
        if records.count > Self.maxStoredRecords {
            records = Array(records.prefix(Self.maxStoredRecords))
        }
        persist()
    }

    func clearAll() {
        records.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    var totalRequests: Int { records.count }
    var totalInputTokens: Int { records.reduce(0) { $0 + $1.inputTokens } }
    var totalOutputTokens: Int { records.reduce(0) { $0 + $1.outputTokens } }
    var totalTokens: Int { totalInputTokens + totalOutputTokens }

    var todayRequests: Int {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return records.filter { $0.timestamp >= startOfDay }.count
    }

    var todayTokens: Int {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return records.filter { $0.timestamp >= startOfDay }.reduce(0) { $0 + $1.totalTokens }
    }

    var byModel: [AICompanionModelUsageSummary] {
        var bucket: [String: (count: Int, tokens: Int)] = [:]
        for item in records {
            var cur = bucket[item.modelName] ?? (0, 0)
            cur.count += 1
            cur.tokens += item.totalTokens
            bucket[item.modelName] = cur
        }
        return bucket
            .map { AICompanionModelUsageSummary(modelName: $0.key, requestCount: $0.value.count, totalTokens: $0.value.tokens) }
            .sorted { $0.totalTokens > $1.totalTokens }
    }

    var byBook: [AICompanionBookUsageSummary] {
        var bucket: [String: (count: Int, tokens: Int)] = [:]
        for item in records where !item.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var cur = bucket[item.bookTitle] ?? (0, 0)
            cur.count += 1
            cur.tokens += item.totalTokens
            bucket[item.bookTitle] = cur
        }
        return bucket
            .map { AICompanionBookUsageSummary(bookTitle: $0.key, requestCount: $0.value.count, totalTokens: $0.value.tokens) }
            .sorted { $0.totalTokens > $1.totalTokens }
    }

    static func formattedTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([AICompanionUsageRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func persist() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
