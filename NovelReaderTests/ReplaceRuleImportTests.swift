import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class ReplaceRuleImportTests: XCTestCase {
    func testRepeatedAndSameBatchImportsAreIdempotentAndPreserveUserEdits() throws {
        let container = try ModelContainer(for: ReplaceRule.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let a = rule(pattern: "广告")
        let b = rule(pattern: "水印")
        let first = try ReplaceRuleImporter.importRules([a, a, b], into: context)
        XCTAssertEqual(first.inserted, 2)
        XCTAssertEqual(first.skipped, 1)
        let originals = try context.fetch(FetchDescriptor<ReplaceRule>())
        let existing = try XCTUnwrap(originals.first { $0.pattern == a.pattern })
        existing.name = "用户改名"
        existing.isEnabled = false
        try context.save()
        let identities = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, $0.createdAt) })
        let second = try ReplaceRuleImporter.importRules([a, b, a], into: context)
        XCTAssertEqual(second.inserted, 0)
        XCTAssertEqual(second.skipped, 3)
        let after = try context.fetch(FetchDescriptor<ReplaceRule>())
        XCTAssertEqual(after.count, 2)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0.createdAt) }), identities)
        XCTAssertEqual(existing.name, "用户改名")
        XCTAssertFalse(existing.isEnabled)
    }

    func testDifferentReplacementRegexScopeAndSignificantWhitespaceRemainDistinct() throws {
        let container = try ModelContainer(for: ReplaceRule.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let snapshots = [
            rule(pattern: "a", replacement: "b"),
            rule(pattern: "a", replacement: "c"),
            rule(pattern: "a", replacement: "b", isRegex: true),
            rule(pattern: "a", replacement: "b", scope: "书"),
            rule(pattern: " a", replacement: "b"),
            rule(pattern: "a", replacement: " b")
        ]
        XCTAssertEqual(try ReplaceRuleImporter.importRules(snapshots, into: context).inserted, 6)
        XCTAssertEqual(try ReplaceRuleImporter.importRules(snapshots, into: context).inserted, 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReplaceRule>()), 6)
    }

    func testDuplicateImportDoesNotApplyTheSameTransformationTwice() throws {
        let container = try ModelContainer(for: ReplaceRule.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let transformation = rule(pattern: "x", replacement: "xx")
        _ = try ReplaceRuleImporter.importRules([transformation], into: context)
        _ = try ReplaceRuleImporter.importRules([transformation], into: context)
        let persisted = try context.fetch(FetchDescriptor<ReplaceRule>()).map(\.snapshot)
        XCTAssertEqual(ReplaceRuleEngine.apply(rules: persisted, to: "x", bookTitle: ""), "xx")
    }

    private func rule(pattern: String, replacement: String = "", isRegex: Bool = false, scope: String = "") -> ReplaceRuleSnapshot {
        ReplaceRuleSnapshot(name: pattern, pattern: pattern, replacement: replacement, isRegex: isRegex, isEnabled: true, scope: scope)
    }
}
