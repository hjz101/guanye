import CryptoKit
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
    var lastErrorMessage: String? = nil

    init(
        id: UUID = UUID(),
        name: String,
        urlString: String,
        lastUpdatedAt: Date? = nil,
        lastSourceCount: Int = 0,
        lastErrorMessage: String? = nil
    ) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.lastUpdatedAt = lastUpdatedAt
        self.lastSourceCount = lastSourceCount
        self.lastErrorMessage = lastErrorMessage
    }
}

/// Manages saved remote book-source subscription URLs and one-tap incremental updates.
@Observable
@MainActor
final class BookSourceSubscriptionStore {
    static let shared = BookSourceSubscriptionStore()

    private enum Keys {
        static let subscriptions = "legado.sourceSubscriptions.v1"
        static let appliedJSON = "legado.sourceSubscriptions.appliedJSON.v1"
        static let autoRefresh = "legado.sourceSubscriptions.autoRefresh.v1"
    }

    struct RefreshSummary: Sendable {
        let updatedSubscriptions: Int
        let failedSubscriptions: Int
        let insertedSources: Int
        let updatedSources: Int
        let skippedSources: Int

        static let empty = RefreshSummary(updatedSubscriptions: 0, failedSubscriptions: 0, insertedSources: 0, updatedSources: 0, skippedSources: 0)
    }

    private let defaults: UserDefaults
    private let fetch: @MainActor (URL) async throws -> Data
    private let save: (ModelContext) throws -> Void
    private var appliedJSON: [String: [String: String]] = [:]
    private var isHydrating = false
    var subscriptions: [BookSourceSubscription] = [] {
        didSet {
            if !isHydrating {
                persist()
            }
        }
    }
    var isRefreshing = false
    var autoRefreshEnabled: Bool = false {
        didSet {
            if !isHydrating {
                defaults.set(autoRefreshEnabled, forKey: Keys.autoRefresh)
            }
        }
    }

    init(
        defaults: UserDefaults = .standard,
        fetch: @escaping @MainActor (URL) async throws -> Data = { url in
            guard WebArticleImporter.isSafePublicURL(url) else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url, timeoutInterval: 25)
            req.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            let redirectDelegate = WebArticleImporter.SafeRedirectDelegate()
            let (data, response) = try await URLSession.shared.data(for: req, delegate: redirectDelegate)
            if redirectDelegate.didBlockRedirect {
                throw URLError(.badURL)
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            guard data.count <= 16 * 1024 * 1024 else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            return data
        },
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.defaults = defaults
        self.fetch = fetch
        self.save = save
        isHydrating = true
        load()
        isHydrating = false
    }

    @discardableResult
    func addSubscription(name: String, urlString: String) -> BookSourceSubscription? {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmedURL),
              WebArticleImporter.isSafePublicURL(parsed) else {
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
        _ = removeSubscription(id, deleteTrackedSourcesIn: nil)
    }

    /// Returns source URLs tracked by `id` that are not also tracked by any other subscription.
    func exclusiveTrackedSourceURLs(for id: UUID) -> Set<String> {
        guard let mine = appliedJSON[id.uuidString], !mine.isEmpty else { return [] }
        var otherURLs = Set<String>()
        for (subID, map) in appliedJSON where subID != id.uuidString {
            otherURLs.formUnion(map.keys)
        }
        return Set(mine.keys).subtracting(otherURLs)
    }

    /// Removes the subscription entry and optionally deletes its exclusively tracked `BookSourceRecord`s.
    @discardableResult
    func removeSubscription(_ id: UUID, deleteTrackedSourcesIn modelContext: ModelContext?) -> Int {
        let exclusiveURLs = exclusiveTrackedSourceURLs(for: id)
        subscriptions.removeAll { $0.id == id }
        appliedJSON.removeValue(forKey: id.uuidString)
        persist()

        guard let modelContext, !exclusiveURLs.isEmpty else { return 0 }
        let allRecords = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        var deleted = 0
        for record in allRecords where exclusiveURLs.contains(record.sourceURL) {
            LegadoRuntimeStore.shared.purgeAllData(forSourceKey: record.sourceURL)
            modelContext.delete(record)
            deleted += 1
        }
        if deleted > 0 {
            try? save(modelContext)
        }
        return deleted
    }

