import Foundation
import SwiftUI
import Testing
import UIKit
@testable import NovelReader

struct PerformanceAndStabilityRegressionTests {

    @Test("AppResolvedFontCache memoizes per revision and flushes on signal bump")
    func fontCacheMemoizesAndFlushes() {
        let revBefore = AppGlobalFontSignal.shared.revisionSnapshot
        var buildCount = 0
        let key = AppResolvedFontCache.Key(revision: revBefore, kind: 0, code: 150, weightCode: 3, designCode: 0)

        _ = AppResolvedFontCache.shared.value(for: key) {
            buildCount += 1
            return Font.systemUnoverridden(size: 15)
        }
        _ = AppResolvedFontCache.shared.value(for: key) {
            buildCount += 1
            return Font.systemUnoverridden(size: 15)
        }
        #expect(buildCount == 1)

        // Bumping global font signal must clear cache so updated fonts rebuild cleanly
        AppGlobalFontSignal.shared.bump()
        let revAfter = AppGlobalFontSignal.shared.revisionSnapshot
        #expect(revAfter != revBefore)

        _ = AppResolvedFontCache.shared.value(for: key) {
            buildCount += 1
            return Font.systemUnoverridden(size: 15)
        }
        #expect(buildCount == 2)
    }

    @Test("BookSourceRecord.discoverySignature detects single-byte rule changes without storing rawJSON")
    func bookSourceDiscoverySignatureDetectsEdits() {
        let record = BookSourceRecord(
            sourceURL: "https://example.com/src",
            name: "测试书源",
            rawJSON: #"{"bookSourceUrl":"https://example.com/src","bookSourceName":"测试书源"}"#
        )
        let sig1 = record.discoverySignature
        let sig2 = record.discoverySignature
        #expect(sig1 == sig2)

        record.rawJSON = #"{"bookSourceUrl":"https://example.com/src","bookSourceName":"测试书源2"}"#
        let sig3 = record.discoverySignature
        #expect(sig3 != sig1)
    }

    @Test("Multi-frame animated image byte cost sums all frames to enforce NSCache totalCostLimit")
    func animatedImageByteCostAccountsForAllFrames() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
        let frame = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let singleCost = LoadingAnimationStore.decodedImageByteCost(frame)
        let animated = UIImage.animatedImage(with: [frame, frame, frame, frame], duration: 0.4)!
        let multiCost = LoadingAnimationStore.decodedImageByteCost(animated)
        #expect(singleCost > 0)
        #expect(multiCost == singleCost * 4)
    }

    @Test("CoverImageCache memoryImage returns nil cleanly on miss and honors trimMemoryCache")
    func coverImageCacheMemoryLookupIsSafe() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverCachePerfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = CoverImageCache(directory: tempDir)
        // Missing raw URL must return nil immediately without throwing or crashing
        #expect(cache.memoryImage(for: "https://example.com/missing.jpg") == nil)
        cache.trimMemoryCache()
        #expect(cache.memoryImage(for: "https://example.com/missing.jpg") == nil)
    }

    @Test("DiscoverExploreCache enforces maxBooksCacheEntries cap and trims under memory pressure")
    @MainActor
    func discoverExploreCacheEnforcesBounds() {
        let cache = DiscoverExploreCache(storageURL: nil, loadSynchronously: true)
        let sample = [SearchBookResult(
            id: "b1",
            title: "测试书",
            author: "作者",
            intro: "",
            coverURL: nil,
            bookURL: "https://example.com/b1",
            tocURL: "",
            latestChapter: nil,
            sourceName: "源",
            sourceIdentifier: "https://example.com",
            sourceType: .legadoSource
        )]
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for idx in 0..<(DiscoverExploreCache.maxBooksCacheEntries + 12) {
            cache.storeBooks(sample, forKey: "src::\(idx)", at: base.addingTimeInterval(TimeInterval(idx)))
        }
        #expect(cache.booksByKey.count <= DiscoverExploreCache.maxBooksCacheEntries)
        cache.trimForMemoryPressure(keepRecentBookKeys: 10)
        #expect(cache.booksByKey.count == 10)
    }

    @Test("MangaBubbleTranslatorStore bounds in-memory pages and clears cleanly on memory warning")
    @MainActor
    func mangaBubbleTranslatorBoundsMemoryCache() {
        let suiteName = "BubbleCapTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MangaBubbleTranslatorStore(defaults: defaults)
        for idx in 0..<(MangaBubbleTranslatorStore.maxCachedPages + 10) {
            store.storeInMemory([], for: "page-\(idx)")
        }
        #expect(store.bubblesByKey.count == MangaBubbleTranslatorStore.maxCachedPages)
        #expect(store.bubbles(for: "page-0") == nil)
        #expect(store.bubbles(for: "page-\(MangaBubbleTranslatorStore.maxCachedPages + 9)") != nil)
        store.clearMemoryCache()
        #expect(store.bubblesByKey.isEmpty)
    }

    @Test("SourceCircuitBreakerStore trips after threshold, deprioritizes flaky sources, and resets on success")
    @MainActor
    func sourceCircuitBreakerTripsAndRecovers() {
        let suiteName = "CircuitBreakerTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let breaker = SourceCircuitBreakerStore(defaults: defaults, failureThreshold: 3, cooldownSeconds: 600)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let fast = LegadoBookSource(bookSourceUrl: "https://fast.example", bookSourceName: "快源")
        let flaky = LegadoBookSource(bookSourceUrl: "https://flaky.example", bookSourceName: "偶发慢源")
        let dead = LegadoBookSource(bookSourceUrl: "https://dead.example", bookSourceName: "超时死源")

        breaker.recordFailure(sourceURL: flaky.bookSourceUrl, reason: "timeout", now: now)
        breaker.recordFailure(sourceURL: dead.bookSourceUrl, reason: "timeout", now: now)
        breaker.recordFailure(sourceURL: dead.bookSourceUrl, reason: "timeout", now: now)
        breaker.recordFailure(sourceURL: dead.bookSourceUrl, reason: "timeout", now: now)

        #expect(breaker.isCircuitOpen(for: dead.bookSourceUrl, now: now) == true)
        #expect(breaker.isCircuitOpen(for: flaky.bookSourceUrl, now: now) == false)

        let part = breaker.partitionForAggregate([dead, flaky, fast], now: now)
        #expect(part.skippedCount == 1)
        #expect(part.active.map(\.bookSourceUrl) == ["https://fast.example", "https://flaky.example"])

        // Success immediately clears circuit
        breaker.recordSuccess(sourceURL: dead.bookSourceUrl)
        #expect(breaker.isCircuitOpen(for: dead.bookSourceUrl, now: now) == false)
    }
}
