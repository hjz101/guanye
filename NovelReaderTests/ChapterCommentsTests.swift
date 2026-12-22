import Foundation
import Testing
@testable import NovelReader

struct ChapterCommentsTests {
    @Test func parserExtractsLegadoParagraphGodAndChapterComments() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>神评论</text><text>这一段伏笔埋得太深了</text></svg>"#
        let svgB64 = Data(svg.utf8).base64EncodedString()
        let godMeta = #"{"js":"showCmt('https://comment.example.com/god/1','番茄','段评')"}"#
        let chapterMeta = #"{"click":"showFanqieComment(\"https://comment.example.com/chapter/101\",\"本章说\")"}"#

        let rawHTML = """
        <div rs-native>第一段正文落雪无声。<comment count="42" onPress="java.showReadingBrowser('https://comment.example.com/para/0','番茄段评')"></comment></div>
        <img src="data:image/svg+xml;base64,\(svgB64),\(godMeta)">
        <div rs-native>第二段正文剑光如昼。<comment count="7" onPress="java.showReadingBrowser('https://comment.example.com/para/1','七猫段评')"></comment></div>
        <img src="https://img.example.com/shuqi_god_card_svg?text=%E8%BF%99%E4%B8%80%E5%89%91%E5%A4%AA%E5%B8%85%E4%BA%86&v=4">
        <img src="data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=,\(chapterMeta)">
        """

        let parsed = ChapterCommentParser.parse(rawHTML)

        #expect(parsed.plainText == "第一段正文落雪无声。\n第二段正文剑光如昼。")

        let paraMap = parsed.comments.paragraphAnchorsByIndex
        #expect(paraMap.count == 2)
        #expect(paraMap[0]?.count == 42)
        #expect(paraMap[0]?.remoteURL == "https://comment.example.com/para/0")
        #expect(paraMap[0]?.title == "番茄段评")
        #expect(paraMap[1]?.count == 7)
        #expect(paraMap[1]?.title == "七猫段评")

        let godMap = parsed.comments.godCommentsByParagraphIndex
        #expect(godMap[0]?.first?.previewText == "这一段伏笔埋得太深了")
        #expect(godMap[0]?.first?.remoteURL == "https://comment.example.com/god/1")
        #expect(godMap[1]?.first?.previewText == "这一剑太帅了")

