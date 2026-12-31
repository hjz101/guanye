import SwiftData
import CryptoKit
import UIKit
import XCTest
import WebKit
import os
@testable import NovelReader

final class LegadoAdvancedCompatibilityTests: XCTestCase {
    @MainActor
    func testDisabledBrowserCookiesMergeWithoutSeedingOrLeakingHTTPOnly() async throws {
        let suite = "BrowserMerge.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let source = LegadoBookSource(bookSourceUrl: "聚合源A", bookSourceName: "A", enabledCookieJar: false)
        store.setCookie("qttoken=kept", for: "api.example.test", sourceKey: source.bookSourceUrl)
        let request = LegadoBrowserRequest(id: UUID(), url: "https://fanqienovel.com/", title: "登录", htmlContent: nil,
                                          sourceKey: source.bookSourceUrl, enabledCookieJar: false, store: store)
        let configuration = request.makeWebConfiguration()
        await request.seedCookies(in: configuration.websiteDataStore.httpCookieStore)
        let seeded = await configuration.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertEqual(seeded.map(\.name), ["qttoken"])
        let visible = try XCTUnwrap(HTTPCookie(properties: [.domain: "fanqienovel.com", .path: "/", .name: "sessionid", .value: "visible"]))
        let psl = try XCTUnwrap(HTTPCookie(properties: [.domain: ".co.uk", .path: "/", .name: "bad", .value: "rejected"]))
        let loginURL = try XCTUnwrap(URL(string: "https://fanqienovel.com/"))
        let browserHTTPOnly = try XCTUnwrap(HTTPCookie.cookies(
            withResponseHeaderFields: ["Set-Cookie": "secret=hidden; HttpOnly; Secure; Path=/"],
            for: loginURL
        ).first)
        request.persistBrowserCookies([visible, psl, browserHTTPOnly])
        let output = try await LegadoJSSandbox.evaluateAsync(
            script: "cookie.getKey('fanqienovel.com', 'sessionid') + '|' + cookie.getKey('api.example.test', 'qttoken') + '|' + cookie.getKey('fanqienovel.com', 'secret');",
            result: "", config: LegadoJSContextConfig(source: source, baseUrl: request.url, store: store))
        XCTAssertEqual(output, "visible|kept|hidden")
        XCTAssertTrue(store.requestCookieHeader(for: request.url, sourceKey: source.bookSourceUrl).contains("secret=hidden"))
        XCTAssertEqual(store.getCookie(for: request.url, sourceKey: "聚合源B"), "")
        XCTAssertEqual(store.requestCookieHeader(for: "https://victim.co.uk", sourceKey: source.bookSourceUrl), "")
        // Pre-existing HttpOnly response cookies cannot be downgraded by script setCookie.
        store.captureResponseCookies(from: try XCTUnwrap(HTTPURLResponse(url: loginURL, statusCode: 200, httpVersion: nil,
            headerFields: ["Set-Cookie": "protected=server; HttpOnly; Secure; Path=/"])), url: loginURL, sourceKey: source.bookSourceUrl)
        store.setCookie("protected=client", for: "https://fanqienovel.com/", sourceKey: source.bookSourceUrl)
        XCTAssertEqual(store.getCookieValue(for: "https://fanqienovel.com/", key: "protected", sourceKey: source.bookSourceUrl), "server")
        XCTAssertTrue(store.requestCookieHeader(for: "https://fanqienovel.com/", sourceKey: source.bookSourceUrl).contains("protected=server"))
        let freshConfig = request.makeWebConfiguration()
        await request.seedCookies(in: freshConfig.websiteDataStore.httpCookieStore)
        let reseeded = await freshConfig.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertTrue(reseeded.contains { $0.name == "secret" && $0.isHTTPOnly })
        request.persistBrowserCookies([])
        XCTAssertEqual(store.getCookieValue(for: "api.example.test", key: "qttoken", sourceKey: source.bookSourceUrl), "kept")
    }

