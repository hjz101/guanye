import Foundation
import Observation

/// Lightweight automatic circuit breaker and deprioritization store for book sources.
/// Prevents dead or chronically slow sources from stalling aggregate search & discovery
/// while immediately restoring any source on its next successful response.
@Observable
@MainActor
final class SourceCircuitBreakerStore {
    static let shared = SourceCircuitBreakerStore()

    struct Entry: Codable, Equatable, Sendable {
        var consecutiveFailures: Int
        var cooldownUntil: Date?
        var lastError: String?
        var lastUpdatedAt: Date
    }

    static let defaultFailureThreshold = 3
    static let defaultCooldownSeconds: TimeInterval = 10 * 60 // 10 minutes
    private static let storageKey = "legado.sourceCircuitBreaker.v1"

    private let defaults: UserDefaults
    let failureThreshold: Int
    let cooldownSeconds: TimeInterval
    private(set) var entriesByURL: [String: Entry] = [:]

    init(
        defaults: UserDefaults = .standard,
        failureThreshold: Int = SourceCircuitBreakerStore.defaultFailureThreshold,
        cooldownSeconds: TimeInterval = SourceCircuitBreakerStore.defaultCooldownSeconds
    ) {
        self.defaults = defaults
        self.failureThreshold = max(1, failureThreshold)
        self.cooldownSeconds = max(10, cooldownSeconds)
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            self.entriesByURL = decoded
        }
    }

    func recordSuccess(sourceURL: String) {
        guard !sourceURL.isEmpty else { return }
        if entriesByURL.removeValue(forKey: sourceURL) != nil {
            persist()
        }
    }

    func recordFailure(sourceURL: String, reason: String? = nil, now: Date = .now) {
        guard !sourceURL.isEmpty else { return }
        var entry = entriesByURL[sourceURL] ?? Entry(
            consecutiveFailures: 0,
            cooldownUntil: nil,
            lastError: nil,
            lastUpdatedAt: now
        )
        entry.consecutiveFailures += 1
        entry.lastError = reason
        entry.lastUpdatedAt = now
        if entry.consecutiveFailures >= failureThreshold {
            entry.cooldownUntil = now.addingTimeInterval(cooldownSeconds)
        }
        entriesByURL[sourceURL] = entry
        persist()
    }

    func isCircuitOpen(for sourceURL: String, now: Date = .now) -> Bool {
        guard let until = entriesByURL[sourceURL]?.cooldownUntil else { return false }
        return until > now
    }

    func failureCount(for sourceURL: String) -> Int {
        entriesByURL[sourceURL]?.consecutiveFailures ?? 0
    }

    func cooledDownCount(now: Date = .now) -> Int {
        entriesByURL.values.filter { entry in
            guard let until = entry.cooldownUntil else { return false }
            return until > now
        }.count
    }

    /// Filters out sources currently in cooldown and sorts healthy sources ahead of flaky ones.
    /// If *every* source is in cooldown, falls back to keeping all sources so search never returns empty blindly.
    func partitionForAggregate(
        _ sources: [LegadoBookSource],
        now: Date = .now
    ) -> (active: [LegadoBookSource], skippedCount: Int) {
        guard !sources.isEmpty else { return ([], 0) }
        var active: [LegadoBookSource] = []
        var skipped = 0
        for source in sources {
            if isCircuitOpen(for: source.bookSourceUrl, now: now) {
                skipped += 1
            } else {
                active.append(source)
            }
        }
        if active.isEmpty {
            return (sources, 0)
        }
        active.sort { lhs, rhs in
            failureCount(for: lhs.bookSourceUrl) < failureCount(for: rhs.bookSourceUrl)
        }
        return (active, skipped)
    }

    func reset(sourceURL: String) {
        if entriesByURL.removeValue(forKey: sourceURL) != nil {
            persist()
        }
    }

    func resetAll() {
        guard !entriesByURL.isEmpty else { return }
        entriesByURL.removeAll()
        persist()
    }

    private func persist() {
        // Cap persisted records to avoid unbounded UserDefaults growth.
        if entriesByURL.count > 256 {
            let sorted = entriesByURL.sorted { $0.value.lastUpdatedAt > $1.value.lastUpdatedAt }
            entriesByURL = Dictionary(uniqueKeysWithValues: sorted.prefix(200).map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(entriesByURL) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
