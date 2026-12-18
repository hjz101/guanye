import Foundation
import XCTest
@testable import NovelReader

final class BookDetailCustomizationTests: XCTestCase {

    func testLegadoMetadataSplitsNewlineTagsAndExtractsStatusRankAndWordCount() {
        let meta = LegadoBookInfoMetadata(
            author: "最白的乌鸦",
            intro: "测试简介",
            kind: "都市\n连载\n男生月票榜 No.1\n都市修仙\n学生\n都市",
            lastChapter: "第308章 考场渡劫",
            coverURL: "https://example.com/cover.jpg",
            wordCount: "76万字"
        )

        XCTAssertEqual(meta.wordCount, "76万字")
        XCTAssertEqual(meta.parsedStatus, "连载中")
        XCTAssertEqual(meta.parsedRankBadge, "男生月票榜 No.1")
        // Newlines split cleanly, duplicates removed, pure status moved out, rank badge promoted to index 0.
        XCTAssertEqual(meta.displayTags, ["男生月票榜 No.1", "都市", "都市修仙", "学生"])
    }

    func testBookDetailCSSResolverControlsLayoutOrderVisibilityMetricsAndDarkOverrides() {
        var config = BookDetailThemeConfig(layoutStyle: .bento, htmlTemplate: "<div>{{title}}</div>")
        config.customCSS = """
        .bd-page {
          --layout: centered;
          --intro-lines: 6;
          --toc-preview-count: 0;
        }
        .bd-intro { order: 1; }
        .bd-hero { order: 2; }
        .bd-characters { display: none; }
        .bd-metric-status { display: none; }
        .bd-card { border-radius: 26px; border: 1.5px solid #AABBCC; }
        .dark .bd-card { border-color: #112233; }
        .bd-rank-badge { background: rgba(196, 122, 44, 0.16); color: #A65E18; }
        """

        let light = BookDetailCSSResolver.resolve(config: config, isDark: false)
        XCTAssertEqual(light.layoutStyle, .centered)
        XCTAssertEqual(light.introLineLimit, 6)
        XCTAssertEqual(light.tocPreviewCount, 0)
        XCTAssertFalse(light.isModuleVisible(.characters))
        XCTAssertTrue(light.isModuleVisible(.customCard))
        XCTAssertFalse(light.isMetricVisible(.status))
        XCTAssertTrue(light.isMetricVisible(.words))
        XCTAssertEqual(light.cardCornerRadius, 26)
        XCTAssertEqual(light.cardBorderHex, "#AABBCC")
        XCTAssertEqual(light.cardBorderWidth, 1.5)
        XCTAssertEqual(light.rankBadgeTextHex, "#A65E18")
        // Verify CSS order placed intro ahead of hero.
        let introIndex = light.orderedVisibleModules.firstIndex(of: .intro)
        let heroIndex = light.orderedVisibleModules.firstIndex(of: .hero)
        XCTAssertNotNil(introIndex)
        XCTAssertNotNil(heroIndex)
        XCTAssertLessThan(introIndex!, heroIndex!)

        let dark = BookDetailCSSResolver.resolve(config: config, isDark: true)
        XCTAssertEqual(dark.cardBorderHex, "#112233")
    }

    func testSandboxedHTMLRendererStripsScriptsAndEscapesUntrustedBookFields() {
        let template = """
        <script>alert(1)</script>
        <iframe src="https://evil.test"></iframe>
        <div onclick="steal()">{{title}} - {{author}}</div>
        <img src="{{coverDataURL}}">
        <div>{{tagsHtml}}</div>
        """
        let values = BookDetailTemplateValues(
            title: "<script>xss</script>请勿高考时渡劫",
            author: "最白的乌鸦",
            wordCount: "76万字",
            status: "连载中",
            chapterCount: "308章",
            latestChapter: "第308章",
            sourceName: "起点小说",
            sourceCount: "3个书源",
            rankBadge: "男生月票榜 No.1",
            tags: ["<b>都市</b>", "修仙"],
            intro: "第一行\n第二行",
            coverDataURL: "https://evil.test/steal.png"
        )

        let doc = BookDetailHTMLTemplateRenderer.buildSandboxedDocument(
            htmlTemplate: template,
            css: "@import url(https://evil.test/x.css); </style><script>bad()</script> .a { color: var(--ink); }",
            values: values,
            isDark: true,
            accentHex: "#6CC0FF",
            inkHex: "#FFFFFF",
            inkSecondaryHex: "#AAAAAA",
            cardBgHex: "#15243A",
            borderHex: "#264060"
        )

        XCTAssertFalse(doc.contains("<script>"))
        XCTAssertFalse(doc.contains("<iframe"))
        XCTAssertFalse(doc.contains("onclick="))
        XCTAssertFalse(doc.contains("@import"))
        XCTAssertFalse(doc.contains("https://evil.test/steal.png"), "Non-data cover URLs must be rejected by offline CSP bridge")
        XCTAssertTrue(doc.contains("&lt;script&gt;xss&lt;/script&gt;请勿高考时渡劫"))
        XCTAssertTrue(doc.contains("&lt;b&gt;都市&lt;/b&gt;"))
        XCTAssertTrue(doc.contains("default-src 'none'"))
        XCTAssertTrue(doc.contains("class=\"dark\""))
    }