    func testLenientWebContentFieldsAndLegacyDefaults() throws {
        for value in ["true", "1", "\"true\"", "\"1\""] {
            let data = Data("{\"content\":\"$.url\",\"webView\":\(value),\"sourceRegex\":\"play\",\"webJs\":\"document.title\"}".utf8)
            let rule = try JSONDecoder().decode(LegadoRuleContent.self, from: data)
            XCTAssertEqual(rule.webView, true)
            XCTAssertEqual(rule.sourceRegex, "play")
            XCTAssertEqual(rule.webJs, "document.title")
        }
        let legacy = try JSONDecoder().decode(LegadoRuleContent.self, from: Data(#"{"content":"text","webView":{},"sourceRegex":7}"#.utf8))
        XCTAssertEqual(legacy.content, "text")
        XCTAssertNil(legacy.webView)
        XCTAssertNil(legacy.sourceRegex)
        XCTAssertNil(legacy.webJs)
    }

    func testMediaRegexCaptureDefaultFallbackAndWebJSResult() {
        let base = "https://site.test/chapter/1"
        XCTAssertEqual(LegadoMediaMatcher.extract(from: #"{"play":"https:\/\/cdn.test\/stream?id=1"}"#, baseURL: base,
                                                 sourceRegex: #"play":"([^"]+)"#)?.absoluteString, "https://cdn.test/stream?id=1")
        XCTAssertEqual(LegadoMediaMatcher.extract(from: "<audio src='/ep.m4b?token=x&amp;t=2'>", baseURL: base)?.absoluteString,
                       "https://site.test/ep.m4b?token=x&t=2")
        XCTAssertEqual(LegadoMediaMatcher.extract(from: "https://cdn.test/ep.WEBM?t=1", baseURL: base, sourceRegex: "[invalid")?.host, "cdn.test")
        XCTAssertEqual(LegadoMediaMatcher.extract(from: "https://cdn.test/play?id=2", baseURL: base, isJavaScriptResult: true)?.path, "/play")
        XCTAssertNil(LegadoMediaMatcher.extract(from: "<html><a href='https://site.test/login'>Login</a></html>", baseURL: base))
        XCTAssertNil(LegadoMediaMatcher.extract(from: "javascript:alert(1)", baseURL: base, isJavaScriptResult: true))
        XCTAssertNil(LegadoMediaMatcher.extract(from: "blob:https://cdn.test/1", baseURL: base, isJavaScriptResult: true))
        for ext in ["mp3", "m4a", "m4b", "aac", "m3u8", "mp4", "flv", "webm"] {
            XCTAssertNotNil(LegadoMediaMatcher.extract(from: "https://cdn.test/a.\(ext)?x=1", baseURL: base))
        }
    }

    @MainActor
    func testJSRefreshExploreAndReLoginPublishSourceScopedTokens() async throws {
        let bridge = LegadoUIBridge.shared
        let key = "signals-\(UUID())"
        let other = "other-\(UUID())"
        let previous = bridge.exploreRefreshTokens[key]
        let loginPrevious = bridge.loginRefreshTokens[key]
        let revision = DiscoverExploreCache.shared.revision
        DiscoverExploreCache.shared.booksByKey["\(key)::kind"] = []
        DiscoverExploreCache.shared.booksByKey["\(other)::kind"] = []
        defer { DiscoverExploreCache.shared.invalidate(sourceURL: other, notify: false) }
        let source = LegadoBookSource(bookSourceUrl: key, bookSourceName: "signals")
        _ = try await LegadoJSSandbox.evaluateAsync(script: "java.refreshExplore(); java.reLoginView(); 'ok';", result: "",
                                                   config: LegadoJSContextConfig(source: source, baseUrl: "https://signals.test"))
        let deadline = Date().addingTimeInterval(1)
        while (bridge.exploreRefreshTokens[key] == previous || bridge.loginRefreshTokens[key] == loginPrevious), Date() < deadline {
            await Task.yield()
        }
        XCTAssertNotEqual(bridge.exploreRefreshTokens[key], previous)
        XCTAssertNotEqual(bridge.loginRefreshTokens[key], loginPrevious)
        XCTAssertNil(bridge.exploreRefreshTokens[other])
        XCTAssertNil(DiscoverExploreCache.shared.booksByKey["\(key)::kind"])
        XCTAssertNotNil(DiscoverExploreCache.shared.booksByKey["\(other)::kind"])
        XCTAssertGreaterThan(DiscoverExploreCache.shared.revision, revision)
    }

    func testMowanBookSourceEndToEndExploreSearchTOCMediaAndComments() async throws {
        let suite = "MowanCompat.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)

        let mowanSource = try Self.makeMowanSource()
        let authCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "www.mowan.lol", .path: "/", .name: "Authorization", .value: "Bearer%20tok123"
        ]))
        let devCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "www.mowan.lol", .path: "/", .name: "X-Device-ID", .value: "dev-xyz"
        ]))
        store.mergeBrowserCookies([authCookie, devCookie], sourceKey: mowanSource.bookSourceUrl)

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MowanMockURLProtocol.self]
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }
        MowanMockURLProtocol.reset()

        let provider = LegadoProvider(source: mowanSource, store: store, session: session)

        // 1. Explore kinds + padding placeholder filtering + select filter action
        let initialKinds = try await provider.fetchExploreKinds()
        XCTAssertFalse(initialKinds.contains(where: { $0.title == "--" }))
        let platformFilter = try XCTUnwrap(initialKinds.first(where: { $0.isSelectFilter && $0.title == "请选择平台" }))
        XCTAssertEqual(platformFilter.selectedValue, "番茄小说")
        let hotTab = try XCTUnwrap(initialKinds.first(where: { $0.title == "热门榜" }))
        XCTAssertTrue(hotTab.url.contains("/api/discover/content?source=fanqie&tab=hot"))

        _ = try await provider.executeExploreFilterAction(
            kind: platformFilter,
            selectedOption: "星星短剧",
            allFilters: [platformFilter]
        )
        let dramaKinds = try await provider.fetchExploreKinds()
        XCTAssertEqual(dramaKinds.first(where: \.isSelectFilter)?.selectedValue, "星星短剧")
        XCTAssertTrue(dramaKinds.contains(where: { $0.title == "热播短剧" }))

        // 2. Explore with empty `ruleExplore: {}` falls back to `ruleSearch` + template-prefix `<js>` bookUrl
        let explored = try await provider.explore(urlSpec: hotTab.url, page: 1)
        XCTAssertEqual(explored.count, 1)
        XCTAssertEqual(explored[0].title, "玄鉴仙族")
        XCTAssertTrue(explored[0].bookURL.hasPrefix("data:;base64,"))
        XCTAssertTrue(explored[0].bookURL.contains(#"{"type":"mw"}"#))

        // 3. Search verifies decoded Authorization header (`%20` -> space), X-Device-ID, and User-Agent
        let searched = try await provider.search(keyword: "我的", page: 1)
        XCTAssertEqual(searched.count, 1)
        let capturedHeaders = MowanMockURLProtocol.lastHeaders(forPathPrefix: "/api/search")
        XCTAssertEqual(capturedHeaders["authorization"], "Bearer tok123")
        XCTAssertEqual(capturedHeaders["x-device-id"], "dev-xyz")
        XCTAssertEqual(capturedHeaders["user-agent"], "yuedu_app")

        // 4. TOC + enriched `ruleBookInfo` metadata in a single fetch (`init` + `intro`/`kind` + `tocUrl` + `chapterUrl`)
        let descriptor = BookDescriptor(
            id: UUID(),
            title: explored[0].title,
            sourceType: .legadoSource,
            sourceIdentifier: mowanSource.bookSourceUrl,
            bookURL: explored[0].bookURL,
            tocURL: explored[0].tocURL
        )
        let (chapters, bookInfo) = try await provider.fetchChaptersAndBookInfo(for: descriptor)
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].title, "第一章 初入仙途")
        XCTAssertTrue(chapters[0].url.hasPrefix("data:;base64,"))
        XCTAssertEqual(bookInfo?.author, "季越人")
        XCTAssertEqual(bookInfo?.kindTags, ["仙侠", "连载"])
        XCTAssertTrue(bookInfo?.intro?.contains("源站：fanqie") == true)
        XCTAssertEqual(MowanMockURLProtocol.requestCount(forPath: "/api/book/detail"), 1)

        // 5. Structured chapter content (`Content(res)`): lowercase `"style":"text"` 段评 + `showChapter` 本章说
        let structured = try await provider.fetchStructuredContent(for: descriptor, chapter: chapters[0])
        XCTAssertTrue(structured.plainText.contains("第一段正文内容"))
        XCTAssertTrue(structured.plainText.contains("第二段无评内容"))
        XCTAssertEqual(structured.comments.paragraphAnchorsByIndex[0]?.count, 12)
        XCTAssertEqual(structured.comments.paragraphAnchorsByIndex[0]?.remoteURL, "https://www.mowan.lol/comment/para/p1")
        XCTAssertTrue(structured.comments.godCommentsByParagraphIndex.isEmpty, "Paragraph bubbles must not be misclassified as god comments")
        XCTAssertEqual(structured.comments.chapterAnchor?.title, "本章说")
        XCTAssertEqual(structured.comments.chapterAnchor?.count, 88)
        XCTAssertEqual(structured.comments.chapterAnchor?.remoteURL, "https://www.mowan.lol/comment/chapter/c1")

        // 6. Multi-media routing detection on `type=audio` / `type=image` / `type=video` data:;base64 URLs
        let b64: (String) -> String = { raw in
            "data:;base64,\(Data(raw.utf8).base64EncodedString()),{\"type\":\"mw\"}"
        }
        XCTAssertTrue(LegadoProvider.isAudioBookURL(b64("/api/chapter/content?source=fq&chapter_id=1&type=audio")))
        XCTAssertTrue(LegadoProvider.isMangaBookURL(b64("/api/chapter/content?source=mh&chapter_id=1&type=image")))
        XCTAssertTrue(LegadoProvider.isVideoBookURL(b64("/api/chapter/content?source=xx&chapter_id=1&type=video")))
        XCTAssertFalse(LegadoProvider.isAudioBookURL(b64("/api/chapter/content?source=fq&chapter_id=1&type=novel")))
        XCTAssertFalse(LegadoProvider.isMangaBookURL(b64("/api/chapter/content?source=fq&chapter_id=1&type=novel")))
        XCTAssertFalse(LegadoProvider.isVideoBookURL(b64("/api/chapter/content?source=fq&chapter_id=1&type=novel")))

        // 7. 4-argument `java.showBrowser(url, htmlContent, initJS, config)` preserves HTML body instead of using it as title
        _ = try await LegadoJSSandbox.evaluateAsync(
            script: #"java.showBrowser("https://www.mowan.lol/comment/para/p1", "<html><body><div id='c'>热评</div></body></html>", "window.java=java;", "{\"heightPercentage\":0.8}"); 'ok';"#,
            result: "",
            config: LegadoJSContextConfig(source: mowanSource, baseUrl: mowanSource.bookSourceUrl, store: store)
        )
        let deadline = Date().addingTimeInterval(1.0)
        while await MainActor.run(body: { LegadoUIBridge.shared.activeBrowserRequest?.url != "https://www.mowan.lol/comment/para/p1" }), Date() < deadline {
            await Task.yield()
        }
        let browserReq = await MainActor.run { LegadoUIBridge.shared.activeBrowserRequest }
        XCTAssertEqual(browserReq?.url, "https://www.mowan.lol/comment/para/p1")
        XCTAssertEqual(browserReq?.title, "详情")
        XCTAssertEqual(browserReq?.htmlContent, "<html><body><div id='c'>热评</div></body></html>")
        if let id = browserReq?.id {
            await MainActor.run { LegadoUIBridge.shared.cancelBrowserRequest(id) }
        }
    }

    private static func makeMowanSource() throws -> LegadoBookSource {
        let rawJSON = #"""
        [
          {
            "bookSourceName": "魔丸小说",
            "bookSourceType": 0,
            "bookSourceUrl": "https://www.mowan.lol",
            "enabled": true,
            "enabledCookieJar": false,
            "loginUrl": "https://www.mowan.lol/user/me?app=yuedu&version=26.11.8",
            "jsLib": "let mw=\"https://www.mowan.lol\";function getCookie(k){let{java,cookie}=this;let cookieValue=String(cookie.getCookie(mw))||String(java.getCookie(mw));let parts=cookieValue.split(\";\");for(let i=0;i<parts.length;i++){let part=parts[i].trim();let idx=part.indexOf(k+\"=\");if(idx===0){return part.substring(k.length+1)}}return\"\"}function Api(url,method){method=method||'GET';let{java}=this;let XDeviceID=this.getCookie('X-Device-ID');let Authorization=this.getCookie('Authorization');if(typeof Authorization==='string'){Authorization=Authorization.replace(\"%20\",\" \")}else{Authorization=String(Authorization).replace(\"%20\",\" \")};let options={method:method,headers:JSON.stringify({'Authorization':Authorization,'X-Device-ID':XDeviceID,'Content-Type':'application/json','User-Agent':'yuedu_app','Referer':mw})};return mw+url+','+JSON.stringify(options)}function createBubble(number,url,bubble){let num=number>99?\"99+\":number.toString();bubble=bubble.replace('$num',num);var encodedBubble=this.java.base64Encode(bubble);encodedBubble=`data:image/svg+xml;base64,${encodedBubble},{\"click\":\"showPara('${mw+url}' )\",\"style\":\"text\"}`;return`<img src=\"${encodedBubble}\">`}function createChapter(url,svg){var encodedSvg=this.java.base64Encode(svg);encodedSvg=`data:image/svg+xml;base64,${encodedSvg},{\"click\":\"showChapter('${mw+url}' )\",\"style\":\"FULL\"}`;return`<img src=\"${encodedSvg}\">`}function show(k,v){const{java,cache}=this;cache.put(v,k);java.refreshExplore();}function create(k,chars,defaultV,v,size){return{title:k,type:\"select\",chars:chars,default:defaultV,action:`show(infoMap['${k}'],'${v}')`,style:{layout_flexGrow:1,layout_flexBasisPercent:size}}}function Env(){const{java,source}=this;try{if(typeof java.reLoginView==='function')return 1;}catch(e){}return 1;}function Content(res){let evn=this.Env();let text=res.data.paragraphs;if(!text){return res.data.msg||\"暂无数据\";}let enabledPara=res.data.comment.enabled;let bubble=enabledPara?res.data.comment.bubble.svg:\"\";let enabledChapter=res.data.comment.chapter_enabled;let chapterSvgs=enabledChapter?res.data.comment.chapter_card.svg:\"\";var contents=[];for(var i=0;i<text.length;i++){var item=text[i];var html=\"\";if(item.comment_count>0&&enabledPara&&bubble!=''&&evn==1){html='<p>'+item.text+this.createBubble(item.comment_count,item.comment_url,bubble)+'</p>';}else{html=item.text;}contents.push(html);}let content=contents.join(\"\\n\");if(enabledChapter&&chapterSvgs!=\"\"&&evn==1){content+='\\n'+this.createChapter(res.data.comment.chapter_card.url,chapterSvgs);}return content;}",
            "exploreUrl": "<js>\nfunction styles(so){var dateT='today_discover_tabs';var res=null;var cacheData=cache.get(dateT)+'1';if(cacheData){try{res=JSON.parse(cacheData);}catch(e){res=null;}}if(!res){res=JSON.parse(java.ajax(Api('/api/discover/tabs')));if(res&&res.code==0){cache.put(dateT,JSON.stringify(res));}}if(!res||res.code!=0||!res.data||!res.data.sources){return[{title:'请先登陆，登陆后刷新发现页即可',url:'',style:{layout_flexGrow:1,layout_flexBasisPercent:1}}];}var item=res.data.sources.find(function(x){return x.name==so;});var out=[];for(var i=0;i<item.tabs.length;i++){var t=item.tabs[i];if(t.section){out.push({title:t.title,url:'',style:{layout_flexGrow:1,layout_flexBasisPercent:1}});}else{out.push({title:t.title,url:Api('/api/discover/content?source='+encodeURIComponent(item.source)+'&tab='+encodeURIComponent(t.key)+'&page={{page}}&page_size=12'),style:{layout_flexGrow:1,layout_flexBasisPercent:0.25}});}}out.push({title:'--',url:'',style:{layout_flexGrow:1,layout_flexBasisPercent:0.25}});return out;}\nvar so=cache.get('sources')||'番茄小说';\nvar s=[create('请选择平台',['番茄小说','星星短剧'],so,'sources',1)];\nJSON.stringify(s.concat(styles(so)));\n</js>",
            "searchUrl": "<js>Api('/api/search?keyword={{key}}&page={{page}}&page_size=20')</js>",
            "ruleExplore": {},
            "ruleSearch": {
              "author": "author",
              "bookList": "<js>\nresult = JSON.parse(result);\nJSON.stringify(result)\n</js>\n$.data.items",
              "bookUrl": "/api/book/detail?source={{$.source}}&book_id={{$.id}}\n<js>\n`data:;base64,${java.base64Encode(result)},{\"type\":\"mw\"}`\n</js>",
              "coverUrl": "cover",
              "intro": "description",
              "kind": "{{$.category}},{{$.status}}",
              "lastChapter": "源站：{{$.source}}",
              "name": "name"
            },
            "ruleBookInfo": {
              "author": "$.data.author",
              "init": "<js>\nlet url = java.hexDecodeToString(result);\njava.ajax(Api(url));\n</js>",
              "intro": "<js>\nresult = JSON.parse(result);\n`源站：${result.data.source}\\n${result.data.description}`\n</js>",
              "kind": "{{$.data.category}},{{$.data.status}}",
              "name": "$.data.name",
              "tocUrl": "/api/book/chapters?source={{$.data.source}}&book_id={{$.data.id}}&type={{$.data.type}}\n<js>\n`data:;base64,${java.base64Encode(result)},{\"type\":\"mw\"}`\n</js>"
            },
            "ruleToc": {
              "chapterList": "<js>\nlet url = java.hexDecodeToString(result);\nlet resStr = java.ajax(Api(url));\nlet sourceType = url.match(/type=([^&]+)/)[1];\njava.put('sourceType', sourceType);\nresStr;\n</js>\n$.data.chapters",
              "chapterName": "$.name",
              "chapterUrl": "/api/chapter/content?source={{$.source}}&chapter_id={{$.id}}&type={{java.get('sourceType')}}\n<js>\n`data:;base64,${java.base64Encode(result)},{\"type\":\"mw\"}`\n</js>"
            },
            "ruleContent": {
              "content": "<js>\nlet url = java.hexDecodeToString(result);\nresult = JSON.parse(java.ajax(Api(url)));\nlet content;\nlet sourceType = url.match(/type=([^&]+)/)[1];\nif (result.code != 0) { content = result.message; }\nelse if (sourceType == 'novel') { content = Content(result); }\nelse { content = result.data.content; }\n</js>"
            }
          }
        ]
        """#
        let sources = try LegadoBookSource.decodeSources(from: Data(rawJSON.utf8))
        return try XCTUnwrap(sources.first)
    }

    // MARK: - syiism Aggregate Source Compatibility (`source.putVariable`, `toggle` loginUi, 3-arg `startBrowser`)

    func testSourcePutVariableToggleLoginUIAndThreeArgStartBrowser() async throws {
        let store = LegadoRuntimeStore(defaults: UserDefaults(suiteName: "syiism-compat-\(UUID().uuidString)")!)
        let sourceKey = "syiism聚合-test-\(UUID().uuidString)"
        let source = LegadoBookSource(
            bookSourceUrl: sourceKey,
            bookSourceName: "syiism聚合",
            bookSourceGroup: "syiism聚合",
            bookSourceType: 0,
            enabled: true,
            jsLib: """
            function GET(k) {
              var d = {};
              try { d = JSON.parse(source.getVariable() || "{}"); } catch (e) { d = {}; }
              return d[k] || '';
            }
            function SET(k, v) {
              var d = {};
              try { d = JSON.parse(source.getVariable() || "{}"); } catch (e) { d = {}; }
              d[k] = v;
              source.putVariable(JSON.stringify(d, null, '\\t'));
            }
            """,
            loginUrl: """
            function login() {
              let loginInfo = source.getLoginInfoMap();
              SET('showComm', loginInfo.get('社区开关') == '✅');
              SET('host', loginInfo.get('网关地址') || 'https://loomproxy.dpdns.org');
              SET('groupSeen', source.bookSourceGroup || '');
              return 'ok';
            }
            function toggleCommunity() {
              let t = GET('showComm');
              SET('showComm', !t);
            }
            function openHelp() {
              java.startBrowser('about:blank', 'syiism 使用说明', '<h1>帮助正文</h1>');
            }
            """,
            loginUi: """
            @js:
            JSON.stringify([
              {"name":"社区开关","type":"toggle","chars":["🔳","✅"],"default":"✅","action":"toggleCommunity()"},
              {"name":"网关地址","type":"text","default":"https://loomproxy.dpdns.org"},
              {"name":"大小","type":"select","chars":["TEXT","text"],"default":"text"}
            ]);
            """
        )

        let provider = LegadoProvider(source: source, store: store)

        // 1. Dynamic loginUi resolves toggle + text + select items
        let items = await provider.resolveLoginUI()
        XCTAssertEqual(items.count, 3)
        let toggleItem = try XCTUnwrap(items.first(where: { $0.name == "社区开关" }))
        XCTAssertTrue(toggleItem.isToggle)
        XCTAssertTrue(toggleItem.isOptionControl)

        // 2. Resolving initial toggle value must NOT run mutating `toggleCommunity()`
        let initialToggleVal = await provider.resolveLoginUISelectValue(for: toggleItem)
        XCTAssertEqual(initialToggleVal, "✅")
        XCTAssertEqual(store.getSourceVariable(sourceKey: sourceKey), "")

        // 3. Running `login()` succeeds via `source.putVariable` and preserves toggle state
        let formValues = ["社区开关": "✅", "网关地址": "https://loomproxy.dpdns.org", "大小": "text"]
        let merged = await MainActor.run {
            BookSourceLoginView.mergedLoginInfoForPersist(existing: [:], formValues: formValues, uiItems: items)
        }
        let mergedJSON = String(data: try JSONSerialization.data(withJSONObject: merged), encoding: .utf8)!
        _ = store.putLoginInfo(mergedJSON, sourceKey: sourceKey)

        let loginResult = try await provider.executeLoginAction(action: "login()", formValues: merged)
        XCTAssertEqual(loginResult, "ok")

        let savedVarDict = try XCTUnwrap(LegadoProvider.sourceVariableDictionary(sourceURL: sourceKey, store: store))
        XCTAssertEqual(savedVarDict["showComm"] as? Bool, true)
        XCTAssertEqual(savedVarDict["host"] as? String, "https://loomproxy.dpdns.org")
        XCTAssertEqual(savedVarDict["groupSeen"] as? String, "syiism聚合")

        // 4. Toggling updates loginInfoMap and executes `toggleCommunity()` via `source.putVariable`
        _ = try await provider.applyLoginUISelectChange(item: toggleItem, selectedValue: "🔳", formValues: merged)
        let toggledVarDict = try XCTUnwrap(LegadoProvider.sourceVariableDictionary(sourceURL: sourceKey, store: store))
        XCTAssertEqual(toggledVarDict["showComm"] as? Bool, false)
        XCTAssertEqual(store.getLoginInfoMap(sourceKey: sourceKey)["社区开关"], "🔳")

        // 5. 3-argument `java.startBrowser('about:blank', title, html)` passes explicit HTML
        _ = try await provider.executeLoginAction(action: "openHelp()", formValues: merged)
        try await Task.sleep(for: .milliseconds(100))
        let browserReq = await MainActor.run { LegadoUIBridge.shared.activeBrowserRequest }
        XCTAssertEqual(browserReq?.title, "syiism 使用说明")
        XCTAssertEqual(browserReq?.htmlContent, "<h1>帮助正文</h1>")
        await MainActor.run {
            if let id = browserReq?.id {
                LegadoUIBridge.shared.cancelBrowserRequest(id)
            }
        }
    }

    // MARK: - WebView `legado://import/bookSource` Interception & Upsert

    func testParseLegadoImportURLAndUpsertBookSourcesPreservingEnabledState() async throws {
        // 1. Standard Legado update panel link (percent-encoded remote URL)
        let validURL = try XCTUnwrap(URL(string: "legado://import/bookSource?src=https%3A%2F%2Floomproxy.dpdns.org%2Fdata%2Fshuyuan%2FbookSource.json"))
        XCTAssertEqual(
            LegadoBrowserRequest.parseLegadoImportURL(validURL),
            .remoteURL(try XCTUnwrap(URL(string: "https://loomproxy.dpdns.org/data/shuyuan/bookSource.json")))
        )

        // 2. Legacy aliases (`yuedu://`, `importonline`) & inline JSON
        let aliasURL = try XCTUnwrap(URL(string: "yuedu://import/importonline?src=https%3A%2F%2Fexample.com%2Fs.json"))
        XCTAssertEqual(
            LegadoBrowserRequest.parseLegadoImportURL(aliasURL),
            .remoteURL(try XCTUnwrap(URL(string: "https://example.com/s.json")))
        )

        // 3. Reject unsafe schemes (`file://`, `javascript:`) and non-import routes
        let fileURL = try XCTUnwrap(URL(string: "legado://import/bookSource?src=file%3A%2F%2F%2Fetc%2Fpasswd"))
        XCTAssertNil(LegadoBrowserRequest.parseLegadoImportURL(fileURL))
        let jsURL = try XCTUnwrap(URL(string: "legado://import/bookSource?src=javascript%3Aalert(1)"))
        XCTAssertNil(LegadoBrowserRequest.parseLegadoImportURL(jsURL))
        let otherRoute = try XCTUnwrap(URL(string: "legado://import/rssSource?src=https%3A%2F%2Fexample.com%2Frss.json"))
        XCTAssertNil(LegadoBrowserRequest.parseLegadoImportURL(otherRoute))

        // 4. Upsert into in-memory SwiftData ModelContext preserves existing enabled flag
        let container = try ModelContainer(
            for: BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let summary = try await MainActor.run {
            let ctx = container.mainContext
            let existing = BookSourceRecord(
                sourceURL: "syiism聚合",
                name: "syiism聚合-old",
                groupName: "old",
                enabled: true,
                rawJSON: #"{"bookSourceUrl":"syiism聚合","bookSourceName":"syiism聚合-old"}"#
            )
            ctx.insert(existing)
            try ctx.save()

            let payload = #"""
            [
              {
                "bookSourceUrl": "syiism聚合",
                "bookSourceName": "syiism聚合",
                "bookSourceGroup": "syiism聚合",
                "enabled": false,
                "loginUrl": "const version = '3.5.0';"
              },
              {
                "bookSourceUrl": "https://new-source.example.com",
                "bookSourceName": "新书源",
                "bookSourceGroup": "测试",
                "enabled": true
              }
            ]
            """#
            let result = try LegadoBrowserRequest.importLegadoBookSources(from: Data(payload.utf8), into: ctx)

            let records = try ctx.fetch(FetchDescriptor<BookSourceRecord>())
            XCTAssertEqual(records.count, 2)
            let updatedRec = try XCTUnwrap(records.first(where: { $0.sourceURL == "syiism聚合" }))
            XCTAssertEqual(updatedRec.name, "syiism聚合")
            XCTAssertEqual(updatedRec.groupName, "syiism聚合")
            XCTAssertTrue(updatedRec.enabled, "Updating an existing source must preserve its local enabled state")
            XCTAssertTrue(updatedRec.rawJSON.contains("3.5.0"))

            let newRec = try XCTUnwrap(records.first(where: { $0.sourceURL == "https://new-source.example.com" }))
            XCTAssertEqual(newRec.name, "新书源")
            XCTAssertTrue(newRec.enabled)
            return result
        }

        XCTAssertEqual(summary.inserted, 1)
        XCTAssertEqual(summary.updated, 1)
        XCTAssertEqual(summary.sourceNames, ["syiism聚合", "新书源"])
    }

    // MARK: - Per-Source Persistent WebView DataStore & Batch httpTTS Import

    @MainActor
    func testPersistentWebViewDataStoreIsolationAndBatchHttpTTSImport() async throws {
        // 1. Source-scoped WebView identifiers are deterministic & distinct across sources
        let keyA = "persist-test-source-A-\(UUID().uuidString)"
        let keyB = "persist-test-source-B-\(UUID().uuidString)"
        let idA1 = LegadoBrowserRequest.websiteDataStoreIdentifier(for: keyA)
        let idA2 = LegadoBrowserRequest.websiteDataStoreIdentifier(for: keyA)
        let idB = LegadoBrowserRequest.websiteDataStoreIdentifier(for: keyB)
        XCTAssertEqual(idA1, idA2)
        XCTAssertNotEqual(idA1, idB)

        // 2. Shared-store web login gets a persistent source-scoped WKWebsiteDataStore; HTML modal stays non-persistent
        let webReqA = LegadoBrowserRequest(id: UUID(), url: "https://loomproxy.dpdns.org/panel", title: "仪表盘", htmlContent: nil, sourceKey: keyA, enabledCookieJar: true, store: .shared)
        let htmlReqA = LegadoBrowserRequest(id: UUID(), url: "about:blank", title: "说明", htmlContent: "<h1>Hi</h1>", sourceKey: keyA, enabledCookieJar: true, store: .shared)
        let webConfigA = webReqA.makeWebConfiguration()
        let htmlConfigA = htmlReqA.makeWebConfiguration()
        XCTAssertTrue(webConfigA.websiteDataStore.isPersistent)
        XCTAssertEqual(webConfigA.websiteDataStore.identifier, idA1)
        XCTAssertFalse(htmlConfigA.websiteDataStore.isPersistent)
        await LegadoBrowserRequest.removePersistentWebData(for: keyA)

        // 3. Batch httpTTS import deduplicates and commits cleanly in one pass
        let suite = "BatchTTSImport.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ttsStore = TTSEngineConfigStore(defaults: defaults)
        let rawList = (1...50).map { i in
            CustomHTTPTTSConfig(name: "音色\(i)", urlTemplate: "https://tts.example.com/v1?id=\(i)&text={{speakText}}")
        }
        let firstPass = ttsStore.importParsedLegadoHttpTTSProfiles(rawList)
        XCTAssertEqual(firstPass.count, 50)
        XCTAssertEqual(ttsStore.savedCustomHTTPProfiles.count, 50)
        let secondPass = ttsStore.importParsedLegadoHttpTTSProfiles(rawList)
        XCTAssertEqual(secondPass.count, 50)
        XCTAssertEqual(ttsStore.savedCustomHTTPProfiles.count, 50, "Duplicate imports should update in place without duplicating")
    }

    func testLoginHeaderAutoMergeHtmlModalCookiePreservationAndScopedToast() async throws {
        MowanMockURLProtocol.reset()
        let suite = "LoginAuthFixes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        final class InMemoryKeychain: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String: Data] = [:]
            var operations: KeychainHelper.Operations {
                KeychainHelper.Operations(
                    copyMatching: { query in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        return self.lock.withLock {
                            if let data = self.items[account] { return (errSecSuccess, data as NSData) }
                            return (errSecItemNotFound, nil)
                        }
                    },
                    update: { query, attrs in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        return self.lock.withLock {
                            guard self.items[account] != nil else { return errSecItemNotFound }
                            if let data = attrs[kSecValueData as String] as? Data { self.items[account] = data }
                            return errSecSuccess
                        }
                    },
                    add: { query in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        return self.lock.withLock {
                            self.items[account] = query[kSecValueData as String] as? Data
                            return errSecSuccess
                        }
                    },
                    delete: { query in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        return self.lock.withLock {
                            self.items.removeValue(forKey: account)
                            return errSecSuccess
                        }
                    }
                )
            }
        }
        let keychain = InMemoryKeychain()
        let store = LegadoRuntimeStore(defaults: defaults, keychain: keychain.operations, useKeychainForCookies: false)
        let sourceKey = "https://www.mowan.lol"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MowanMockURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let source = LegadoBookSource(
            bookSourceUrl: sourceKey,
            bookSourceName: "鉴权测试源",
            bookSourceType: 0,
            enabled: true,
            enabledCookieJar: true,
            header: #"{"X-Source-Header":"from-source","Authorization":"Bearer stale"}"#,
            jsLib: """
            function login() {
              source.putLoginHeader(JSON.stringify({
                "Authorization": "Bearer fresh_jwt_123",
                "X-API-Key": "lp_key_999"
              }));
              java.toast("登录成功");
              return source.getLoginHeaderMap().get("Authorization") + "|" + source.loginHeaderMap["X-API-Key"];
            }
            """
        )

        // 1. `hasLoginScriptEntry` detects jsLib-defined `login` even when `loginUrl` is empty
        let hasEntry = await MainActor.run { BookSourceLoginView.hasLoginScriptEntry(for: source) }
        XCTAssertTrue(hasEntry)

        // 2. Running `login()` persists loginHeader JSON and exposes `getLoginHeaderMap()` / `loginHeaderMap`
        let provider = LegadoProvider(source: source, store: store, session: session)
        let loginOut = try await provider.executeLoginAction(
            action: "if (typeof login === 'function') { login(); }",
            formValues: [:]
        )
        XCTAssertEqual(loginOut, "Bearer fresh_jwt_123|lp_key_999")

        // 3. `LegadoNetwork.fetch` merges `loginHeader` above `source.header` and below per-request options
        _ = try await LegadoNetwork.fetch(
            urlSpec: "https://www.mowan.lol/api/search?keyword=test",
            baseUrl: sourceKey,
            sourceHeaderJSON: source.header,
            store: store,
            session: session,
            sourceKey: sourceKey,
            enabledCookieJar: true
        )
        let captured = MowanMockURLProtocol.lastHeaders(forPathPrefix: "/api/search")
        XCTAssertEqual(captured["authorization"], "Bearer fresh_jwt_123")
        XCTAssertEqual(captured["x-api-key"], "lp_key_999")
        XCTAssertEqual(captured["x-source-header"], "from-source")

        // 4. Raw non-JSON `loginHeader` values remain readable by `getLoginHeader()` without corrupting HTTP headers
        _ = store.putLoginHeader("raw_base64_token_only", sourceKey: sourceKey)
        XCTAssertEqual(store.getLoginHeader(sourceKey: sourceKey), "raw_base64_token_only")
        XCTAssertTrue(store.getLoginHeaderMap(sourceKey: sourceKey).isEmpty)

        // 5. Interactive HTML modals (e.g. help/selector) must NEVER wipe saved login cookies on dismiss
        let loginCookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "loomproxy_token",
            .value: "jwt_cookie_abc",
            .domain: "loomproxy.dpdns.org",
            .path: "/",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]))
        store.synchronizeBrowserCookies([loginCookie], sourceKey: sourceKey)
        XCTAssertEqual(
            store.requestCookieHeader(for: "https://loomproxy.dpdns.org/fq_novel/search?query=test", sourceKey: sourceKey),
            "loomproxy_token=jwt_cookie_abc"
        )
        let htmlModalReq = LegadoBrowserRequest(
            id: UUID(),
            url: "about:blank",
            title: "syiism 使用说明",
            htmlContent: "<h1>帮助</h1>",
            sourceKey: sourceKey,
            enabledCookieJar: true,
            store: store
        )
        htmlModalReq.persistBrowserCookies([])
        XCTAssertEqual(
            store.requestCookieHeader(for: "https://loomproxy.dpdns.org/fq_novel/search?query=test", sourceKey: sourceKey),
            "loomproxy_token=jwt_cookie_abc",
            "Dismissing an HTML modal must not wipe saved web-login cookies"
        )

        // 5b. Deleting a source (`purgeAllData`) must wipe active v3 cookie storage and memory cache too
        store.purgeAllData(forSourceKey: sourceKey)
        XCTAssertEqual(
            store.requestCookieHeader(for: "https://loomproxy.dpdns.org/fq_novel/search?query=test", sourceKey: sourceKey),
            "",
            "purgeAllData must clear active cookie3 entries so deleted sources leave no residual session"
        )

        // 6. JS `java.toast` carries `toastSourceKey` so cross-source toasts cannot bleed into another source's login UI
        try await Task.sleep(for: .milliseconds(80))
        await MainActor.run {
            XCTAssertEqual(LegadoUIBridge.shared.toastSourceKey, sourceKey)
            LegadoUIBridge.shared.dismissToast()
            XCTAssertNil(LegadoUIBridge.shared.toastSourceKey)
        }
    }

    func testJMAESDecryptSourceKVAndDirectURLConnectionCompatibility() async throws {
        MowanMockURLProtocol.reset()
        let suite = "test.legado.jm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LegadoRuntimeStore(defaults: defaults, useKeychainForCookies: false)
        let sourceKey = "https://www.cdnhjk.net"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [JMMockURLProtocol.self]
        let session = URLSession(configuration: cfg)
        JMMockURLProtocol.reset()

        let source = LegadoBookSource(
            bookSourceUrl: sourceKey,
            bookSourceName: "禁漫兼容测试",
            bookSourceType: 2,
            enabled: true,
            enabledCookieJar: true,
            jsLib: """
            var TOKEN = '185Hcomic3PAPP7R';
            var KEYSEED = 'diosfjckwpqpdfjkvnqQjsik';
            function decViaJava(b64, key) {
              return java.aesBase64DecodeToString(b64, key, 'AES/ECB/PKCS5Padding', '');
            }
            function decViaPackages(b64, key) {
              var raw = Packages.java.util.Base64.getDecoder().decode(b64);
              var ks = new Packages.java.lang.String(String(key)).getBytes('UTF-8');
              var spec = new Packages.javax.crypto.spec.SecretKeySpec(ks, 'AES');
              var ci = Packages.javax.crypto.Cipher.getInstance('AES/ECB/PKCS5Padding');
              ci.init(Packages.javax.crypto.Cipher.DECRYPT_MODE, spec);
              var out = ci.doFinal(raw);
              return String(new Packages.java.lang.String(out, 'UTF-8'));
            }
            function doLogin() {
              var info = source.getLoginInfoMap();
              var t = 1700000000;
              var raw = java.ajax('https://www.cdnhjk.net/login?lang=TW,{"method":"POST","body":"username=' + info.get('账号') + '&password=' + info.get('密码') + '"}');
              var j = JSON.parse(raw);
              var k = java.md5Encode(String(t) + TOKEN);
              var d1 = JSON.parse(decViaJava(j.data, k));
              var d2 = JSON.parse(decViaPackages(j.data, k));
              source.put('jm_avs', d1.s);
              source.put('jm_uid', d1.uid);
              source.putLoginHeader(JSON.stringify({ "Authorization": "Bearer secret_jwt", "Cookie": "AVS=" + d1.s }));
              return d1.s + '|' + d2.uid;
            }
            function fetchTosAndPing() {
              var u = new Packages.java.net.URL('https://tos.jm.test/newsvr-2025.txt');
              var conn = u.openConnection();
              conn.setRequestMethod('GET');
              conn.setConnectTimeout(5000);
              conn.setReadTimeout(5000);
              conn.setRequestProperty('User-Agent', 'okhttp/4.9.3');
              var code = conn.getResponseCode();
              var rd = new Packages.java.io.BufferedReader(new Packages.java.io.InputStreamReader(conn.getInputStream(), 'UTF-8'));
              var sb = '', ln = '';
              while ((ln = rd.readLine()) !== null) { sb += ln; }
              rd.close();
              conn.disconnect();
              var hosts = JSON.parse(decViaJava(sb, java.md5Encode(KEYSEED))).Server.join(',');

              var pu = new Packages.java.net.URL('https://cdn.jm.test/media/albums/1.jpg');
              var pconn = pu.openConnection();
              pconn.setRequestMethod('HEAD');
              var pcode = pconn.getResponseCode();
              var pct = pconn.getContentType();
              var pcl = pconn.getContentLength();
              pconn.disconnect();

              var cResp = java.connect('https://tos.jm.test/newsvr-2025.txt', '{"User-Agent":"okhttp/4.9.3"}', 5000);
              return code + '|' + hosts + '|' + pcode + '|' + pct + '|' + pcl + '|' + (cResp.body().length > 0 ? 'ok' : 'empty');
            }
            """,
            loginUrl: "function login() { return doLogin(); }"
        )

        _ = store.putLoginInfo(#"{"账号":"caohuanmm","密码":"pw123"}"#, sourceKey: sourceKey)
        let provider = LegadoProvider(source: source, store: store, session: session)

        // 1. Login decrypts AES/ECB/PKCS5Padding via both `java.aesBase64DecodeToString` and `Packages.javax.crypto.Cipher`, and persists via `source.put`
        let loginOut = try await provider.executeLoginAction(
            action: "login()",
            formValues: ["账号": "caohuanmm", "密码": "pw123"]
        )
        XCTAssertEqual(loginOut, "avs_session_789|u42")

        // 2. `source.get` persists across fresh JSContexts and `source.put(k, '')` clears keys cleanly
        let persisted = try await provider.executeLoginAction(
            action: "source.get('jm_avs') + ':' + source.get('jm_uid')",
            formValues: [:]
        )
        XCTAssertEqual(persisted, "avs_session_789:u42")

        // 3. `Packages.java.net.URL.openConnection()` (GET + HEAD) and 3-arg `java.connect(url, headers, timeout)` work without leaking `Authorization`
        let netOut = try await provider.executeLoginAction(action: "fetchTosAndPing()", formValues: [:])
        XCTAssertEqual(netOut, "200|www.cdnhjk.net,www.cdnutc.cc|200|image/jpeg|4096|ok")
        XCTAssertNil(JMMockURLProtocol.lastAuthHeader(forHost: "tos.jm.test"))
        XCTAssertNil(JMMockURLProtocol.lastAuthHeader(forHost: "cdn.jm.test"))

        // 4. Clearing a key removes it cleanly; non-JSON `sourceVariable` is never clobbered by `source.put`
        _ = try await provider.executeLoginAction(action: "source.put('jm_avs', '')", formValues: [:])
        XCTAssertEqual(store.getSourceVariableKey("jm_avs", sourceKey: sourceKey), "")
        store.setSourceVariable("https://raw-legacy-host.example", sourceKey: sourceKey)
        store.putSourceVariableKey("extra", value: "val1", sourceKey: sourceKey)
        XCTAssertEqual(store.getSourceVariable(sourceKey: sourceKey), "https://raw-legacy-host.example")
        XCTAssertEqual(store.getSourceVariableKey("extra", sourceKey: sourceKey), "val1")

        // 5. Discover `rankingKinds` preserves `{{jmBase()}}/...` URL templates while skipping pure JS action URLs,
        //    and `preferredInitialKind` skips empty `· 0` / `未登录` personal tabs in favor of `最新更新`
        let sampleKinds: [LegadoExploreKind] = [
            LegadoExploreKind(id: "h1", title: "📁 我的收藏", url: "", isHeader: true),
            LegadoExploreKind(id: "f0", title: "全部收藏 · 0", url: "https://www.cdnhjk.net/favorite?folder_id=0&page={{page}}", isHeader: false),
            LegadoExploreKind(id: "k1", title: "🔥 最新更新", url: "{{jmBase()}}/latest?page={{page}}&_k=latest", isHeader: false),
            LegadoExploreKind(id: "a1", title: "打开网页", url: "{{java.startBrowser('https://example.com')}}", isHeader: false)
        ]
        let ranked = await MainActor.run { DiscoverView.rankingKinds(in: sampleKinds) }
        XCTAssertEqual(ranked.map(\.title), ["全部收藏 · 0", "🔥 最新更新"])
        let preferred = await MainActor.run { DiscoverView.preferredInitialKind(in: sampleKinds) }
        XCTAssertEqual(preferred?.title, "🔥 最新更新")

        // 6. `<usehtml>` book intro strips tags & extracts `<button>@onclick:` cleanly
        let rawHTML = "<usehtml>更新时间　　2026-11-30<br>禁漫码　　JM1075073<br><br>正义 &amp; 无畏<br><br><b>收藏</b> <button>＋ 全部收藏@onclick:favTapAdd('1075073','0')</button> <button>✕ 取消收藏@onclick:favTapDel('1075073')</button></usehtml>"
        XCTAssertTrue(BookDetailUseWebIntroHelper.isUseHTML(rawHTML))
        let parsed = BookDetailUseWebIntroHelper.parseUseHTML(rawHTML)
        XCTAssertFalse(parsed.bodyText.contains("<usehtml"))
        XCTAssertFalse(parsed.bodyText.contains("<br"))
        XCTAssertTrue(parsed.bodyText.contains("正义 & 无畏"))
        XCTAssertEqual(parsed.buttons.map(\.title), ["＋ 全部收藏", "✕ 取消收藏"])
        XCTAssertEqual(parsed.buttons.first?.script, "favTapAdd('1075073','0')")
        XCTAssertEqual(BookDetailUseWebIntroHelper.plainText(from: rawHTML), parsed.bodyText)

        // 7. JMComic3 vertical-strip unscrambler matches official strip counts & restores pixel-exact rows (including non-divisible remainder height)
        XCTAssertNil(JMMangaImageUnscrambler.stripCount(for: URL(string: "https://cdn-msp.jmapiproxy1.cc/media/photos/220979/00001.webp")!))
        XCTAssertNil(JMMangaImageUnscrambler.stripCount(for: URL(string: "https://cdn-msp.jmapiproxy1.cc/media/photos/1502106/00001.gif")!))
        XCTAssertNil(JMMangaImageUnscrambler.stripCount(for: URL(string: "https://cdn-msp.jmapiproxy1.cc/media/albums/1502106.jpg")!))
        XCTAssertEqual(JMMangaImageUnscrambler.stripCount(for: URL(string: "https://cdn-msp.jmapiproxy1.cc/media/photos/250000/00001.webp")!), 10)

        let probeURL = URL(string: "https://cdn-msp3.jmapiproxy1.cc/media/photos/1502106/00001.webp?t=123")!
        let probeDigest = Insecure.MD5.hash(data: Data("150210600001".utf8)).map { String(format: "%02x", $0) }.joined()
        let expectedBucket = Int(probeDigest.utf8.last!) % 8
        let expectedStrips = [2, 4, 6, 8, 10, 12, 14, 16][expectedBucket]
        XCTAssertEqual(JMMangaImageUnscrambler.stripCount(for: probeURL), expectedStrips)

        // Build a synthetic scrambled 4x15 image (num=4, copyH=3, rem=3 -> strip 0 at bottom is 6px tall, strips 1..3 are 3px tall)
        // Scrambled top-to-bottom bands: [y 0..2]=band3(blue), [y 3..5]=band2(green), [y 6..8]=band1(yellow), [y 9..14]=band0(red)
        // Unscrambled top-to-bottom MUST be: [y 0..5]=red, [y 6..8]=yellow, [y 9..11]=green, [y 12..14]=blue
        let w = 4, h = 15
        var rawPixels = [UInt8](repeating: 0, count: w * h * 4)
        func fillRows(_ range: Range<Int>, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
            for row in range {
                for col in 0..<w {
                    let off = (row * w + col) * 4
                    rawPixels[off] = r; rawPixels[off + 1] = g; rawPixels[off + 2] = b; rawPixels[off + 3] = 255
                }
            }
        }
        fillRows(0..<3, 0, 0, 255)      // band 3 (blue) at top of scrambled
        fillRows(3..<6, 0, 255, 0)      // band 2 (green)
        fillRows(6..<9, 255, 255, 0)    // band 1 (yellow)
        fillRows(9..<15, 255, 0, 0)     // band 0 (red, 6px with remainder) at bottom of scrambled

        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let scrambledCG = rawPixels.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi)?.makeImage()
        }
        let restoredCG = try XCTUnwrap(JMMangaImageUnscrambler.unscramble(try XCTUnwrap(scrambledCG), stripCount: 4, maxPixelSize: 2400))
        XCTAssertEqual(restoredCG.width, w)
        XCTAssertEqual(restoredCG.height, h)
        var outPixels = [UInt8](repeating: 0, count: w * h * 4)
        outPixels.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi) {
                ctx.draw(restoredCG, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        func rgb(atTopRow row: Int) -> [UInt8] {
            let off = row * w * 4
            return [outPixels[off], outPixels[off + 1], outPixels[off + 2]]
        }
        XCTAssertEqual(rgb(atTopRow: 0), [255, 0, 0])     // band 0 top
        XCTAssertEqual(rgb(atTopRow: 5), [255, 0, 0])     // band 0 bottom (6px tall!)
        XCTAssertEqual(rgb(atTopRow: 6), [255, 255, 0])   // band 1
        XCTAssertEqual(rgb(atTopRow: 9), [0, 255, 0])     // band 2
        XCTAssertEqual(rgb(atTopRow: 12), [0, 0, 255])    // band 3
        XCTAssertEqual(rgb(atTopRow: 14), [0, 0, 255])    // band 3 bottom
    }

    func testDiscoverPersonalBookshelfAndFocusedPaginationDeduplication() async throws {
        // 1. Personal bookshelf endpoints with real HTTP URLs (大灰狼: 番茄个人中心 / 大灰狼个人中心)
        //    stay in Discover `rankingKinds`, while login/JS-action/empty 个人中心 stay filtered as settings actions.
        let kinds: [LegadoExploreKind] = [
            LegadoExploreKind(id: "dhl", title: "大灰狼个人中心", url: #"https://v5.langge.uk/get_book_shelf,{"headers":{"cookie":"k=v"}}"#, isHeader: false),
            LegadoExploreKind(id: "fq", title: "番茄个人中心", url: "https://v5.langge.uk/bookshelf?page={{page}}&ssionid=abc", isHeader: false),
            LegadoExploreKind(id: "ungrouped", title: "未分组", url: #"https://v5.langge.uk/bookshelf,{"method":"POST","body":{"book_ids":["1","2"],"page":"{{page}}"}}"#, isHeader: false),
            LegadoExploreKind(id: "login_fq", title: "登录番茄", url: #"{{java.startBrowser("https://fanqienovel.com/","番茄登录");}}"#, isHeader: false),
            LegadoExploreKind(id: "empty_center", title: "个人中心", url: "", isHeader: false),
            LegadoExploreKind(id: "js_center", title: "个人中心", url: "{{java.longToast('hi')}}", isHeader: false)
        ]

        let ranked = await MainActor.run { DiscoverView.rankingKinds(in: kinds) }
        XCTAssertEqual(ranked.map(\.title), ["大灰狼个人中心", "番茄个人中心", "未分组"])
        let emptyIsAction = await MainActor.run { DiscoverView.isSettingsActionKind(kinds[4]) }
        let jsIsAction = await MainActor.run { DiscoverView.isSettingsActionKind(kinds[5]) }
        let loginIsAction = await MainActor.run { DiscoverView.isSettingsActionKind(kinds[3]) }
        XCTAssertTrue(emptyIsAction)
        XCTAssertTrue(jsIsAction)
        XCTAssertTrue(loginIsAction)

        // 2. Full `LegadoProvider.explore(urlSpec:page:)` POST JSON bookshelf pagination expands `{{page}}` to `"2"`
        //    and sets `application/json` automatically.
        BookshelfPostMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BookshelfPostMockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        let dummySource = LegadoBookSource(
            bookSourceUrl: "https://bookshelf.dhl.test",
            bookSourceName: "大灰狼",
            ruleExplore: LegadoRuleSearch(bookList: "$.data", name: "$.book_name", author: "$.author", bookUrl: "$.book_id")
        )
        let rawSpec = #"https://bookshelf.dhl.test/bookshelf,{"method":"POST","body":{"book_ids":["7123","7456"],"page":"{{page}}"}}"#
        let booksP2 = try await LegadoProvider(source: dummySource, session: mockSession).explore(urlSpec: rawSpec, page: 2)
        XCTAssertEqual(booksP2.map(\.title), ["第2页书"])
        let captured = try XCTUnwrap(BookshelfPostMockURLProtocol.lastBodyData)
        let bodyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: captured) as? [String: Any])
        XCTAssertEqual(bodyJSON["page"] as? String, "2")
        XCTAssertEqual(bodyJSON["book_ids"] as? [String], ["7123", "7456"])
        XCTAssertEqual(BookshelfPostMockURLProtocol.lastMethod, "POST")
        XCTAssertTrue(BookshelfPostMockURLProtocol.lastContentType?.lowercased().contains("application/json") == true)

        // 3. `mergeUniqueBooks` deduplicates both within-page and cross-page items and signals exhaustion (`addedCount == 0`)
        func makeBook(_ id: String) -> SearchBookResult {
            SearchBookResult(
                id: id, title: "Book \(id)", author: "A", intro: "", coverURL: nil,
                bookURL: "https://example.com/\(id)", tocURL: "https://example.com/\(id)",
                latestChapter: nil, sourceName: "大灰狼", sourceIdentifier: "https://v5.langge.uk",
                sourceType: .legadoSource
            )
        }
        let page1 = await MainActor.run {
            DiscoverView.mergeUniqueBooks(existing: [], incoming: [makeBook("1"), makeBook("2"), makeBook("1")])
        }
        XCTAssertEqual(page1.merged.map(\.id), ["1", "2"])
        XCTAssertEqual(page1.addedCount, 2)

        let page2 = await MainActor.run {
            DiscoverView.mergeUniqueBooks(existing: page1.merged, incoming: [makeBook("2"), makeBook("3"), makeBook("3")])
        }
        XCTAssertEqual(page2.merged.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(page2.addedCount, 1)

        let page3Exhausted = await MainActor.run {
            DiscoverView.mergeUniqueBooks(existing: page2.merged, incoming: [makeBook("1"), makeBook("3")])
        }
        XCTAssertEqual(page3Exhausted.merged.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(page3Exhausted.addedCount, 0)
    }

    // MARK: - Batch 4 Audit Regression Tests (C5, C6, C7, I9, I10)

    func testPreTimeoutCancelledWedgedWorkersRetireSlotAndDrainRequestLifetime() async throws {
        let workerCount = LegadoExecutor.workerLimit
        let enteredCount = OSAllocatedUnfairLock(initialState: 0)
        let releaseGate = DispatchSemaphore(value: 0)
        defer {
            for _ in 0..<workerCount {
                releaseGate.signal()
            }
        }

        let drained = OSAllocatedUnfairLock(initialState: false)
        let lifetime = ProviderRequestLifetime {
            drained.withLock { $0 = true }
        }

        let tasks: [Task<String, Error>] = (0..<workerCount).map { _ in
            Task.detached {
                try await ProviderRequestLifetime.$current.withValue(lifetime) {
                    try await LegadoExecutor.run(timeout: 0.75) {
                        enteredCount.withLock { $0 += 1 }
                        _ = releaseGate.wait(timeout: .now() + 5.0)
                        return "wedged"
                    }
                }
            }
        }

        let enterDeadline = Date().addingTimeInterval(2.0)
        while enteredCount.withLock({ $0 }) < workerCount, Date() < enterDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(enteredCount.withLock { $0 }, workerCount)

        // Release outer operation count; the 4 active worker leases must keep `lifetime` alive until watchdog retirement.
        lifetime.finish()
        XCTAssertFalse(drained.withLock { $0 })

        // Cancel every caller task BEFORE the 0.75s watchdog fires.
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            do {
                _ = try await task.value
                XCTFail("Cancelled task unexpectedly succeeded")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }

        let drainDeadline = Date().addingTimeInterval(2.5)
        while !drained.withLock({ $0 }), Date() < drainDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertTrue(drained.withLock { $0 }, "Watchdog must release ProviderRequestLifetime lease even after pre-timeout caller cancellation")

        // Even while the 4 retired threads remain blocked on `releaseGate`, fresh tasks must succeed immediately on replacement workers.
        let freshOut = try await LegadoExecutor.run(timeout: 1.0) { "recovered-worker" }
        XCTAssertEqual(freshOut, "recovered-worker")
    }

    func testJMMangaUnscramblerRejectsOversizedPixelDimensionsAndGuardsMangaSSRF() async throws {
        XCTAssertFalse(JMMangaImageUnscrambler.isWithinPixelBounds(width: 8_193, height: 100))
        XCTAssertFalse(JMMangaImageUnscrambler.isWithinPixelBounds(width: 100, height: 24_577))
        XCTAssertFalse(JMMangaImageUnscrambler.isWithinPixelBounds(width: 8_000, height: 5_001))
        XCTAssertTrue(JMMangaImageUnscrambler.isWithinPixelBounds(width: 8_000, height: 5_000))

        // 8000 x 5001 = 40,008,000 pixels (> 40 MP cap), backed by a compact 5 MB 1-bit grayscale buffer.
        let rowBytes = 1_000
        let height = 5_001
        let monoData = Data(count: rowBytes * height)
        let provider = try XCTUnwrap(CGDataProvider(data: monoData as CFData))
        let oversizedCG = try XCTUnwrap(CGImage(
            width: 8_000,
            height: height,
            bitsPerComponent: 1,
            bitsPerPixel: 1,
            bytesPerRow: rowBytes,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        XCTAssertNil(JMMangaImageUnscrambler.unscramble(oversizedCG, stripCount: 10))

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let validImg = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 200), format: fmt).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 200))
        }
        let validCG = try XCTUnwrap(validImg.cgImage)
        XCTAssertNotNil(JMMangaImageUnscrambler.unscramble(validCG, stripCount: 10))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MangaSSRF-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let mangaCache = MangaImageCache(directory: tempDir)
        let loopbackItem = LegadoProvider.ResolvedMangaImage(
            index: 0,
            url: URL(string: "http://127.0.0.1/media/photos/300000/00001.jpg")!,
            headers: [:],
            sourceURL: "https://www.cdnhjk.net"
        )
        do {
            _ = try await mangaCache.fetchImage(loopbackItem)
            XCTFail("Expected MangaImageCache to block loopback URL")
        } catch {}
    }

    func testLegadoSymmetricCryptoByteKeysAndAESGCMCTRRoundTrips() async throws {
        let script = #"""
        var keyArr = [0, 129, 254, 255, 17, 34, 51, 68, 85, 102, 119, 136, 153, 170, 187, 204];
        var iv16 = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 250, 251, 252, 253];
        var nonce12 = [11, 22, 33, 44, 55, 66, 77, 88, 99, 110, 121, 132];
        var keyU8 = new Uint8Array(keyArr);
        var ivU8 = new Uint8Array(iv16);
        var nonceU8 = new Uint8Array(nonce12);

        // 1. Byte-array & Uint8Array Key/IV in CBC mode (contains non-UTF-8 bytes 0x81, 0xFE, 0xFF and NUL 0x00)
        var cbcEnc = java.createSymmetricCrypto('AES/CBC/PKCS5Padding', keyArr, iv16).encryptBase64('观页-字节密钥CBC');
        var cbcDec = java.aesBase64DecodeToString(cbcEnc, keyU8, 'AES/CBC/PKCS5Padding', ivU8);

        // 2. AES/GCM/NoPadding encrypt + decrypt across java.* and Packages.javax.crypto.Cipher
        var gcmPlain = '观页-AES-GCM认证加密';
        var gcmB64 = java.aesEncodeToBase64String(gcmPlain, keyU8, 'AES/GCM/NoPadding', nonceU8);
        var Cipher = Packages.javax.crypto.Cipher;
        var SecretKeySpec = Packages.javax.crypto.spec.SecretKeySpec;
        var GCMParameterSpec = Packages.javax.crypto.spec.GCMParameterSpec;
        var IvParameterSpec = Packages.javax.crypto.spec.IvParameterSpec;

        var gcmDecCipher = Cipher.getInstance('AES/GCM/NoPadding');
        gcmDecCipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(keyU8, 'AES'), new GCMParameterSpec(128, nonceU8));
        var gcmOpenedBytes = gcmDecCipher.doFinal(java.base64DecodeToByteArray(gcmB64));
        var gcmOpenedStr = String(Packages.java.lang.String(gcmOpenedBytes));

        var gcmEncCipher = Cipher.getInstance('AES/GCM/NoPadding');
        gcmEncCipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(keyArr, 'AES'), new GCMParameterSpec(128, nonce12));
        var plainBytes = java.strToBytes(gcmPlain, 'UTF-8');
        var sealedBytes = gcmEncCipher.doFinal(plainBytes);
        var tagDelta = sealedBytes.length - plainBytes.length;
        var gcmDec2 = java.createSymmetricCrypto('AES/GCM/NoPadding', keyU8, nonceU8).decryptStr(sealedBytes);

        var tamperRejected = false;
        try {
          var tampered = sealedBytes.slice();
          tampered[tampered.length - 1] ^= 1;
          var badCipher = Cipher.getInstance('AES/GCM/NoPadding');
          badCipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(keyArr, 'AES'), new GCMParameterSpec(128, nonce12));
          badCipher.doFinal(tampered);
        } catch (e) {
          tamperRejected = true;
        }

        // 3. AES/CTR/NoPadding stream mode (non-block-aligned length must not add PKCS7 padding)
        var ctrPlain = '观页-CTR流加密-19B';
        var ctrPlainBytes = java.strToBytes(ctrPlain, 'UTF-8');
        var ctrEncCipher = Cipher.getInstance('AES/CTR/NoPadding');
        ctrEncCipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(keyU8, 'AES'), new IvParameterSpec(ivU8));
        var ctrCipherBytes = ctrEncCipher.doFinal(ctrPlainBytes);
        var ctrSameLen = (ctrCipherBytes.length === ctrPlainBytes.length);
        var ctrDec = java.createSymmetricCrypto('AES/CTR/NoPadding', keyArr, iv16).decryptStr(ctrCipherBytes);

        [cbcDec, gcmOpenedStr, tagDelta, gcmDec2, tamperRejected, ctrSameLen, ctrDec].join('|');
        """#

        let output = try await LegadoJSSandbox.evaluateAsync(
            script: script,
            result: "",
            config: LegadoJSContextConfig(baseUrl: "https://crypto-batch4.test", executionTimeout: 5)
        )
        XCTAssertEqual(
            output,
            "观页-字节密钥CBC|观页-AES-GCM认证加密|16|观页-AES-GCM认证加密|true|true|观页-CTR流加密-19B"
        )
    }

    func testRuntimeStorePurgesRuntimeVarsMigratesLegacyKeysAndEnforcesQuotas() throws {
        let suite = "Batch4RuntimeStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults, useKeychainForCookies: false)

        let sourceA = "https://source-a.batch4.test"
        let sourceB = "https://source-b.batch4.test"

        // 1. Seed a legacy `legado.runtimeVar.<hash(source + "::" + key)>` entry and verify transparent read + migration
        let legacyDigest = SHA256.hash(data: Data((sourceA + "::legacyToken").utf8))
            .prefix(12)
            .map { String(format: "%02x", $0) }
            .joined()
        let legacyStorageKey = "legado.runtimeVar." + legacyDigest
        defaults.set("migrated_v1", forKey: legacyStorageKey)

        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "legacyToken"), "migrated_v1")
        XCTAssertNil(defaults.string(forKey: legacyStorageKey), "Legacy ungrouped runtimeVar key must be removed on migration")

        // 2. `purgeAllData(forSourceKey:)` removes all runtimeVar entries of `sourceA` without touching `sourceB`
        store.putSourceRuntimeVar(sourceKey: sourceA, key: "deviceFlag", value: "ios")
        store.putSourceRuntimeVar(sourceKey: sourceB, key: "deviceFlag", value: "keep_b")
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "deviceFlag"), "ios")

        store.purgeAllData(forSourceKey: sourceA)
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "legacyToken"), "")
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "deviceFlag"), "")
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceB, key: "deviceFlag"), "keep_b")

        // 3. Enforce 64 KB single-variable cap and 256 KB total per-source / per-book cap
        let overSingle = String(repeating: "a", count: 65 * 1024)
        store.putSourceRuntimeVar(sourceKey: sourceA, key: "tooBig", value: overSingle)
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "tooBig"), "")

        store.putSourceVariableKey("tooBig", value: overSingle, sourceKey: sourceA)
        XCTAssertEqual(store.getSourceVariableKey("tooBig", sourceKey: sourceA), "")

        let bookKey = "https://book.batch4.test/1"
        store.setBookVariable(overSingle, bookKey: bookKey, key: "tooBig")
        XCTAssertEqual(store.getBookVariable(bookKey: bookKey, key: "tooBig"), "")

        let chunk60K = String(repeating: "b", count: 60 * 1024)
        for idx in 0..<4 {
            store.putSourceRuntimeVar(sourceKey: sourceA, key: "k\(idx)", value: chunk60K)
        }
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "k3"), chunk60K)
        // 5th 60 KB chunk would push sourceA to 300 KB (> 256 KB cap) and must be rejected safely
        store.putSourceRuntimeVar(sourceKey: sourceA, key: "k4", value: chunk60K)
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "k4"), "")
        XCTAssertEqual(store.getSourceRuntimeVar(sourceKey: sourceA, key: "k0"), chunk60K)
    }

    @MainActor
    func testSSRFBlocks6to4AndIPv4CompatibleIPv6AndHardensTTSWebViewAndMediaCaches() async throws {
        let blockedURLs = [
            "http://[2002:7f00:0001::1]/secret",
            "http://[2002:0a00:0001::1]/secret",
            "http://[2002:c0a8:0101::1]/secret",
            "http://[2002:a9fe:a9fe::1]/latest/meta-data",
            "http://[::127.0.0.1]/secret",
            "http://[::10.0.0.1]/secret",
            "http://[::192.168.1.1]/secret",
            "http://[::169.254.169.254]/latest/meta-data"
        ]
        for raw in blockedURLs {
            let url = try XCTUnwrap(URL(string: raw), "Failed to parse \(raw)")
            XCTAssertFalse(WebArticleImporter.isSafePublicURL(url), "Should block \(raw)")
            XCTAssertFalse(
                WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: "https://public.source.test"),
                "Public book source must not reach \(raw)"
            )
        }

        let public6to4 = try XCTUnwrap(URL(string: "https://[2002:0808:0808::1]/feed"))
        XCTAssertTrue(WebArticleImporter.isSafePublicURL(public6to4))

        // LegadoWebViewSheet navigation policy helper blocks loopback/IPv6-mapped/file URLs
        let browserReq = LegadoBrowserRequest(
            id: UUID(),
            url: "https://public.source.test/login",
            title: "登录",
            htmlContent: nil,
            sourceKey: "https://public.source.test"
        )
        XCTAssertTrue(browserReq.isAllowedNavigationURL(URL(string: "https://cdn.public.test/auth")!))
        XCTAssertFalse(browserReq.isAllowedNavigationURL(URL(string: "http://127.0.0.1:8080/admin")!))
        XCTAssertFalse(browserReq.isAllowedNavigationURL(URL(string: "http://[2002:7f00:0001::1]/")!))
        XCTAssertFalse(browserReq.isAllowedNavigationURL(URL(string: "file:///etc/passwd")!))

        // Custom HTTP TTS / QingYue 2nd-hop audio URL decoder blocks `file://` and loopback
        let ephemeralSession = URLSession(configuration: .ephemeral)
        defer { ephemeralSession.invalidateAndCancel() }
        for payload in [
            #"{"audio_url":"file:///etc/passwd"}"#,
            #"{"audio_url":"http://127.0.0.1:9000/internal.mp3"}"#,
            #"{"audio_url":"http://[2002:7f00:0001::1]/internal.mp3"}"#
        ] {
            do {
                _ = try await TTSRemoteSynthesizer.decodeCustomAudioResponse(
                    data: Data(payload.utf8),
                    contentType: "application/json",
                    mode: .auto,
                    jsonFieldPath: "",
                    session: ephemeralSession,
                    sourceBaseURL: nil
                )
                XCTFail("Expected 2nd-hop TTS SSRF guard to reject \(payload)")
            } catch {}
        }

        // Subscription store, CoverImageCache, and default AudioEpisodeCache reject SSRF targets
        let subSuite = "Batch4Subs.\(UUID().uuidString)"
        let subDefaults = try XCTUnwrap(UserDefaults(suiteName: subSuite))
        defer { subDefaults.removePersistentDomain(forName: subSuite) }
        let subStore = BookSourceSubscriptionStore(defaults: subDefaults)
        XCTAssertNil(subStore.addSubscription(name: "Local", urlString: "http://127.0.0.1/sources.json"))
        XCTAssertNil(subStore.addSubscription(name: "6to4", urlString: "http://[2002:7f00:0001::1]/sources.json"))
        XCTAssertNil(CoverImageCache.parseCoverRequest("http://127.0.0.1/cover.jpg", fallbackReferer: "https://public.source.test"))

        let audioDir = FileManager.default.temporaryDirectory.appendingPathComponent("Batch4Audio-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: audioDir) }
        let prodAudioCache = AudioEpisodeCache(directory: audioDir)
        do {
            _ = try await prodAudioCache.downloadEpisode(
                bookID: UUID(),
                chapterIndex: 0,
                stream: LegadoProvider.ResolvedAudioStream(url: URL(string: "http://127.0.0.1/ep.mp3")!, headers: [:]),
                sourceBaseURL: "https://public.source.test"
            )
            XCTFail("Default AudioEpisodeCache must reject loopback stream")
        } catch {}

        // VideoOfflineCacheService blocks SSRF URLs and prunes oldest cached episodes to `maxTotalBytes`
        let videoDir = FileManager.default.temporaryDirectory.appendingPathComponent("Batch4Video-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: videoDir) }
        let videoCfg = URLSessionConfiguration.ephemeral
        videoCfg.protocolClasses = [Batch4VideoMockURLProtocol.self]
        let videoSession = URLSession(configuration: videoCfg)
        defer { videoSession.invalidateAndCancel() }

        let videoCache = VideoOfflineCacheService(rootDirectory: videoDir, maxTotalBytes: 9_000, session: videoSession)
        let bookID = UUID()
        for badVideo in ["http://127.0.0.1/ep.mp4", "http://[::127.0.0.1]/ep.mp4", "file:///tmp/ep.mp4"] {
            do {
                _ = try await videoCache.cacheEpisode(
                    bookID: bookID,
                    episodeIndex: 0,
                    episodeTitle: "Bad",
                    stream: LegadoProvider.ResolvedVideoStream(url: URL(string: badVideo)!, headers: [:], rawSpec: badVideo)
                )
                XCTFail("VideoOfflineCacheService should reject \(badVideo)")
            } catch let err as VideoOfflineCacheService.CacheError {
                XCTAssertEqual(err, .unsafeURL)
            }
        }

        for idx in 0..<3 {
            let url = URL(string: "https://cdn.video-batch4.test/ep\(idx).mp4")!
            _ = try await videoCache.cacheEpisode(
                bookID: bookID,
                episodeIndex: idx,
                episodeTitle: "第\(idx + 1)集",
                stream: LegadoProvider.ResolvedVideoStream(url: url, headers: [:], rawSpec: url.absoluteString)
            )
            try await Task.sleep(for: .milliseconds(15))
        }
        // Each mock MP4 is 4,096 bytes; cap is 9,000 bytes -> oldest episode 0 must be evicted, keeping 1 and 2 (8,192 bytes).
        XCTAssertNil(videoCache.cachedFileURL(bookID: bookID, episodeIndex: 0))
        XCTAssertNotNil(videoCache.cachedFileURL(bookID: bookID, episodeIndex: 1))
        XCTAssertNotNil(videoCache.cachedFileURL(bookID: bookID, episodeIndex: 2))
        XCTAssertLessThanOrEqual(videoCache.totalCachedBytesAllBooks, 9_000)
    }
}

private final class BookshelfPostMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _lastBodyData: Data?
    private nonisolated(unsafe) static var _lastMethod: String?
    private nonisolated(unsafe) static var _lastContentType: String?

    static var lastBodyData: Data? { lock.withLock { _lastBodyData } }
    static var lastMethod: String? { lock.withLock { _lastMethod } }
    static var lastContentType: String? { lock.withLock { _lastContentType } }

    static func reset() {
        lock.withLock {
            _lastBodyData = nil
            _lastMethod = nil
            _lastContentType = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "bookshelf.dhl.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var bodyData = request.httpBody
        if bodyData == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var collected = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                collected.append(buf, count: n)
            }
            bodyData = collected
        }
        Self.lock.withLock {
            Self._lastBodyData = bodyData
            Self._lastMethod = request.httpMethod
            Self._lastContentType = request.value(forHTTPHeaderField: "Content-Type")
        }
        let payload = #"{"data":[{"book_id":"b2","book_name":"第2页书","author":"作者"}]}"#
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class JMMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var authByHost: [String: String] = [:]

    private static func md5Hex(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func reset() {
        lock.withLock { authByHost.removeAll() }
    }

    static func lastAuthHeader(forHost host: String) -> String? {
        lock.withLock { authByHost[host] }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return host == "www.cdnhjk.net" || host == "tos.jm.test" || host == "cdn.jm.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        if let auth = request.value(forHTTPHeaderField: "Authorization") {
            Self.lock.withLock { Self.authByHost[host] = auth }
        }

        if host == "www.cdnhjk.net", url.path == "/login" {
            let key = Self.md5Hex("1700000000185Hcomic3PAPP7R")
            let plain = #"{"uid":"u42","username":"caohuanmm","s":"avs_session_789"}"#
            let cipher = LegadoJSSandbox.symmetricCryptBase64(input: plain, key: key, iv: "", transformation: "AES/ECB/PKCS5Padding", decrypt: false)
            let body = #"{"code":200,"data":"\#(cipher)"}"#
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        if host == "tos.jm.test" {
            let key = Self.md5Hex("diosfjckwpqpdfjkvnqQjsik")
            let plain = #"{"Server":["www.cdnhjk.net","www.cdnutc.cc"]}"#
            let cipher = LegadoJSSandbox.symmetricCryptBase64(input: plain, key: key, iv: "", transformation: "AES/ECB/PKCS5Padding", decrypt: false)
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/plain"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(cipher.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        if host == "cdn.jm.test" {
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                "Content-Type": "image/jpeg",
                "Content-Length": "4096"
            ])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class MowanMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var headersByPath: [String: [String: String]] = [:]
    private nonisolated(unsafe) static var countsByPath: [String: Int] = [:]

    static func reset() {
        lock.withLock {
            headersByPath.removeAll()
            countsByPath.removeAll()
        }
    }

    static func requestCount(forPath path: String) -> Int {
        lock.withLock { countsByPath[path] ?? 0 }
    }

    static func lastHeaders(forPathPrefix prefix: String) -> [String: String] {
        lock.withLock {
            headersByPath.first(where: { $0.key.hasPrefix(prefix) })?.value ?? [:]
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "www.mowan.lol"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.path
        var lowerHeaders: [String: String] = [:]
        for (k, v) in request.allHTTPHeaderFields ?? [:] {
            lowerHeaders[k.lowercased()] = v
        }
        Self.lock.withLock {
            Self.headersByPath[path] = lowerHeaders
            Self.countsByPath[path, default: 0] += 1
        }

        let body: String
        switch path {
        case "/api/discover/tabs":
            body = #"""
            {"code":0,"data":{"sources":[
              {"name":"番茄小说","source":"fanqie","tabs":[{"section":true,"title":"榜单"},{"key":"hot","title":"热门榜"}]},
              {"name":"星星短剧","source":"xingxing","tabs":[{"key":"drama_hot","title":"热播短剧"}]}
            ]}}
            """#
        case "/api/discover/content", "/api/search":
            body = #"""
            {"code":0,"data":{"items":[
              {"id":"b100","source":"fanqie","name":"玄鉴仙族","author":"季越人","cover":"https://img.mowan.lol/c.jpg","description":"修仙家族","category":"仙侠","status":"连载"}
            ]}}
            """#
        case "/api/book/detail":
            body = #"""
            {"code":0,"data":{"id":"b100","source":"fanqie","type":"novel","name":"玄鉴仙族","author":"季越人","description":"修仙家族","category":"仙侠","status":"连载"}}
            """#
        case "/api/book/chapters":
            body = #"""
            {"code":0,"data":{"chapters":[
              {"id":"c1","source":"fanqie","name":"第一章 初入仙途"},
              {"id":"c2","source":"fanqie","name":"第二章 踏浪而行"}
            ]}}
            """#
        case "/api/chapter/content":
            body = #"""
            {"code":0,"data":{
              "paragraphs":[
                {"text":"第一段正文内容","comment_count":12,"comment_url":"/comment/para/p1"},
                {"text":"第二段无评内容","comment_count":0,"comment_url":""}
              ],
              "comment":{
                "enabled":true,
                "bubble":{"svg":"<svg><text>$num</text></svg>"},
                "chapter_enabled":true,
                "chapter_card":{"url":"/comment/chapter/c1","svg":"<svg><text>本章说</text><text>88条评论</text></svg>"}
              }
            }}
            """#
        default:
            body = #"{"code":404,"message":"not found"}"#
        }

        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class Batch4VideoMockURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "cdn.video-batch4.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let payload = Data(repeating: 0x42, count: 4_096)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "video/mp4",
            "Content-Length": "\(payload.count)"
        ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