    /// Fetches all saved subscriptions and merges decoded `LegadoBookSource` entries by `bookSourceUrl`.
    func refreshAll(into modelContext: ModelContext, existingRecords: [BookSourceRecord]) async -> RefreshSummary {
        await refresh(subscriptions: subscriptions, into: modelContext, existingRecords: existingRecords)
    }

    /// Fetches a single saved subscription by ID and merges incrementally.
    func refreshOne(
        subscriptionID: UUID,
        into modelContext: ModelContext,
        existingRecords: [BookSourceRecord]
    ) async -> RefreshSummary {
        guard let target = subscriptions.first(where: { $0.id == subscriptionID }) else { return .empty }
        return await refresh(subscriptions: [target], into: modelContext, existingRecords: existingRecords)
    }

    /// Automatically refreshes subscriptions older than `maxAgeSeconds` when `autoRefreshEnabled` is on.
    func refreshStaleIfNeeded(
        into modelContext: ModelContext,
        existingRecords: [BookSourceRecord],
        maxAgeSeconds: TimeInterval = 24 * 3600,
        now: Date = .now
    ) async -> RefreshSummary {
        guard autoRefreshEnabled, !isRefreshing, !subscriptions.isEmpty else { return .empty }
        let stale = subscriptions.filter { sub in
            guard let last = sub.lastUpdatedAt else { return true }
            return now.timeIntervalSince(last) >= maxAgeSeconds
        }
        guard !stale.isEmpty else { return .empty }
        return await refresh(subscriptions: stale, into: modelContext, existingRecords: existingRecords)
    }

