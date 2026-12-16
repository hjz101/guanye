import Foundation
import XCTest
@testable import NovelReader

final class BookSourceFusionPhase2Tests: XCTestCase {

    func testGroupTagHelperAddsReplacesAndCleansInvalidTagsWhilePreservingUserGroups() {
        let initial = "精选小说,起点,搜索失效"

        let updated = BookSourceGroupTagHelper.applyingInvalidTags([.tocFailed, .timeout], to: initial)
        XCTAssertEqual(updated, "精选小说,起点,目录失效,网络超时")

        let cleaned = BookSourceGroupTagHelper.applyingInvalidTags([], to: updated)
        XCTAssertEqual(cleaned, "精选小说,起点")
    }

    func testClassifyFailureDetectsTimeoutAndJSErrors() {
        let timeoutTags = BookSourceGroupTagHelper.classifyFailure(
            stage: .searchFailed,
            errorMessage: "The request timed out."
        )
        XCTAssertEqual(timeoutTags, [.searchFailed, .timeout])

        let jsTags = BookSourceGroupTagHelper.classifyFailure(
            stage: .contentFailed,
            errorMessage: "JS 规则错误：ReferenceError: foo is not defined"
        )
        XCTAssertEqual(jsTags, [.contentFailed, .jsError])
    }

    func testHealthRecordDecodesLegacyPayloadWithoutInvalidTags() throws {
        let legacyJSON = """
        {
          "sourceURL": "legacy-source",
          "latencyMs": 420,
          "tier": "极速",
          "resultCount": 12,
          "successCount": 3,
          "failCount": 0,
          "lastCheckedAt": 0
        }
        """
        let decoded = try JSONDecoder().decode(BookSourceHealthRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.tier, .fast)
        XCTAssertTrue(decoded.resolvedInvalidTags.isEmpty)
    }

    @MainActor
    func testHealthStorePersistsAndClearsInvalidTags() {
        let suiteName = "BookSourceFusionPhase2Tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BookSourceHealthStore(defaults: defaults)
        store.recordFailure(sourceURL: "src-a", reason: "目录为空", invalidTags: [.tocFailed])
        XCTAssertEqual(store.record(for: "src-a")?.resolvedInvalidTags, ["目录失效"])

        store.recordSuccess(sourceURL: "src-a", latencyMs: 320, resultCount: 8)
        XCTAssertEqual(store.record(for: "src-a")?.tier, .fast)
        XCTAssertTrue(store.record(for: "src-a")?.resolvedInvalidTags.isEmpty == true)
    }

    func testCheckConfigClampsBoundsAndRoundTrips() throws {
        var cfg = BookSourceCheckConfig()
        cfg.concurrency = 99
        cfg.timeoutSeconds = 2
        cfg.testKeyword = "   "

        XCTAssertEqual(cfg.clampedConcurrency, 12)
        XCTAssertEqual(cfg.clampedTimeoutSeconds, 5)
        XCTAssertEqual(cfg.effectiveKeyword, "斗破")

        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(BookSourceCheckConfig.self, from: data)
        XCTAssertEqual(decoded, cfg)
    }
}
