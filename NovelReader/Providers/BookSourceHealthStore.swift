import Foundation
import Observation
import UIKit

// MARK: - Configurable Multi-Stage Check Options & Invalid Group Tags

struct BookSourceCheckConfig: Codable, Equatable, Sendable {
    var checkSearch: Bool = true
    var checkExplore: Bool = false
    var checkToc: Bool = true
    var checkContent: Bool = true
    var testKeyword: String = "斗破"
    var timeoutSeconds: Int = 20
    var concurrency: Int = 6
    var autoTagInvalidGroups: Bool = true

    var effectiveKeyword: String {
        let trimmed = testKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "斗破" : trimmed
    }

    var clampedConcurrency: Int {
        min(max(concurrency, 1), 12)
    }

    var clampedTimeoutSeconds: Int {
        min(max(timeoutSeconds, 5), 60)
    }
}

enum BookSourceInvalidTag: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case searchFailed = "搜索失效"
    case exploreFailed = "发现失效"
    case infoFailed = "详情失效"
    case tocFailed = "目录失效"
    case contentFailed = "正文失效"
    case jsError = "JS错误"
    case timeout = "网络超时"
    case jsonError = "规则异常"

    var id: String { rawValue }
}

enum BookSourceGroupTagHelper {
    private static let allInvalidTagNames: Set<String> = Set(BookSourceInvalidTag.allCases.map(\.rawValue))

    /// Replaces any stale invalid-group tags in a comma-separated `groupName` string with `tags`,
    /// while preserving all user-defined group names in their original order.
    static func applyingInvalidTags(_ tags: [BookSourceInvalidTag], to rawGroup: String) -> String {
        let userGroups = rawGroup
            .components(separatedBy: CharacterSet(charactersIn: ",，"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !allInvalidTagNames.contains($0) }

        var merged: [String] = []
        var seen: Set<String> = []
        for g in userGroups where seen.insert(g).inserted {
            merged.append(g)
        }
        for tag in tags where seen.insert(tag.rawValue).inserted {
            merged.append(tag.rawValue)
        }
        return merged.joined(separator: ",")
    }

    /// Classifies a stage failure and error string into structured invalid tags.
    static func classifyFailure(stage: BookSourceInvalidTag, errorMessage: String) -> [BookSourceInvalidTag] {
        var tags: [BookSourceInvalidTag] = [stage]
        let lower = errorMessage.lowercased()
        if lower.contains("timeout") || lower.contains("timed out") || errorMessage.contains("超时") {
            if !tags.contains(.timeout) { tags.append(.timeout) }
        }
        if lower.contains("syntaxerror") || lower.contains("referenceerror") || lower.contains("typeerror") || errorMessage.contains("JS 规则错误") {
            if !tags.contains(.jsError) { tags.append(.jsError) }
        }
        return tags
    }
}

/// Persistent health metrics for Legado book sources: latency, tier, success/fail counts,
/// structured invalid tags, and last-checked timestamp so source-switching and the Health Center can rank fast sources first.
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
    var invalidTags: [String]? = nil

    var resolvedInvalidTags: [String] {
        invalidTags ?? []
    }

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
        static let checkConfig = "bookSources.checkConfig.v1"
    }

    private let defaults: UserDefaults
    private(set) var records: [String: BookSourceHealthRecord] = [:]
    @ObservationIgnored private var persistTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?
    var checkConfig: BookSourceCheckConfig {
        didSet {
            if let data = try? JSONEncoder().encode(checkConfig) {
                defaults.set(data, forKey: Keys.checkConfig)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([String: BookSourceHealthRecord].self, from: data) {
            self.records = decoded
        }
        if let cfgData = defaults.data(forKey: Keys.checkConfig),
           let decodedCfg = try? JSONDecoder().decode(BookSourceCheckConfig.self, from: cfgData) {
            self.checkConfig = decodedCfg
        } else {
            self.checkConfig = BookSourceCheckConfig()
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.flushPersistence()
            }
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
            lastCheckedAt: .now,
            invalidTags: []
        )
        existing.latencyMs = latencyMs
        existing.tier = tier
        existing.lastError = nil
        existing.resultCount = resultCount
        existing.successCount += 1
        existing.lastCheckedAt = .now
        existing.invalidTags = []
        records[sourceURL] = existing
        persist()
    }

    func recordFailure(sourceURL: String, reason: String, invalidTags: [BookSourceInvalidTag] = []) {
        var existing = records[sourceURL] ?? BookSourceHealthRecord(
            sourceURL: sourceURL,
            latencyMs: nil,
            tier: .failed,
            lastError: reason,
            resultCount: 0,
            successCount: 0,
            failCount: 0,
            lastCheckedAt: .now,
            invalidTags: invalidTags.map(\.rawValue)
        )
        existing.latencyMs = nil
        existing.tier = .failed
        existing.lastError = reason
        existing.resultCount = 0
        existing.failCount += 1
        existing.lastCheckedAt = .now
        existing.invalidTags = invalidTags.map(\.rawValue)
        records[sourceURL] = existing
        persist()
    }

    func remove(sourceURL: String) {
        records.removeValue(forKey: sourceURL)
        persist()
    }

    func clearAll() {
        records.removeAll()
        flushPersistence()
    }

    func record(for sourceURL: String) -> BookSourceHealthRecord? {
        records[sourceURL]
    }

    func flushPersistence() {
        persistTask?.cancel()
        persistTask = nil
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Keys.records)
        }
    }

    private func persist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.persistTask = nil
            if let data = try? JSONEncoder().encode(self.records) {
                self.defaults.set(data, forKey: Keys.records)
            }
        }
    }
}