    private func refresh(
        subscriptions requestedSubscriptions: [BookSourceSubscription],
        into modelContext: ModelContext,
        existingRecords: [BookSourceRecord]
    ) async -> RefreshSummary {
        guard !isRefreshing, !requestedSubscriptions.isEmpty else { return .empty }
        isRefreshing = true
        defer { isRefreshing = false }
        var okSubs = 0
        var failSubs = 0
        var inserted = 0
        var updated = 0
        var skipped = 0

        for subscription in requestedSubscriptions {
            guard !Task.isCancelled else { break }
            guard subscriptions.contains(where: { $0.id == subscription.id && $0.urlString == subscription.urlString }) else { continue }
            guard let url = URL(string: subscription.urlString),
                  WebArticleImporter.isSafePublicURL(url) else {
                if let idx = subscriptions.firstIndex(where: { $0.id == subscription.id }) {
                    subscriptions[idx].lastErrorMessage = "无效或不安全的订阅链接"
                    persist()
                }
                failSubs += 1
                continue
            }
            do {
                let data = try await fetch(url)
                guard !Task.isCancelled else { break }
                guard let currentIndex = subscriptions.firstIndex(where: { $0.id == subscription.id && $0.urlString == subscription.urlString }) else { continue }
                let decoded = try LegadoBookSource.decodeSources(from: data)
                var seenURLs: Set<String> = []
                let uniqueSources = decoded.filter { seenURLs.insert($0.bookSourceUrl).inserted }
                // The caller's snapshot predates the fetch. Re-read saved and pending local
                // sources before merging so a concurrent insert cannot become a unique upsert.
                let currentRecords = try modelContext.fetch(FetchDescriptor<BookSourceRecord>())
                let currentIDs = Set(currentRecords.map(\.persistentModelID))
                var byURL: [String: BookSourceRecord] = [:]
                // Historical duplicates retain the first supplied, still-present merge target.
                for record in existingRecords where currentIDs.contains(record.persistentModelID) && byURL[record.sourceURL] == nil {
                    byURL[record.sourceURL] = record
                }
                for record in currentRecords where byURL[record.sourceURL] == nil {
                    byURL[record.sourceURL] = record
                }
                var nextBaseline = appliedJSON[subscription.id.uuidString] ?? [:]
                var insertedRecords: [BookSourceRecord] = []
                var previousValues: [(BookSourceRecord, String, String, String, Date)] = []
                var subscriptionUpdated = 0
                var subscriptionSkipped = 0
                // No await between examining current JSON, applying changes and saving.
                for src in uniqueSources {
                    let rawJSON = src.toPrettyJSONString()
                    let rawDigest = Self.baselineDigest(for: rawJSON)
                    if let existing = byURL[src.bookSourceUrl] {
                        let baseline = nextBaseline[src.bookSourceUrl]
                        let existingDigest = Self.baselineDigest(for: existing.rawJSON)
                        let matchesBaseline = baseline.map { $0 == existingDigest || $0 == existing.rawJSON }
                            ?? (existing.rawJSON == rawJSON)
                        guard matchesBaseline else {
                            subscriptionSkipped += 1
                            continue
                        }
                        nextBaseline[src.bookSourceUrl] = rawDigest
                        // Preserve user-customized non-empty local groupName while updating remote fields.
                        let preservedGroup = existing.groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (src.bookSourceGroup ?? "")
                            : existing.groupName
                        guard existing.rawJSON != rawJSON || existing.name != src.bookSourceName || existing.groupName != preservedGroup else { continue }
                        previousValues.append((existing, existing.name, existing.groupName, existing.rawJSON, existing.updatedAt))
                        existing.name = src.bookSourceName
                        existing.groupName = preservedGroup
                        existing.rawJSON = rawJSON
                        existing.updatedAt = .now
                        subscriptionUpdated += 1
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
                        insertedRecords.append(rec)
                        nextBaseline[src.bookSourceUrl] = rawDigest
                    }
                }
                do {
                    try save(modelContext)
                } catch {
                    // Restore only this batch; rollback() would discard unrelated user edits.
                    for (record, name, group, json, date) in previousValues {
                        record.name = name
                        record.groupName = group
                        record.rawJSON = json
                        record.updatedAt = date
                    }
                    for record in insertedRecords {
                        byURL.removeValue(forKey: record.sourceURL)
                        modelContext.delete(record)
                    }
                    throw error
                }
                appliedJSON[subscription.id.uuidString] = nextBaseline
                subscriptions[currentIndex].lastUpdatedAt = .now
                subscriptions[currentIndex].lastSourceCount = uniqueSources.count
                subscriptions[currentIndex].lastErrorMessage = nil
                inserted += insertedRecords.count
                updated += subscriptionUpdated
                skipped += subscriptionSkipped
                okSubs += 1
                persist()
            } catch {
                if let idx = subscriptions.firstIndex(where: { $0.id == subscription.id }) {
                    subscriptions[idx].lastErrorMessage = error.localizedDescription
                    persist()
                }
                failSubs += 1
            }
        }
        return RefreshSummary(
            updatedSubscriptions: okSubs,
            failedSubscriptions: failSubs,
            insertedSources: inserted,
            updatedSources: updated,
            skippedSources: skipped
        )
    }

    private static func baselineDigest(for json: String) -> String {
        let hash = SHA256.hash(data: Data(json.utf8))
        return "sha256:" + hash.map { String(format: "%02x", $0) }.joined()
    }

    private func load() {
        autoRefreshEnabled = defaults.bool(forKey: Keys.autoRefresh)
        var needsCompaction = false
        if let data = defaults.data(forKey: Keys.appliedJSON),
           var decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
            // Migrate legacy full-JSON baselines to compact SHA-256 digests so UserDefaults never overflows.
            for (subID, entries) in decoded {
                var compacted: [String: String] = [:]
                compacted.reserveCapacity(entries.count)
                for (url, value) in entries {
                    if value.hasPrefix("sha256:") {
                        compacted[url] = value
                    } else {
                        compacted[url] = Self.baselineDigest(for: value)
                        needsCompaction = true
                    }
                }
                decoded[subID] = compacted
            }
            appliedJSON = decoded
        }
        guard let data = defaults.data(forKey: Keys.subscriptions),
              let decoded = try? JSONDecoder().decode([BookSourceSubscription].self, from: data) else {
            subscriptions = []
            return
        }
        subscriptions = decoded
        if needsCompaction {
            persist()
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(subscriptions) else { return }
        defaults.set(data, forKey: Keys.subscriptions)
        if let data = try? JSONEncoder().encode(appliedJSON) {
            defaults.set(data, forKey: Keys.appliedJSON)
        }
    }
}
