import Foundation
import XCTest
@testable import NovelReader

final class ReplaceRuleEngineTests: XCTestCase {
    func testCanonicallyEqualReplacementStillTracksItsActualUTF16Length() {
        let raw = "é before 目标!"
        let target = (raw as NSString).range(of: "目标!")
        let rule = ReplaceRuleSnapshot(name: "canonical", pattern: "é", replacement: "e\u{301}", isRegex: false, isEnabled: true, scope: "")
        let traced = ReplaceRuleEngine.apply(rules: [rule], to: raw, bookTitle: "测试", tracking: [target])
        XCTAssertEqual((traced.text as NSString).length, (raw as NSString).length + 1)
        XCTAssertEqual(traced.ranges[0].range, (traced.text as NSString).range(of: "目标!"))
        XCTAssertFalse(traced.ranges[0].wasReplaced)
    }

    func testTrackingKeepsWholeChapterRegexTemplatesLiteralRulesAndScope() throws {
        let raw = "前缀\r\n第一段 A12\r\n第二段 目标!\n尾段目标"
        let target = (raw as NSString).range(of: "目标!")
        let rules = [
            ReplaceRuleSnapshot(name: "跨CRLF模板", pattern: "A(\\d+)\\r\\n第二段", replacement: "$1 合并", isRegex: true, isEnabled: true, scope: "测试"),
            ReplaceRuleSnapshot(name: "字面前缀", pattern: "前缀\r\n", replacement: "", isRegex: false, isEnabled: true, scope: ""),
            ReplaceRuleSnapshot(name: "未启用", pattern: "目标", replacement: "X", isRegex: false, isEnabled: false, scope: ""),
            ReplaceRuleSnapshot(name: "不同书籍", pattern: "目标", replacement: "X", isRegex: false, isEnabled: true, scope: "别的书")
        ]
        let traced = ReplaceRuleEngine.apply(rules: rules, to: raw, bookTitle: "测试", tracking: [target])
        XCTAssertEqual(traced.text, "第一段 12 合并 目标!\n尾段目标")
        XCTAssertEqual(traced.text, ReplaceRuleEngine.apply(rules: rules, to: raw, bookTitle: "测试"))
        XCTAssertEqual(traced.ranges[0].range, (traced.text as NSString).range(of: "目标!"))
        XCTAssertFalse(traced.ranges[0].wasReplaced)
    }

    func testRegexLiteralScopeAndLegadoImport() throws {
        let json = """
        [
          {"name":"去网址广告","pattern":"请记住本站域名：[^\\n]+","replacement":"","isRegex":true,"isEnabled":true,"scope":""},
          {"name":"特定书名替换","pattern":"错别字","replacement":"正确字","isRegex":false,"isEnabled":true,"scope":"长安夜行录"},
          {"name":"非法正则兜底","pattern":"[unclosed","replacement":"","isRegex":true,"isEnabled":true,"scope":""}
        ]
        """
        let rules = try ReplaceRuleEngine.decodeLegadoRules(from: Data(json.utf8))
        XCTAssertEqual(rules.count, 3)

        let raw = "正文开始。\n请记住本站域名：www.example.com\n这里有一个错别字。"
        let cleanedTarget = ReplaceRuleEngine.apply(rules: rules, to: raw, bookTitle: "长安夜行录")
        XCTAssertFalse(cleanedTarget.contains("www.example.com"))
        XCTAssertTrue(cleanedTarget.contains("正确字"))

        let cleanedOther = ReplaceRuleEngine.apply(rules: rules, to: raw, bookTitle: "星环守望者")
        XCTAssertFalse(cleanedOther.contains("www.example.com"))
        XCTAssertTrue(cleanedOther.contains("错别字"))
    }

    func testCatastrophicBacktrackingRegexAbortsWithinTimeoutAndPreservesText() {
        let evil = ReplaceRuleSnapshot(
            name: "灾难回溯",
            pattern: "(a+)+$",
            replacement: "X",
            isRegex: true,
            isEnabled: true,
            scope: ""
        )
        let followUp = ReplaceRuleSnapshot(
            name: "后续正常规则",
            pattern: "!",
            replacement: "。",
            isRegex: true,
            isEnabled: true,
            scope: ""
        )
        let pathological = String(repeating: "a", count: 40) + "!"
        let tailRange = NSRange(location: 40, length: 1)

        let started = ProcessInfo.processInfo.systemUptime
        let result = ReplaceRuleEngine.apply(
            rules: [evil, followUp],
            to: pathological,
            bookTitle: "测试书",
            tracking: [tailRange],
            regexTimeout: 0.08
        )
        let elapsed = ProcessInfo.processInfo.systemUptime - started

        XCTAssertLessThan(elapsed, 1.0, "Catastrophic regex should abort promptly at deadline")
        XCTAssertEqual(result.text, String(repeating: "a", count: 40) + "。")
        XCTAssertTrue(result.ranges[0].wasReplaced)
        XCTAssertEqual(result.ranges[0].range, NSRange(location: 40, length: 1))
    }
}
