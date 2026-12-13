import Foundation
import Observation

/// Persistent health metrics for Legado book sources: latency, tier, success/fail counts,
/// and last-checked timestamp so source-switching and the Health Center can rank fast sources first.
struct BookSourceHealthRecord: Codable, Hashable, Sendable {
    enum Tier: String, Codable, CaseIterable, Identifiable, Sendable {
        case fast = "极速"
        case normal = "正常"
        case slow = "缓慢"
        case failed = "失效"

        var id: String { rawValue }
    }

    let sourceURL: String
    var latencyMs: Int?
    var tier: Tier
    var lastError: String?
    var resultCount: Int
    var successCount: Int
    var failCount: Int
    var lastCheckedAt: Date

    /// Higher score = healthier & faster source (used for sorting recommendations).
    var healthScore: Double {
        let total = max(1, successCount + failCount)
        let reliability = Double(successCount) / Double(total)
        switch tier {
        case .fast: return 90 + reliability * 10
        case .normal: return 65 + reliability * 20
        case .slow: return 35 + reliability * 20
        case .failed: return reliability * 15
        }
    }
}

@Observable
@MainActor
final class BookSourceHealthStore {
    static let shared = BookSourceHealthStore()

    private enum Keys {
        static let records = "bookSources.healthRecords.v1"
    }

    private let defaults: UserDefaults
    private(set) var records: [String: BookSourceHealthRecord] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([String: BookSourceHealthRecord].self, from: data) {
            self.records = decoded
        }
    }

    func recordSuccess(sourceURL: String, latencyMs: Int, resultCount: Int) {
        let tier: BookSourceHealthRecord.Tier
        if latencyMs < 900 {
            tier = .fast
        } else if latencyMs < 2600 {
            tier = .normal
        } else {
            tier = .slow
        }
        var existing = records[sourceURL] ?? BookSourceHealthRecord(
            sourceURL: sourceURL,
            latencyMs: latencyMs,
            tier: tier,
            lastError: nil,
            resultCount: resultCount,
            successCount: 0,
            failCount: 0,
            lastCheckedAt: .now
        )
        existing.latencyMs = latencyMs
        existing.tier = tier
        existing.lastError = nil
        existing.resultCount = resultCount
        existing.successCount += 1
        existing.lastCheckedAt = .now
        records[sourceURL] = existing
        persist()
    }

    func recordFailure(sourceURL: String, reason: String) {
        var existing = records[sourceURL] ?? BookSourceHealthRecord(
            sourceURL: sourceURL,
            latencyMs: nil,
            tier: .failed,
            lastError: reason,
            resultCount: 0,
            successCount: 0,
            failCount: 0,
            lastCheckedAt: .now
        )
        existing.latencyMs = nil
        existing.tier = .failed
        existing.lastError = reason
        existing.resultCount = 0
        existing.failCount += 1
        existing.lastCheckedAt = .now
        records[sourceURL] = existing
        persist()
    }

    func remove(sourceURL: String) {
        records.removeValue(forKey: sourceURL)
        persist()
    }

    func clearAll() {
        records.removeAll()
        persist()
    }

    func record(for sourceURL: String) -> BookSourceHealthRecord? {
        records[sourceURL]
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Keys.records)
        }
    }
}
