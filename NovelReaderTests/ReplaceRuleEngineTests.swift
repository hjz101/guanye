import Foundation
import XCTest
@testable import NovelReader

final class ReplaceRuleEngineTests: XCTestCase {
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
}