        let chapterAnchor = parsed.comments.chapterAnchor
        #expect(chapterAnchor != nil)
        #expect(chapterAnchor?.paragraphIndex == -1)
        #expect(chapterAnchor?.remoteURL == "https://comment.example.com/chapter/101")
    }

    @Test func paginatorEmbedsCommentAnchorAttributesOnlyWhenEnabled() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let bundle = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "p0", paragraphIndex: 0, kind: .paragraph, count: 28, previewText: "第一段", title: "段评"),
            CommentAnchor(id: "g1", paragraphIndex: 1, kind: .godComment, count: 1, previewText: "神评伏笔", title: "神评"),
            CommentAnchor(id: "ch0", paragraphIndex: -1, kind: .chapter, count: 46, previewText: "本章说", title: "本章说")
        ])
        #expect(!bundle.paragraphAnchorsByIndex.isEmpty)
        #expect(!bundle.godCommentsByParagraphIndex.isEmpty)
        #expect(bundle.chapterAnchor != nil)

        let text = "第一段正文。\n第二段正文。\n第三段正文。\n第四段正文。"

        let withComments = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: text,
            config: config,
            comments: bundle,
            showComments: true
        )
        var foundAnchorIDs = Set<String>()
        withComments.enumerateAttribute(
            .novelCommentAnchorID,
            in: NSRange(location: 0, length: withComments.length)
        ) { value, _, _ in
            if let id = value as? String {
                foundAnchorIDs.insert(id)
            }
        }
        #expect(!foundAnchorIDs.isEmpty)
        #expect(withComments.string.contains("神评｜"))
        #expect(withComments.string.contains("本章说"))

        let withoutComments = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: text,
            config: config,
            comments: bundle,
            showComments: false
        )
        var hiddenAnchorIDs = Set<String>()
        withoutComments.enumerateAttribute(
            .novelCommentAnchorID,
            in: NSRange(location: 0, length: withoutComments.length)
        ) { value, _, _ in
            if let id = value as? String {
                hiddenAnchorIDs.insert(id)
            }
        }
        #expect(hiddenAnchorIDs.isEmpty)
        #expect(!withoutComments.string.contains("神评｜"))
    }

    @Test func parserSupportsQidianIOSAndAndroidCommentMarkup() {
        // 1. Qidian iOS branch (`qidianggetCommentsIOS`): `<comment onClick=.../>` + nested `<img .../>` inside `<div rs-native>` + `本章讨论`
        let godSvg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>热评</text><text>主角这一手反杀绝了</text></svg>"#
        let godB64 = Data(godSvg.utf8).base64EncodedString()
        let chapterSvg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>本章说</text><text>128 条评论 〉</text></svg>"#
        let chapterB64 = Data(chapterSvg.utf8).base64EncodedString()

        let iosHTML = """
        <div rs-native>第一段没有评论。</div>
        <div rs-native>第二段有段评和嵌套热评。<comment count="36" onClick="java.startBrowser('https://qd.example.com/reviews?bookId=10&chapterId=20&paragraphId=2','起点段评')"/>
        <img src="data:image/svg+xml;base64,\(godB64)" onClick="java.startBrowser('https://qd.example.com/reviews?bookId=10&chapterId=20&paragraphId=2','起点段评')"/></div>
        <img src="data:image/svg+xml;base64,\(chapterB64)" onClick="java.startBrowser('https://qd.example.com/reviews?bookId=10&chapterId=20','本章讨论')"/>
        """

        let iosParsed = ChapterCommentParser.parse(iosHTML, sourceBaseURL: "https://qd.example.com")
        #expect(iosParsed.plainText == "第一段没有评论。\n第二段有段评和嵌套热评。")
        #expect(iosParsed.comments.paragraphAnchorsByIndex[1]?.count == 36)
        #expect(iosParsed.comments.paragraphAnchorsByIndex[1]?.remoteURL == "https://qd.example.com/reviews?bookId=10&chapterId=20&paragraphId=2")
        #expect(iosParsed.comments.paragraphAnchorsByIndex[1]?.title == "起点段评")
        // Crucially, nested god comment MUST attach to paragraph 1 (NOT paragraph 0)
        #expect(iosParsed.comments.godCommentsByParagraphIndex[1]?.first?.previewText == "主角这一手反杀绝了")
        #expect(iosParsed.comments.godCommentsByParagraphIndex[0] == nil)
        #expect(iosParsed.comments.chapterAnchor?.count == 128)
        #expect(iosParsed.comments.chapterAnchor?.remoteURL == "https://qd.example.com/reviews?bookId=10&chapterId=20")

        // 2. Qidian Android branch (`qidianggetComments`): inline `"style":"TEXT"` bubble + `showQdChapter` + VIP `buyChapter` ignored
        let bubbleSvg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>58</text></svg>"#
        let bubbleB64 = Data(bubbleSvg.utf8).base64EncodedString()
        let buySvg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>点击购买</text></svg>"#
        let buyB64 = Data(buySvg.utf8).base64EncodedString()

        let androidHTML = """
        第一段正文<img src="data:image/svg+xml;base64,\(bubbleB64),{"style":"TEXT","type":"qd","click":"showQdCmt('10','20','1','1700000')"}">
        <img src="data:image/svg+xml;base64,\(godB64),{"style":"FULL","type":"god","click":"showQdCmt('10','20','1','1700000')"}">
        <img src="data:image/svg+xml;base64,\(buyB64),{"style":"FULL","type":"qd","click":"buyChapter(10, 20, 'null')"}">
        <img src="data:image/svg+xml;base64,\(chapterB64),{"style":"FULL","type":"chapter","click":"showQdChapter('10','20','1700000')"}">
        """

        let androidParsed = ChapterCommentParser.parse(androidHTML, sourceBaseURL: "https://qd.example.com")
        #expect(androidParsed.plainText == "第一段正文")
        #expect(androidParsed.comments.paragraphAnchorsByIndex[0]?.count == 58)
        #expect(androidParsed.comments.paragraphAnchorsByIndex[0]?.remoteURL == "https://qd.example.com/reviews?bookId=10&chapterId=20&paragraphId=1")
        #expect(androidParsed.comments.godCommentsByParagraphIndex[0]?.count == 1)
        #expect(androidParsed.comments.godCommentsByParagraphIndex[0]?.first?.previewText == "主角这一手反杀绝了")
        #expect(androidParsed.comments.chapterAnchor?.count == 128)
        #expect(androidParsed.comments.chapterAnchor?.remoteURL == "https://qd.example.com/reviews?bookId=10&chapterId=20")
    }

    @Test func legadoEngineSupportsDynamicJSHeaderBalancedTemplatesBareJSONKeysAndCrossStagePutGet() async throws {
        let suiteName = "test.legado.qdgo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LegadoRuntimeStore(defaults: defaults)

        let sourceURL = "https://qd.test.local"
        store.putLoginInfo(#"{"Token":"tok_abc123","每页书籍数量":"15"}"#, sourceKey: sourceURL)

        let headerScript = """
        <js>
        const loginMap = source.getLoginInfoMap();
        const token = String((function(m){return m ? (m.get ? m.get('Token') : m.Token) : '';})(loginMap) || '').trim();
        const headers = {};
        if (token) { headers.Authorization = `Bearer ${token}`; }
        JSON.stringify(headers);
        </js>
        """
        let source = LegadoBookSource(
            bookSourceUrl: sourceURL,
            bookSourceName: "测试书源",
            header: headerScript
        )

        // 1. Dynamic JS header evaluation + `.get('Token')` map shim
        let resolvedHeader = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store)
        #expect(resolvedHeader?.contains("Bearer tok_abc123") == true)

        // 2. Balanced `{{...}}` template expansion with JS IIFE + preserved `{{key}}`/`{{page}}`
        let searchTemplate = "{{source.bookSourceUrl}}/api/search?keyword={{key}}&page={{page}}&page_size={{(function(m){return m ? (m.get ? m.get('每页书籍数量') : m['每页书籍数量']) : null;})(source.getLoginInfoMap()) ?? 10}}"
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(source: source, baseUrl: sourceURL, store: store))
        let expandedSearch = try await engine.expandURLTemplatesAsync(in: searchTemplate)
        #expect(expandedSearch == "https://qd.test.local/api/search?keyword={{key}}&page={{page}}&page_size=15")

        // 3. Bare JSON keys (`ChapterName`, `ChapterUrl`) + mixed `{{source.bookSourceUrl}}` & `{{$.BookId}}`
        let chapterItemJSON = #"{"ChapterName":"第一章 启程","ChapterUrl":"data:chapter_info;base64,MTAwMSwyMDAy,{\"type\":\"qdreader\"}"}"#
        let chapterName = try engine.evaluateString(rule: "ChapterName", in: chapterItemJSON)
        let chapterUrl = try engine.evaluateString(rule: "ChapterUrl", in: chapterItemJSON, isURL: true)
        #expect(chapterName == "第一章 启程")
        #expect(chapterUrl.hasPrefix("data:chapter_info;base64,"))

        let bookItemJSON = #"{"BookId":998877}"#
        let bookUrl = try engine.evaluateString(rule: "{{source.bookSourceUrl}}/api/bookDetail?bookId={{$.BookId}}", in: bookItemJSON, isURL: true)
        #expect(bookUrl == "https://qd.test.local/api/bookDetail?bookId=998877")

        // 4. `data:chapter_info;base64,...,{"type":"qdreader"}` hex decoding + cross-stage `java.put("dev","ios")` -> `java.get("dev")`
        let (parsedDataURL, _) = LegadoNetwork.parseURLSpec(chapterUrl)
        let hexPayload = LegadoNetwork.decodeDataURLToHex(parsedDataURL)
        #expect(LegadoJSSandbox.hexDecodeToString(hexPayload) == "1001,2002")

        _ = try LegadoJSSandbox.evaluateSync(
            script: #"java.put("dev", java.deviceID() ? "ios" : "android");"#,
            result: "",
            config: LegadoJSContextConfig(source: source, baseUrl: sourceURL, store: store)
        )
        let devInNextStage = try LegadoJSSandbox.evaluateSync(
            script: #"java.get("dev")"#,
            result: "",
            config: LegadoJSContextConfig(source: source, baseUrl: sourceURL, store: store)
        )
        #expect(devInNextStage == "ios")
    }

    @Test func batchTOCParses3000QidianStyleChaptersFast() async throws {
        // Simulates a 3,000-chapter Qidian TOC script calling `java.timeFormat` + `java.base64Encode`
        let chapterDicts: [[String: Any]] = (1...3000).map { i in
            ["C": 100_000 + i, "N": "第\(i)章 风起长安", "DisplayTime": 1_700_000_000 + i * 3600, "W": 3200]
        }
        let payloadData = try JSONSerialization.data(withJSONObject: ["Data": ["BookId": 8888, "Chapters": chapterDicts]])
        let payloadJSON = String(data: payloadData, encoding: .utf8)!

        let listRule = """
        <js>
        const data = JSON.parse(result).Data;
        const out = [];
        for (let i = 0; i < data.Chapters.length; i++) {
            const c = data.Chapters[i];
            const date = java.timeFormat(c.DisplayTime);
            const url = `data:chapter_info;base64,${java.base64Encode(data.BookId + "," + c.C)},{"type":"qdreader"}`;
            out.push({ ChapterName: c.N, ChapterUrl: url, Info: date });
        }
        out;
        </js>
        """

        let start = Date()
        let engine = LegadoRuleEngine(baseUrl: "https://qd.test.local")
        let chapters = try await engine.extractChapterMetasAsync(
            listRule: listRule,
            nameRule: "ChapterName",
            urlRule: "ChapterUrl",
            in: payloadJSON,
            fallbackURL: "https://qd.test.local"
        )
        let elapsed = Date().timeIntervalSince(start)

        #expect(chapters.count == 3000)
        #expect(chapters.first?.title == "第1章 风起长安")
        #expect(chapters.last?.title == "第3000章 风起长安")
        #expect(chapters.first?.url.hasPrefix("data:chapter_info;base64,") == true)
        #expect(elapsed < 3.0)
    }

    @Test func reusableJSSessionParses50ExploreBooksWith32KBJsLibFast() async throws {
        // Simulate a 32KB jsLib + 50 explore books whose `bookUrl` is `<js>` with `let` declarations
        let bigJsLib = (0..<400).map { i in "function helper_\(i)(x){ return String(x || '') + '_\(i)'; }" }.joined(separator: "\n")
        let source = LegadoBookSource(
            bookSourceUrl: "https://explore.test.local",
            bookSourceName: "重型榜单测试源",
            jsLib: bigJsLib
        )

        let items: [[String: Any]] = (1...50).map { i in
            [
                "book_id": "id_\(i)",
                "book_name": "测试榜单书籍 \(i)",
                "author": "作者 \(i)",
                "abstract": "简介内容 \(i)",
                "thumb_url": "https://img.test.local/\(i).jpg",
                "source": "番茄"
            ]
        }
        let bodyData = try JSONSerialization.data(withJSONObject: ["data": items])
        let bodyJSON = String(data: bodyData, encoding: .utf8)!

        let rule = LegadoRuleSearch(
            bookList: "$.data",
            name: "$.book_name",
            author: "$.author",
            intro: "$.abstract",
            lastChapter: nil,
            coverUrl: "$.thumb_url",
            bookUrl: """
            <js>
            let book_id = result.book_id;
            let src = result.source;
            let payload = java.base64Encode(JSON.stringify({ book_id: book_id, src: src }));
            `data:;base64,${payload},{"type":"demo"}`
            </js>
            """
        )

        let start = Date()
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(source: source, baseUrl: source.bookSourceUrl))
        let books = try await engine.extractBookResultsAsync(
            rule: rule,
            in: bodyJSON,
            sourceName: source.bookSourceName,
            sourceIdentifier: source.bookSourceUrl,
            limit: 50
        )
        let elapsed = Date().timeIntervalSince(start)

        #expect(books.count == 50)
        #expect(books.first?.title == "测试榜单书籍 1")
        #expect(books.last?.title == "测试榜单书籍 50")
        #expect(books.first?.bookURL.hasPrefix("data:;base64,") == true)
        #expect(books.first?.bookURL != books.last?.bookURL)
        #expect(elapsed < 2.0)
    }

    @Test func jsSessionExecutesMutatingLetScriptStrictlyOnceWithoutDoubleRun() throws {
        let hexPayload = Data(#"{"book_id":"42","sources":"番茄"}"#.utf8).map { String(format: "%02x", $0) }.joined()
        let runKey = "runCount_\(UUID().uuidString)"
        let script = """
        let res = JSON.parse(java.hexDecodeToString(result));
        let count = Number(java.get("\(runKey)") || 0) + 1;
        java.put("\(runKey)", String(count));
        result = JSON.stringify({ id: res.book_id, runs: count });
        result
        """

        let varBag = LegadoVarBag()
        let config = LegadoJSContextConfig(baseUrl: "data:;base64,test", varBag: varBag)
        let output = try LegadoJSSandbox.evaluateSync(script: script, result: hexPayload, config: config)

        #expect(output.contains("\"id\":\"42\""))
        #expect(output.contains("\"runs\":1"))
        #expect(varBag.get(runKey) == "1")
    }

    @Test func stripDuplicateLeadingTitleRemovesRepeatedHeadingOnly() {
        let withDuplicate = "\n  第1章：初入长安  \n夜色微凉，灯火初上。\n第二段正文。"
        let cleaned = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第 1 章 初入长安", content: withDuplicate)
        #expect(!cleaned.contains("初入长安"))
        #expect(cleaned.contains("夜色微凉，灯火初上。"))

        let withoutDuplicate = "夜色微凉，灯火初上。\n第二段正文。"
        let preserved = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第 1 章 初入长安", content: withoutDuplicate)
        #expect(preserved == withoutDuplicate)
    }

    @Test func paginatorEmbedsParagraphIndicesForLongPressHitTesting() {
        let cfg = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 52,
            verticalInsetBottom: 44,
            theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(
            title: "第 1 章 测试",
            content: "第一段内容。\n第二段内容。",
            config: cfg
        )
        var foundIndices = Set<Int>()
        attr.enumerateAttribute(.novelParagraphIndex, in: NSRange(location: 0, length: attr.length)) { value, _, _ in
            if let idx = value as? Int {
                foundIndices.insert(idx)
            }
        }
        #expect(foundIndices == Set([0, 1]))
    }

    @Test func remoteCommentParserFiltersSkeletonLoadMoreNoiseAndPreservesRealComments() {
        // Static SPA skeleton HTML with only a "加载更多评论" button must return [] so headless WebView runs.
        let skeletonHTML = """
        <html><body>
          <div class="list">
            <div class="item load-more"><p>加载更多评论</p></div>
            <div class="item">暂无评论</div>
          </div>
          <script>fetch('/api/comments')</script>
        </body></html>
        """
        #expect(RemoteChapterCommentFetcher.parseComments(from: skeletonHTML, limit: 8).isEmpty)
        #expect(RemoteChapterCommentFetcher.isUINoiseText("加载更多评论"))
        #expect(RemoteChapterCommentFetcher.isUINoiseText("点击加载更多"))
        #expect(RemoteChapterCommentFetcher.isUINoiseText("共 37 条热评"))
        #expect(!RemoteChapterCommentFetcher.isUINoiseText("这一章节奏太好了，主角终于亮底牌了！"))

        // Mixed JSON payload containing both UI status text and 4 real chapter comments.
        let mixedJSON = """
        {
          "msg": "加载更多评论",
          "data": {
            "list": [
              {"id":"1","nickName":"清风","content":"第一条真实章评，写得真绝","likeCount":128},
              {"id":"2","nickName":"墨客","content":"第二条真实章评，伏笔回收太爽了","likeCount":92},
              {"id":"3","nickName":"夜行人","content":"第三条真实章评，主角反杀干脆利落","likeCount":61},
              {"id":"4","nickName":"听雨","content":"第四条真实章评，期待下一章展开","likeCount":34}
            ]
          }
        }
        """
        let parsed = RemoteChapterCommentFetcher.parseComments(from: mixedJSON, limit: 8)
        #expect(parsed.count == 4)
        #expect(parsed.map(\.author) == ["清风", "墨客", "夜行人", "听雨"])
        #expect(!parsed.contains { $0.content.contains("加载更多评论") })
    }

    @Test func bundleAppendsDeduplicatedGodCommentsAndPaginatorHonorsMaxCount() throws {
        let base = ChapterCommentsBundle(anchors: [
            CommentAnchor(
                id: "para-0",
                paragraphIndex: 0,
                kind: .paragraph,
                count: 51,
                previewText: "然而那不是玩具枪。",
                remoteURL: "https://example.com/para/0",
                title: "段评"
            ),
            CommentAnchor(
                id: "god-0-0",
                paragraphIndex: 0,
                kind: .godComment,
                count: 1,
                previewText: "然而是真枪...",
                remoteURL: "https://example.com/para/0",
                title: "神评"
            )
        ])

        let fetched: [ChapterCommentItem] = [
            ChapterCommentItem(id: "c1", author: "甲", content: "然而是真枪，而且保险已经打开了！", likes: 300, isGodComment: true),
            ChapterCommentItem(id: "c2", author: "乙", content: "加载更多评论", likes: 999),
            ChapterCommentItem(id: "c3", author: "丙", content: "外婆的直觉太准了，一眼看出不对劲。", likes: 210),
            ChapterCommentItem(id: "c4", author: "丁", content: "这一段伏笔直接拉满，后面要放大招了。", likes: 150),
            ChapterCommentItem(id: "c5", author: "戊", content: "秦苒这淡定反应笑死我了。", likes: 90),
            ChapterCommentItem(id: "c6", author: "己", content: "第五条不该在上限 4 条时出现。", likes: 40)
        ]

        let expanded = base.withAppendedGodComments([0: fetched], maxPerParagraph: 4)
        let gods = expanded.godCommentsByParagraphIndex[0] ?? []
        #expect(gods.count == 4)
        // Truncated original god comment upgraded in-place without duplication; UI noise filtered out.
        #expect(gods[0].previewText == "然而是真枪，而且保险已经打开了！")
        #expect(!gods.contains { $0.previewText.contains("加载更多评论") })
        #expect(!gods.contains { $0.previewText.contains("第五条不该") })

        // Verify paginator strictly respects godCommentMaxCount (2 vs 4).
        let cfg2 = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper,
            commentStyle: CommentStyleThemeConfig(godCommentMaxCount: 2)
        )
        let attr2 = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: "然而那不是玩具枪。",
            config: cfg2,
            comments: expanded,
            showComments: true
        )
        #expect(attr2.string.contains("然而是真枪，而且保险已经打开了！"))
        #expect(attr2.string.contains("外婆的直觉太准了"))
        #expect(!attr2.string.contains("这一段伏笔直接拉满"))

        // Verify Codable clamping & backward compatibility for godCommentMaxCount.
        let legacyDecoded = try JSONDecoder().decode(CommentStyleThemeConfig.self, from: Data("{}".utf8))
        #expect(legacyDecoded.godCommentMaxCount == 1)
        let clampedHigh = try JSONDecoder().decode(CommentStyleThemeConfig.self, from: Data(#"{"godCommentMaxCount":99}"#.utf8))
        #expect(clampedHigh.godCommentMaxCount == 5)
        let clampedLow = try JSONDecoder().decode(CommentStyleThemeConfig.self, from: Data(#"{"godCommentMaxCount":0}"#.utf8))
        #expect(clampedLow.godCommentMaxCount == 1)
    }
}
