import Foundation
import SwiftData
import Testing
@testable import NovelReader

@MainActor
struct SourceDataProtectionTests {
    private func source(_ name: String = "Upstream") throws -> LegadoBookSource {
        let data = try JSONSerialization.data(withJSONObject: [
            "bookSourceUrl": "https://source.test",
            "bookSourceName": name,
            "exploreUrl": "https://source.test/explore"
        ])
        return try JSONDecoder().decode(LegadoBookSource.self, from: data)
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "SourceDataProtectionTests.\(UUID().uuidString)")!
    }

    private func context() throws -> ModelContext {
        let container = try ModelContainer(for: BookSourceRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    @Test func parseCacheCachesSuccessAndFailureUntilExactJSONChanges() throws {
        let valid = try source().toPrettyJSONString()
        var cache = BookSourceParseCache()
        var attempts = 0
        let decode: (String) -> LegadoBookSource? = { raw in
            attempts += 1
            return try? JSONDecoder().decode(LegadoBookSource.self, from: Data(raw.utf8))
        }
        #expect(cache.source(for: valid, decode: decode)?.bookSourceName == "Upstream")
        #expect(cache.source(for: valid, decode: decode) != nil)
        #expect(attempts == 1)
        #expect(cache.source(for: "invalid", decode: decode) == nil)
        #expect(cache.source(for: "invalid", decode: decode) == nil)
        #expect(attempts == 2)
        #expect(cache.source(for: valid, decode: decode) != nil)
        #expect(attempts == 3)
        #expect(cache.source(for: valid + " ", decode: decode) != nil)
        #expect(attempts == 4)
    }

    @Test func modelAndDiscoverInvalidateSameURLRulesAndDisabledSources() throws {
        let old = try source("Old")
        let record = BookSourceRecord(sourceURL: old.bookSourceUrl, name: old.bookSourceName, rawJSON: old.toPrettyJSONString())
        let original = record.discoverySignature
        #expect(record.parsedSource?.bookSourceName == "Old")
        #expect(record.discoverySignature == original)
        record.rawJSON = try source("New").toPrettyJSONString()
        #expect(record.discoverySignature != original)
        #expect(record.parsedSource?.bookSourceName == "New")
        let changed = record.discoverySignature
        let cache = DiscoverExploreCache()
        cache.synchronizeSources([original])
        cache.kindsBySource[record.sourceURL] = []
        cache.synchronizeSources([changed])
        #expect(cache.kindsBySource[record.sourceURL] == nil)
        record.enabled = false
        #expect(record.discoverySignature != changed)
        record.rawJSON = "invalid"
        #expect(record.parsedSource == nil)
        record.rawJSON = old.toPrettyJSONString()
        #expect(record.parsedSource?.bookSourceName == "Old")
    }

    @Test func refreshPreservesUnbaselinedLocalJSONAndDeduplicatesBothInputs() async throws {
        let upstream = try source()
        let local = BookSourceRecord(sourceURL: upstream.bookSourceUrl, name: "Local", enabled: false, rawJSON: try source("Local").toPrettyJSONString())
        let duplicate = BookSourceRecord(sourceURL: upstream.bookSourceUrl, name: "Duplicate", rawJSON: upstream.toPrettyJSONString())
        let context = try context()
        context.insert(local)
        try context.save()
        let data = try JSONEncoder().encode([upstream, upstream])
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in data })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        let summary = await store.refreshAll(into: context, existingRecords: [local, duplicate])
        #expect(local.name == "Local")
        #expect(local.enabled == false)
        #expect(local.parsedSource?.bookSourceName == "Local")
        #expect(duplicate.name == "Duplicate")
        #expect(summary.skippedSources == 1)
        #expect(summary.updatedSources == 0)
        #expect(store.subscriptions.first?.lastSourceCount == 1)
    }

    @Test func unchangedBaselineUpgradesButLocalJSONAndEnabledEditsSurvive() async throws {
        let response = SubscriptionResponse(try source("One"))
        let context = try context()
        let sharedDefaults = defaults()
        let store = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { _ in try JSONEncoder().encode(response.source) })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        let first = await store.refreshAll(into: context, existingRecords: [])
        #expect(first.insertedSources == 1)
        let local = try #require(context.fetch(FetchDescriptor<BookSourceRecord>()).first)
        local.enabled = false
        response.source = try source("Two")
        let second = await store.refreshAll(into: context, existingRecords: [local])
        #expect(second.updatedSources == 1)
        #expect(local.name == "Two")
        #expect(local.enabled == false)
        local.rawJSON = try source("Edited").toPrettyJSONString()
        response.source = try source("Three")
        // A new store must use the last successfully saved baseline.
        let reloaded = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { _ in try JSONEncoder().encode(response.source) })
        let third = await reloaded.refreshAll(into: context, existingRecords: [local])
        #expect(third.skippedSources == 1)
        #expect(local.parsedSource?.bookSourceName == "Edited")
        #expect(local.enabled == false)
    }

    @Test func matchingExistingJSONCanEstablishBaselineWithoutOverwritingSwitch() async throws {
        let response = SubscriptionResponse(try source("One"))
        let local = BookSourceRecord(sourceURL: response.source.bookSourceUrl, name: "One", enabled: false, rawJSON: response.source.toPrettyJSONString())
        let context = try context()
        context.insert(local)
        try context.save()
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in try JSONEncoder().encode(response.source) })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        _ = await store.refreshAll(into: context, existingRecords: [local])
        response.source = try source("Two")
        let summary = await store.refreshAll(into: context, existingRecords: [local])
        #expect(summary.updatedSources == 1)
        #expect(local.name == "Two")
        #expect(local.enabled == false)
    }

    @Test func inFlightEditIsRecheckedAndSecondRefreshDoesNotStartRequest() async throws {
        let upstream = try source()
        let local = BookSourceRecord(sourceURL: upstream.bookSourceUrl, name: "Upstream", rawJSON: upstream.toPrettyJSONString())
        let context = try context()
        context.insert(local)
        try context.save()
        let gate = SubscriptionFetchGate()
        gate.additionalRequestData = try JSONEncoder().encode(upstream)
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in await gate.fetch() })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        let task = Task { await store.refreshAll(into: context, existingRecords: [local]) }
        await gate.waitUntilRequested()
        let duplicate = await store.refreshAll(into: context, existingRecords: [local])
        #expect(duplicate.updatedSubscriptions == 0)
        local.rawJSON = try source("WhileFetching").toPrettyJSONString()
        gate.finish(try JSONEncoder().encode(upstream))
        let result = await task.value
        #expect(gate.requestCount == 1)
        #expect(result.skippedSources == 1)
        #expect(local.parsedSource?.bookSourceName == "WhileFetching")
    }

    @Test func addingSubscriptionDuringFetchKeepsResultOnOriginalIdentity() async throws {
        let context = try context()
        let gate = SubscriptionFetchGate()
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in await gate.fetch() })
        let original = try #require(store.addSubscription(name: "Original", urlString: "https://subscription.test"))
        let task = Task { await store.refreshAll(into: context, existingRecords: []) }
        await gate.waitUntilRequested()
        let added = try #require(store.addSubscription(name: "Added while loading", urlString: "https://another.test"))
        gate.finish(try JSONEncoder().encode(source()))
        let result = await task.value
        #expect(result.updatedSubscriptions == 1)
        #expect(gate.requestCount == 1)
        #expect(store.subscriptions.first(where: { $0.id == original.id })?.lastUpdatedAt != nil)
        #expect(store.subscriptions.first(where: { $0.id == added.id })?.lastUpdatedAt == nil)
    }

    @Test func localSameURLInsertedAndSavedDuringFetchCannotBeUpsertedByResponse() async throws {
        let context = try context()
        let gate = SubscriptionFetchGate()
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in await gate.fetch() })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        let task = Task { await store.refreshAll(into: context, existingRecords: []) }
        await gate.waitUntilRequested()
        let localJSON = try source("Local rules").toPrettyJSONString()
        let local = BookSourceRecord(sourceURL: "https://source.test", name: "My local source", enabled: false, rawJSON: localJSON)
        context.insert(local)
        try context.save()
        gate.finish(try JSONEncoder().encode(source("Remote response")))
        let result = await task.value
        let saved = try #require(context.fetch(FetchDescriptor<BookSourceRecord>()).first)
        #expect(try context.fetchCount(FetchDescriptor<BookSourceRecord>()) == 1)
        #expect(saved.name == "My local source")
        #expect(saved.rawJSON == localJSON)
        #expect(saved.enabled == false)
        #expect(result.insertedSources == 0)
        #expect(result.updatedSources == 0)
        #expect(result.skippedSources == 1)
    }

    @Test func removedSubscriptionCannotInsertOrWriteTimestampAfterAwait() async throws {
        let context = try context()
        let gate = SubscriptionFetchGate()
        let store = BookSourceSubscriptionStore(defaults: defaults(), fetch: { _ in await gate.fetch() })
        let subscription = try #require(store.addSubscription(name: "Test", urlString: "https://subscription.test"))
        let task = Task { await store.refreshAll(into: context, existingRecords: []) }
        await gate.waitUntilRequested()
        store.removeSubscription(subscription.id)
        gate.finish(try JSONEncoder().encode(source()))
        let result = await task.value
        #expect(result.updatedSubscriptions == 0)
        #expect(store.subscriptions.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<BookSourceRecord>()) == 0)
    }

    @Test func failedSaveDoesNotAdvanceBaselineOrReportAppliedUpdates() async throws {
        enum SaveFailure: Error { case rejected }
        let response = SubscriptionResponse(try source("One"))
        let sharedDefaults = defaults()
        let context = try context()
        let local = BookSourceRecord(sourceURL: response.source.bookSourceUrl, name: "One", rawJSON: response.source.toPrettyJSONString())
        context.insert(local)
        try context.save()
        let store = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { _ in try JSONEncoder().encode(response.source) }, save: { context in
            if response.failSave { throw SaveFailure.rejected }
            try context.save()
        })
        _ = store.addSubscription(name: "Test", urlString: "https://subscription.test")
        _ = await store.refreshAll(into: context, existingRecords: [local])
        response.source = try source("Two")
        response.failSave = true
        let failed = await store.refreshAll(into: context, existingRecords: [local])
        #expect(failed.failedSubscriptions == 1)
        #expect(failed.updatedSources == 0)
        #expect(local.name == "One")
        // If the failed save advanced the baseline to Two, this successful retry would skip One.
        let reloaded = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { _ in try JSONEncoder().encode(response.source) })
        let retried = await reloaded.refreshAll(into: context, existingRecords: [local])
        #expect(retried.updatedSources == 1)
        #expect(local.name == "Two")
    }

    @Test func removingSubscriptionDeletesOnlyExclusiveTrackedSourcesWhenRequested() async throws {
        let sharedDefaults = defaults()
        let context = try context()
        let shared = LegadoBookSource(bookSourceUrl: "https://shared.test", bookSourceName: "Shared")
        let exclusive = LegadoBookSource(bookSourceUrl: "https://exclusive.test", bookSourceName: "Exclusive")
        let localOnly = BookSourceRecord(sourceURL: "https://local.test", name: "Local", rawJSON: LegadoBookSource(bookSourceUrl: "https://local.test", bookSourceName: "Local").toPrettyJSONString())
        context.insert(localOnly)
        try context.save()

        let store = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { url in
            if url.absoluteString.contains("sub-a") {
                return try JSONEncoder().encode([shared, exclusive])
            }
            return try JSONEncoder().encode([shared])
        })
        let subA = try #require(store.addSubscription(name: "Sub A", urlString: "https://sub-a.test/sources.json"))
        let subB = try #require(store.addSubscription(name: "Sub B", urlString: "https://sub-b.test/sources.json"))
        _ = await store.refreshAll(into: context, existingRecords: [localOnly])

        #expect(store.exclusiveTrackedSourceURLs(for: subA.id) == ["https://exclusive.test"])
        let removedCount = store.removeSubscription(subA.id, deleteTrackedSourcesIn: context)
        #expect(removedCount == 1)
        #expect(store.subscriptions.map(\.id) == [subB.id])
        let remainingURLs = Set(try context.fetch(FetchDescriptor<BookSourceRecord>()).map(\.sourceURL))
        #expect(remainingURLs == ["https://shared.test", "https://local.test"])
    }

    @Test func subscriptionRefreshOnePreservesLocalGroupAndTracksErrorsAndStaleAutoRefresh() async throws {
        let sharedDefaults = defaults()
        let context = try context()
        let response = SubscriptionResponse(LegadoBookSource(bookSourceUrl: "https://keepgroup.test", bookSourceName: "V1", bookSourceGroup: "默认组"))
        let store = BookSourceSubscriptionStore(defaults: sharedDefaults, fetch: { url in
            if url.absoluteString.contains("broken") {
                throw URLError(.notConnectedToInternet)
            }
            return try JSONEncoder().encode([response.source])
        })
        let goodSub = try #require(store.addSubscription(name: "好源", urlString: "https://good.test/sources.json"))
        let badSub = try #require(store.addSubscription(name: "断网源", urlString: "https://broken.test/sources.json"))

        // Initial pull of goodSub only
        let s1 = await store.refreshOne(subscriptionID: goodSub.id, into: context, existingRecords: [])
        #expect(s1.insertedSources == 1)
        let record = try #require(try context.fetch(FetchDescriptor<BookSourceRecord>()).first)
        record.groupName = "我的精选"
        record.enabled = false
        try context.save()

        // Remote updates name & group; refreshOne preserves user's custom groupName & enabled state
        response.source = LegadoBookSource(bookSourceUrl: "https://keepgroup.test", bookSourceName: "V2", bookSourceGroup: "远端新组")
        let s2 = await store.refreshOne(subscriptionID: goodSub.id, into: context, existingRecords: [record])
        #expect(s2.updatedSources == 1)
        #expect(record.name == "V2")
        #expect(record.groupName == "我的精选")
        #expect(record.enabled == false)

        // Broken subscription records lastErrorMessage
        let sBad = await store.refreshOne(subscriptionID: badSub.id, into: context, existingRecords: [record])
        #expect(sBad.failedSubscriptions == 1)
        #expect(store.subscriptions.first(where: { $0.id == badSub.id })?.lastErrorMessage?.isEmpty == false)

        // Stale auto-refresh skips when disabled, runs when enabled
        let skipped = await store.refreshStaleIfNeeded(into: context, existingRecords: [record], maxAgeSeconds: 0)
        #expect(skipped.updatedSubscriptions == 0)
        store.autoRefreshEnabled = true
        let ran = await store.refreshStaleIfNeeded(
            into: context,
            existingRecords: [record],
            maxAgeSeconds: 60,
            now: Date().addingTimeInterval(120)
        )
        #expect(ran.updatedSubscriptions == 1)
    }
}

@MainActor
private final class SubscriptionResponse {
    var source: LegadoBookSource
    var failSave = false
    init(_ source: LegadoBookSource) { self.source = source }
}

@MainActor
private final class SubscriptionFetchGate {
    private var continuations: [CheckedContinuation<Data, Never>] = []
    private var requested: CheckedContinuation<Void, Never>?
    private(set) var requestCount = 0
    private var finishedData: Data?
    var additionalRequestData: Data?

    func fetch() async -> Data {
        requestCount += 1
        if let finishedData { return finishedData }
        if requestCount > 1, let additionalRequestData { return additionalRequestData }
        requested?.resume()
        requested = nil
        return await withCheckedContinuation { continuations.append($0) }
    }

    func waitUntilRequested() async {
        if requestCount > 0 { return }
        await withCheckedContinuation { requested = $0 }
    }

    func finish(_ data: Data) {
        finishedData = data
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume(returning: data) }
    }
}
