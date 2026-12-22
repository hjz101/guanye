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
}
