import Foundation
import Observation
import SwiftData

/// Persisted remote book-source subscription entry (e.g. raw JSON URL of Legado 3.0 sources).
struct BookSourceSubscription: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var urlString: String
    var lastUpdatedAt: Date?
    var lastSourceCount: Int

    init(
        id: UUID = UUID(),
        name: String,
        urlString: String,
        lastUpdatedAt: Date? = nil,
        lastSourceCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.lastUpdatedAt = lastUpdatedAt
        self.lastSourceCount = lastSourceCount
    }
}

/// Manages saved remote book-source subscription URLs and one-tap incremental updates.
@Observable
@MainActor
final class BookSourceSubscriptionStore {
    static let shared = BookSourceSubscriptionStore()

    private enum Keys {
        static let subscriptions = "legado.sourceSubscriptions.v1"
    }

    struct RefreshSummary: Sendable {
        let updatedSubscriptions: Int
        let failedSubscriptions: Int
        let insertedSources: Int
        let updatedSources: Int
    }

    private let defaults: UserDefaults
    var subscriptions: [BookSourceSubscription] = []
    var isRefreshing = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    @discardableResult
    func addSubscription(name: String, urlString: String) -> BookSourceSubscription? {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmedURL),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = cleanName.isEmpty ? (parsed.host ?? "书源订阅") : cleanName
        if let idx = subscriptions.firstIndex(where: { $0.urlString == trimmedURL }) {
            subscriptions[idx].name = resolvedName
            persist()
            return subscriptions[idx]
        }
        let sub = BookSourceSubscription(name: resolvedName, urlString: trimmedURL)
        subscriptions.insert(sub, at: 0)
        persist()
        return sub
    }

    func removeSubscription(_ id: UUID) {
        subscriptions.removeAll { $0.id == id }
        persist()
    }

    /// Fetches all saved subscriptions and merges decoded `LegadoBookSource` entries by `bookSourceUrl`.
    func refreshAll(into modelContext: ModelContext, existingRecords: [BookSourceRecord]) async -> RefreshSummary {
        guard !subscriptions.isEmpty else {
            return RefreshSummary(updatedSubscriptions: 0, failedSubscriptions: 0, insertedSources: 0, updatedSources: 0)
        }
        isRefreshing = true
        defer { isRefreshing = false }

        var byURL: [String: BookSourceRecord] = Dictionary(uniqueKeysWithValues: existingRecords.map { ($0.sourceURL, $0) })
        var okSubs = 0
        var failSubs = 0
        var inserted = 0
        var updated = 0

        for idx in subscriptions.indices {
            guard let url = URL(string: subscriptions[idx].urlString) else {
                failSubs += 1
                continue
            }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    failSubs += 1
                    continue
                }
                let decoded = try LegadoBookSource.decodeSources(from: data)
                for src in decoded {
                    let rawJSON = src.toPrettyJSONString()
                    if let existing = byURL[src.bookSourceUrl] {
                        existing.name = src.bookSourceName
                        existing.groupName = src.bookSourceGroup ?? ""
                        existing.rawJSON = rawJSON
                        existing.updatedAt = .now
                        updated += 1
                    } else {
                        let rec = BookSourceRecord(
                            sourceURL: src.bookSourceUrl,
                            name: src.bookSourceName,
                            groupName: src.bookSourceGroup ?? "",
                            enabled: src.enabled,
                            rawJSON: rawJSON
                        )
                        modelContext.insert(rec)
                        byURL[src.bookSourceUrl] = rec
                        inserted += 1
                    }
                }
                subscriptions[idx].lastUpdatedAt = .now
                subscriptions[idx].lastSourceCount = decoded.count
                okSubs += 1
            } catch {
                failSubs += 1
            }
        }

        try? modelContext.save()
        persist()
        return RefreshSummary(
            updatedSubscriptions: okSubs,
            failedSubscriptions: failSubs,
            insertedSources: inserted,
            updatedSources: updated
        )
    }

    private func load() {
        guard let data = defaults.data(forKey: Keys.subscriptions),
              let decoded = try? JSONDecoder().decode([BookSourceSubscription].self, from: data) else {
            subscriptions = []
            return
        }
        subscriptions = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(subscriptions) else { return }
        defaults.set(data, forKey: Keys.subscriptions)
    }
}
