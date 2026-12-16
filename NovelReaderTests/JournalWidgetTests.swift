import CoreGraphics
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

    @Test func htmlWidgetSnapshotEngineRendersMultipleWidgetsSequentiallyWithoutHanging() async throws {
        HTMLWidgetSnapshotEngine.shared.invalidateAll()
        let snapshot = JournalStatsSnapshot(
            todayMinutes: 35,
            goalMinutes: 60,
            streakDays: 5,
            longestStreakDays: 12,
            totalMinutes: 420,
            weekDays: [15, 20, 35, 10, 25, 30, 35],
            heatmapLevels: Array(repeating: 2, count: 28),
            booksCount: 8,
            notesCount: 4,
            recentBookTitle: "绍宋",
            latestQuote: "立秋后的长安城，檐下风灯轻晃。",
            topMediaLabel: "小说",
            topMediaPercent: 90,
            todayDateText: "12月16日",
            monthLabel: "2026.12"
        )

        let templates: [(id: String, html: String, css: String)] = [
            (
                "widget.test.sakura",
                "<div class=\"card\"><b>{{todayMinutes}} 分钟</b><span>{{streakDays}} 天</span></div>",
                ".card{height:100%;padding:14px;background:linear-gradient(145deg,#1d2134,#151826);color:var(--ink);}"
            ),
            (
                "widget.test.ticket",
                "<div class=\"ticket\"><div>{{recentBookTitle}}</div><div>{{monthLabel}}</div></div>",
                ".ticket{height:100%;padding:14px;border:1px solid var(--accent);color:var(--ink);}"
            ),
            (
                "widget.test.quote",
                "<div class=\"q\">“{{latestQuote}}”</div>",
                ".q{height:100%;padding:14px;color:var(--ink-secondary);}"
            )
        ]

        // Launch all 3 concurrently just like ScrollView's LazyVStack on the Journal tab
        async let img0 = HTMLWidgetSnapshotEngine.shared.render(HTMLWidgetSnapshotEngine.RenderRequest(
            widgetID: templates[0].id, htmlTemplate: templates[0].html, cssTemplate: templates[0].css,
            snapshot: snapshot, size: CGSize(width: 340, height: 164), isDark: true,
            accentHex: "#A89BF6", inkHex: "#F4F2FA", inkSecondaryHex: "#B8B5C8", borderHex: "#3A3D58", scale: 2
        ))
        async let img1 = HTMLWidgetSnapshotEngine.shared.render(HTMLWidgetSnapshotEngine.RenderRequest(
            widgetID: templates[1].id, htmlTemplate: templates[1].html, cssTemplate: templates[1].css,
            snapshot: snapshot, size: CGSize(width: 340, height: 164), isDark: false,
            accentHex: "#D66B8A", inkHex: "#1D1D1F", inkSecondaryHex: "#6E6E73", borderHex: "#E5E5EA", scale: 2
        ))
        async let img2 = HTMLWidgetSnapshotEngine.shared.render(HTMLWidgetSnapshotEngine.RenderRequest(
            widgetID: templates[2].id, htmlTemplate: templates[2].html, cssTemplate: templates[2].css,
            snapshot: snapshot, size: CGSize(width: 164, height: 164), isDark: true,
            accentHex: "#A89BF6", inkHex: "#F4F2FA", inkSecondaryHex: "#B8B5C8", borderHex: "#3A3D58", scale: 2
        ))

        let results = await [img0, img1, img2]
        for (idx, image) in results.enumerated() {
            let unwrapped = try #require(image, "Widget #\(idx) failed to render snapshot")
            #expect(unwrapped.size.width >= 120)
            #expect(unwrapped.size.height >= 100)
        }

        // Regression guard: offscreen WKWebView must NOT inherit Dynamic Island / status-bar top safeAreaInsets.
        let bleedImage = try #require(await HTMLWidgetSnapshotEngine.shared.render(HTMLWidgetSnapshotEngine.RenderRequest(
            widgetID: "widget.test.topbleed",
            htmlTemplate: "<div class=\"fill\"></div>",
            cssTemplate: ".fill{width:100%;height:100%;background:#E02424;}",
            snapshot: snapshot,
            size: CGSize(width: 320, height: 164),
            isDark: false,
            accentHex: "#E02424", inkHex: "#111111", inkSecondaryHex: "#666666", borderHex: "#DDDDDD", scale: 2
        )))
        let cg = try #require(bleedImage.cgImage)
        var rgba = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmap = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        // Sample near the very top edge (y = 4px in top-down UIKit coordinates) where a 59pt inset would leave blank space.
        bitmap?.draw(cg, in: CGRect(x: -20, y: -(cg.height - 5), width: cg.width, height: cg.height))
        #expect(rgba[3] > 200, "Top edge of HTML widget snapshot must not be blank/transparent (alpha=\(rgba[3]))")
        #expect(rgba[0] > 180 && rgba[1] < 90, "Top edge must render widget fill flush to y=0 (rgba=\(rgba))")
    }
}
