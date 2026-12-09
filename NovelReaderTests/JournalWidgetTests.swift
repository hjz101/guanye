import Foundation
import Testing
@testable import NovelReader

@MainActor
struct JournalWidgetTests {

    @Test func thirdPartyWidgetImportExportRoundTripAndValidation() throws {
        let suite = "JournalWidgetTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JournalWidgetTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = JournalWidgetStore(defaults: defaults, storageDirectory: tempDir)
        let thirdPartyJSON = """
        {
          "schemaVersion": 1,
          "id": "author.cool.ticket",
          "name": "复古阅读票根",
          "author": "林间作者",
          "version": "1.2",
          "summary": "第三方 HTML 票根",
          "engine": "html",
          "supportedSizes": ["small", "medium"],
          "defaultSize": "medium",
          "htmlTemplate": "<div>{{todayMinutes}}m <script>fetch('https://evil.test')</script>{{recentBookTitle}}</div>",
          "cssTemplate": "@import url('https://evil.test/x.css'); .a { color: var(--accent); }"
        }
        """

        let imported = try store.importWidget(from: Data(thirdPartyJSON.utf8), addToBoard: true)
        #expect(imported.name == "复古阅读票根")
        #expect(imported.author == "林间作者")
        #expect(imported.supportedSizes == [.small, .medium])
        #expect(imported.htmlTemplate?.contains("<script") == false)
        #expect(store.boardEntries.contains(where: { $0.customWidgetID == imported.id && $0.size == .medium }))

        // Export & reload into a fresh store to verify disk persistence
        let exported = try store.exportWidgetData(imported)
        let decoded = try JSONDecoder().decode(JournalWidgetDefinition.self, from: exported)
        #expect(decoded.id == imported.id)
        #expect(decoded.name == imported.name)

        let reloaded = JournalWidgetStore(defaults: defaults, storageDirectory: tempDir)
        #expect(reloaded.widget(for: imported.id)?.name == "复古阅读票根")
        #expect(reloaded.boardEntries.contains(where: { $0.customWidgetID == imported.id }))

        // Reject invalid imports cleanly
        #expect(throws: Error.self) {
            _ = try store.importWidget(from: Data(#"{"name":"","engine":"declarative","blocks":[]}"#.utf8))
        }
        #expect(throws: Error.self) {
            _ = try store.importWidget(from: Data(#"{"name":"空积木","engine":"declarative","blocks":[]}"#.utf8))
        }
    }

    @Test func boardResizeCycleReorderAndSandboxSecurity() throws {
        let suite = "JournalWidgetTests.board.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JournalWidgetBoard-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = JournalWidgetStore(defaults: defaults, storageDirectory: tempDir)
        let starterID = try #require(JournalWidgetStore.starterWidgets.first?.id)
        store.addCustomWidgetToBoard(starterID, size: .small)
        let entry = try #require(store.boardEntries.last)
        #expect(entry.size == .small)

        store.cycleSize(entryID: entry.id)
        #expect(store.boardEntries.first(where: { $0.id == entry.id })?.size == .medium)
        store.cycleSize(entryID: entry.id)
        #expect(store.boardEntries.first(where: { $0.id == entry.id })?.size == .large)

        // HTML interpolation escapes untrusted book titles & sandbox document enforces CSP + blocks @import
        let snapshot = JournalStatsSnapshot(
            todayMinutes: 42,
            goalMinutes: 60,
            streakDays: 7,
            longestStreakDays: 14,
            totalMinutes: 300,
            weekDays: [10, 20, 30, 0, 15, 25, 42],
            heatmapLevels: Array(repeating: 2, count: 28),
            booksCount: 12,
            notesCount: 5,
            recentBookTitle: "<img src=x onerror=alert(1)>绍宋",
            latestQuote: "风雪夜归人",
            topMediaLabel: "小说",
            topMediaPercent: 85,
            todayDateText: "12月9日",
            monthLabel: "2026.12"
        )
        let request = HTMLWidgetSnapshotEngine.RenderRequest(
            widgetID: "test",
            htmlTemplate: "<div>{{recentBookTitle}} {{todayMinutes}} <script>alert(1)</script></div>",
            cssTemplate: "@import url('https://bad.test/a.css'); body { color: var(--ink); }",
            snapshot: snapshot,
            size: CGSize(width: 320, height: 164),
            isDark: false,
            accentHex: "#007AFF",
            inkHex: "#111111",
            inkSecondaryHex: "#666666",
            borderHex: "#DDDDDD",
            scale: 2
        )
        let doc = HTMLWidgetSnapshotEngine.buildSandboxedDocument(for: request)
        #expect(doc.contains("default-src 'none'"))
        #expect(!doc.contains("<script"))
        #expect(!doc.contains("@import"))
        #expect(doc.contains("&lt;img src=x onerror=alert(1)&gt;绍宋"))
        #expect(doc.contains("42"))
    }
}
