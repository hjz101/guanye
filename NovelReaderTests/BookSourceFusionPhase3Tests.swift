import XCTest
@testable import NovelReader

final class BookSourceFusionPhase3Tests: XCTestCase {

    func testCookieExportImportAndClearRoundTrip() {
        let suiteName = "BookSourceFusionPhase3Tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LegadoRuntimeStore(defaults: defaults)
        let sourceKey = "source.example.com"
        let host = "reader.example.com"

        store.setCookie("sid=abc123; token=xyz789", for: host, sourceKey: sourceKey)
        XCTAssertEqual(store.allCookies(sourceKey: sourceKey).count, 2)

        let exported = store.exportCookiesJSON(sourceKey: sourceKey)
        XCTAssertTrue(exported.contains("sid"))
        XCTAssertTrue(exported.contains("abc123"))

        store.clearAllCookies(sourceKey: sourceKey)
        XCTAssertTrue(store.allCookies(sourceKey: sourceKey).isEmpty)

        let importedCount = store.importCookiesJSON(exported, sourceKey: sourceKey)
        XCTAssertEqual(importedCount, 2)
        XCTAssertEqual(store.getCookieValue(for: host, key: "sid", sourceKey: sourceKey), "abc123")
        XCTAssertEqual(store.getCookieValue(for: host, key: "token", sourceKey: sourceKey), "xyz789")
    }

    func testRuleHelpDocumentCoversAllFourTabs() {
        for tab in BookSourceRuleHelpTab.allCases {
            let entries = BookSourceRuleHelpDocument.entries(for: tab)
            XCTAssertFalse(entries.isEmpty, "Tab \(tab.rawValue) should contain help entries")
            for entry in entries {
                XCTAssertFalse(entry.title.isEmpty)
                XCTAssertFalse(entry.summary.isEmpty)
                XCTAssertFalse(entry.example.isEmpty)
            }
        }
    }

    func testQueryTTFRejectsInvalidFontDataSafely() {
        XCTAssertNil(LegadoQueryTTF(data: Data()))
        XCTAssertNil(LegadoQueryTTF(data: Data("not-a-valid-ttf".utf8)))
        XCTAssertNil(LegadoQueryTTF(base64: ""))
        XCTAssertNil(LegadoQueryTTF(base64: "%%%invalid%%%"))
    }

    func testJSBridgeQueryTTFReturnsInvalidObjectGracefully() throws {
        let suiteName = "BookSourceFusionPhase3Tests.JS.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = LegadoJSContextConfig(
            source: nil,
            baseUrl: "reader.example.com",
            store: LegadoRuntimeStore(defaults: defaults)
        )
        let runtime = try LegadoJSSandbox.Runtime(config: config)
        let result = try runtime.evaluate(
            script: "let ttf = java.queryTTF(''); String(ttf.isValid) + ':' + String(ttf.glyphCount);",
            result: ""
        )
        XCTAssertEqual(result, "false:0")
    }
}