    func testThemePackRoundTripPreservesBookDetailConfigAndBackwardCompat() throws {
        let customDetail = BookDetailThemeConfig(
            layoutStyle: .centered,
            autoPreloadTOC: false,
            enableAICharacters: true,
            introLineLimit: 5,
            tocPreviewCount: 2,
            customCSS: ".bd-card { border-radius: 24px; }",
            htmlTemplate: "<div>{{title}}</div>",
            htmlHeight: 160
        )
        let pack = ThemePack(name: "松风测试", bookDetail: customDetail)
        let data = try JSONEncoder().encode(pack)
        let decoded = try JSONDecoder().decode(ThemePack.self, from: data)
        XCTAssertEqual(decoded.bookDetail, customDetail)

        // Legacy JSON without `bookDetail` decodes cleanly with default fallback.
        let legacyJSON = #"{"name":"旧主题","baseSkin":"pureGlass"}"#.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(ThemePack.self, from: legacyJSON)
        XCTAssertNil(legacyDecoded.bookDetail)
        XCTAssertEqual(legacyDecoded.resolvedBookDetail, .default)
    }

    func testAICharacterParserHandlesFencedJSONAndInvalidInput() {
        let fenced = """
        ```json
        {"characters":[{"name":"楚逍遥","role":"女主","trait":"逍遥女帝，校园隐藏大佬"},{"name":"周游","role":"男主","trait":"肉身渡劫"}],"highlights":["现代都市修仙反差喜剧","群像轻松有梗"]}
        ```
        """
        let parsed = BookDetailAICharacterParser.parse(fenced)
        XCTAssertEqual(parsed?.characters.count, 2)
        XCTAssertEqual(parsed?.characters.first?.name, "楚逍遥")
        XCTAssertEqual(parsed?.highlights.count, 2)
        XCTAssertNil(BookDetailAICharacterParser.parse("not json at all"))
    }

    func testClearGlassAllowsZeroOpacityAndWebNovelFormatterCleansNewRules() {
        var pack = ThemePack(name: "清透测试")
        pack.chrome.glassStyle = .clear
        pack.chrome.cardOpacity = 0.0
        let palette = AppSkinPalette.palette(for: pack, colorScheme: .light)
        XCTAssertEqual(palette.cardOpacity, 0.0, accuracy: 0.0001)

        let raw = """
        &nbsp;&nbsp;\u{200B}"你真的要去青云山?"少年说道:"那里可是禁地...""怕什么,走吧--天塌下来我顶着!"
        本章未完，请点击下一页继续阅读，请记住本书首发域名 www.example.com
        PS：求月票求推荐票！
        """
        let formatted = WebNovelSmartFormatter.format(raw, config: WebNovelSmartFormatConfig(isEnabled: true))
        XCTAssertFalse(formatted.contains("&nbsp;"))
        XCTAssertFalse(formatted.contains("\u{200B}"))
        XCTAssertFalse(formatted.contains("本章未完"))
        XCTAssertFalse(formatted.contains("PS："))
        XCTAssertTrue(formatted.contains("“你真的要去青云山？”"))
        XCTAssertTrue(formatted.contains("……"))
        XCTAssertTrue(formatted.contains("——"))
        // Adjacent cramped dialogues are split into separate lines.
        XCTAssertEqual(formatted.components(separatedBy: "\n").count, 2)
    }

    @MainActor
    func testDiscoverCachePersistsToDiskAndHonorsRefreshIntervals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("discover-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("snapshot.json")

        let cacheA = DiscoverExploreCache(storageURL: fileURL)
        let sampleKind = LegadoExploreKind(id: "k1", title: "玄幻", url: "https://example.test/xuanhuan", isHeader: false)
        let sampleBook = SearchBookResult(
            id: "b1", title: "测试书", author: "作者", intro: "简介", coverURL: nil,
            bookURL: "https://example.test/b1", tocURL: "https://example.test/b1",
            latestChapter: "第10章", sourceName: "测试源", sourceIdentifier: "https://example.test",
            sourceType: .legadoSource, wordCount: "50万字", kind: "玄幻\n连载"
        )
        let twoHoursAgo = Date().addingTimeInterval(-7200)
        cacheA.storeKinds([sampleKind], for: "https://example.test", at: twoHoursAgo)
        let key = cacheA.cacheKey(sourceURL: "https://example.test", kindID: "k1")
        cacheA.storeBooks([sampleBook], forKey: key, at: twoHoursAgo)
        cacheA.flushDiskPersistenceNow()

        // Reload into a fresh cache instance to verify disk persistence + metadata round-trip.
        let cacheB = DiscoverExploreCache(storageURL: fileURL)
        XCTAssertEqual(cacheB.kindsBySource["https://example.test"]?.first?.title, "玄幻")
        XCTAssertEqual(cacheB.booksByKey[key]?.first?.wordCount, "50万字")

        // Verify TTL freshness logic across intervals.
        XCTAssertTrue(cacheB.isFreshBooks(forKey: key, interval: .manualOnly))
        XCTAssertFalse(cacheB.isFreshBooks(forKey: key, interval: .hour1))
        XCTAssertTrue(cacheB.isFreshBooks(forKey: key, interval: .hours6))
    }
}
