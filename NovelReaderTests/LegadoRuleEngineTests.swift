import Foundation
import CryptoKit
import XCTest
@testable import NovelReader

final class LegadoRuleEngineTests: XCTestCase {
    private var isolatedDefaults: UserDefaults!
    private var isolatedStore: LegadoRuntimeStore!

    override func setUpWithError() throws {
        let suite = "LegadoTests.\(UUID().uuidString)"
        isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        isolatedStore = LegadoRuntimeStore(defaults: isolatedDefaults)
    }

    func testLenientBookSourceDecodingSingleAndArray() throws {
        let dirtyJSON = """
        {
          "bookSourceUrl": "https://demo.example.com",
          "bookSourceName": "示例文学源",
          "bookSourceGroup": "测试",
          "bookSourceType": "0",
          "enabled": 1,
          "jsLib": "function hello(){ return 'ok'; }",
          "loginUi": "[{\\"name\\":\\"邮箱\\",\\"type\\":\\"text\\"},{\\"name\\":\\"登录\\",\\"type\\":\\"button\\",\\"action\\":\\"doLogin()\\"}]",
          "searchUrl": "/search?q={{key}}",
          "ruleSearch": {
            "bookList": ".book-item",
            "name": "h3 a@text",
            "bookUrl": "h3 a@href"
          }
        }
        """
        let sources = try LegadoBookSource.decodeSources(from: Data(dirtyJSON.utf8))
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].bookSourceName, "示例文学源")
        XCTAssertEqual(sources[0].bookSourceType, 0)
        XCTAssertTrue(sources[0].enabled)
        XCTAssertEqual(sources[0].parsedLoginUI.count, 2)
        XCTAssertEqual(sources[0].parsedLoginUI[1].action, "doLogin()")

        let arrayJSON = "[\(dirtyJSON), {\"invalid\": true}]"
        let arraySources = try LegadoBookSource.decodeSources(from: Data(arrayJSON.utf8))
        XCTAssertEqual(arraySources.count, 1)
    }

    func testCSSLegadoShorthandAndRegex() throws {
        let html = """
        <div class="result-list">
          <div class="item">
            <a href="/book/100">书名A【精校】</a>
            <span class="author">作者：林渊</span>
          </div>
          <div class="item">
            <a href="/book/200">书名B</a>
            <span class="author">作者：沈墨</span>
          </div>
        </div>
        """
        let engine = LegadoRuleEngine(baseUrl: "https://books.example.com/search")
        let items = try engine.evaluateList(rule: "class.result-list@class.item", in: html)
        XCTAssertEqual(items.count, 2)

        let cleanTitle = try engine.evaluateString(rule: "tag.a.0@text##【.*?】##", in: items[0])
        XCTAssertEqual(cleanTitle, "书名A")

        let author = try engine.evaluateString(rule: "class.author@text##作者：##", in: items[0])
        XCTAssertEqual(author, "林渊")

        let resolvedURL = try engine.evaluateString(rule: "tag.a.0@href", in: items[0], isURL: true)
        XCTAssertEqual(resolvedURL, "https://books.example.com/book/100")

        let skipped = try engine.evaluateList(rule: "class.item!0", in: html)
        XCTAssertEqual(skipped.count, 1)
        let secondTitle = try engine.evaluateString(rule: "a@text", in: skipped[0])
        XCTAssertEqual(secondTitle, "书名B")
    }

    func testRegexSuffixDistinguishesCharacterClassesEscapesAndGroups() throws {
        let engine = LegadoRuleEngine(baseUrl: "https://safe.test")
        let cases: [(pattern: String, input: String, replacement: String, expected: String)] = [
            (#"[(]"#, "a(b", "X", "aXb"),
            (#"[)]"#, "a)b", "X", "aXb"),
            (#"[{}()]"#, "a(b{c", "X", "aXbXc"),
            (#"[\[(]"#, "a[b(c", "X", "aXbXc"),
            (#"\("#, "a(b", "X", "aXb"),
            (#"\[(a)\]"#, "[a]", "<$1>", "<a>"),
            (#"(a##b)"#, "a##b", "X", "X"),
            (#"[##]+"#, "a##b", "X", "aXb"),
            (#"[(]"#, "a(b", #"x(&&||##'")"#, #"ax(&&||##'")b"#)
        ]
        for item in cases {
            let input = String(decoding: try JSONSerialization.data(withJSONObject: ["title": item.input]), as: UTF8.self)
            XCTAssertEqual(try engine.evaluateString(rule: "$.title##\(item.pattern)##\(item.replacement)", in: input), item.expected, item.pattern)
        }
    }

    func testXPathRuleExtraction() throws {
        let html = """
        <div id="content">
          <p>第一段文字。</p>
          <p>第二段文字。</p>
        </div>
        <a class="next-page" href="/chapter/2.html">下一章</a>
        """
        let engine = LegadoRuleEngine(baseUrl: "https://books.example.com/chapter/1.html")
        let text = try engine.evaluateString(rule: "//div[@id='content']/p/text()", in: html)
        XCTAssertTrue(text.contains("第一段文字"))
        XCTAssertTrue(text.contains("第二段文字"))

        let nextURL = try engine.evaluateString(rule: "//a[@class='next-page']/@href", in: html, isURL: true)
        XCTAssertEqual(nextURL, "https://books.example.com/chapter/2.html")
    }

    func testJSONPathAndCombinators() throws {
        let json = """
        {
          "code": 200,
          "data": {
            "books": [
              {"title": "苍穹微光", "author": "南风", "id": 101},
              {"title": "山海旧梦", "author": "北辰", "id": 202}
            ]
          }
        }
        """
        let engine = LegadoRuleEngine(baseUrl: "https://api.example.com")
        let list = try engine.evaluateList(rule: "$.data.books[*]", in: json)
        XCTAssertEqual(list.count, 2)

        let title = try engine.evaluateString(rule: "$.missing || $.title", in: list[0])
        XCTAssertEqual(title, "苍穹微光")

        let combined = try engine.evaluateString(rule: "$.title && $.author", in: list[1])
        XCTAssertEqual(combined, "山海旧梦\n北辰")
    }

    func testSandboxedJavaScriptRuleExecution() throws {
        let html = "<div class='secret'>5rWL6K+V5q2j5paH</div>"
        let engine = LegadoRuleEngine(baseUrl: "https://books.example.com")
        let decoded = try engine.evaluateString(
            rule: "class.secret@text@js:java.base64Decode(result)",
            in: html
        )
        XCTAssertEqual(decoded, "测试正文")

        let jsURL = try engine.evaluateString(
            rule: "<js>baseUrl + '/read/' + key</js>",
            in: "",
            isURL: true
        )
        XCTAssertEqual(jsURL, "https://books.example.com/read/")
    }

    func testAdvancedJSRuntimeJsLibDataURLSuffixChainingAndShims() async throws {
        let source = LegadoBookSource(
            bookSourceUrl: "demo-aggregator-5.0",
            bookSourceName: "聚合测试源",
            enabledCookieJar: true,
            jsLib: """
            function getServer() {
                return source.getVariable() || 'https://api.demo.local';
            }
            function detectEnv() {
                try { java.deviceID(); return '苹果'; } catch (e) {}
                return 'unknown';
            }
            """,
            loginUrl: """
            function saveServer() {
                source.setVariable(result['服务器']);
                cookie.setCookie(result['服务器'], 'qttoken=abc123; path=/');
                let enc = Packages.android.util.Base64.encodeToString(
                    java.createSymmetricCrypto('AES', java.androidId()).encrypt('secret-payload'), 2
                );
                cache.put('token_enc', enc);
                return 'saved:' + detectEnv();
            }
            """,
            loginUi: """
            [{"name":"服务器","type":"text"},{"name":"保存","type":"button","action":"saveServer()"}]
            """
        )

        let provider = LegadoProvider(source: source, store: isolatedStore)
        let actionOutput = try await provider.executeLoginAction(
            action: "saveServer()",
            formValues: ["服务器": "https://node1.demo.local"]
        )
        XCTAssertEqual(actionOutput, "saved:苹果")
        XCTAssertEqual(isolatedStore.getSourceVariable(sourceKey: "demo-aggregator-5.0"), "https://node1.demo.local")
        XCTAssertEqual(
            isolatedStore.getCookieValue(
                for: "https://node1.demo.local", key: "qttoken", sourceKey: source.bookSourceUrl
            ),
            "abc123"
        )
        XCTAssertFalse(isolatedStore.getDiskCache(key: "\(source.bookSourceUrl)::token_enc").isEmpty)

        // Verify `data:;base64,...,{"type":"qingtian"}` -> hex -> `java.hexDecodeToString(result)` -> suffix `$.content`
        let payloadJSON = #"{"book_id":"42","title":"第一章"}"#
        let b64 = Data(payloadJSON.utf8).base64EncodedString()
        let dataURLSpec = "data:;base64,\(b64),{\"type\":\"qingtian\"}"

        let resp = try await LegadoNetwork.fetch(urlSpec: dataURLSpec, baseUrl: source.bookSourceUrl, store: isolatedStore, sourceKey: source.bookSourceUrl, enabledCookieJar: source.enabledCookieJar)
        XCTAssertEqual(resp.statusCode, 200)

        let varBag = LegadoVarBag()
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(
            source: source,
            baseUrl: resp.finalURL,
            varBag: varBag,
            store: isolatedStore
        ))

        let contentRule = """
        <js>
        function helper() { return 'ok'; }
        let res = JSON.parse(java.hexDecodeToString(result));
        java.put('last_book_id', res.book_id);
        let out = JSON.stringify({ content: getServer() + '|' + res.title + '|' + helper() });
        out;
        </js>$.content
        """
        let extracted = try await engine.evaluateStringAsync(rule: contentRule, in: resp.body)
        XCTAssertEqual(extracted, "https://node1.demo.local|第一章|ok")
        XCTAssertEqual(varBag.get("last_book_id"), "42")

        // Verify JSON object passthrough (`result.book_id`)
        let bookUrlRule = """
        <js>
        let q = java.base64Encode(JSON.stringify({ id: result.book_id }));
        `data:;base64,${q},{"type":"qingtian"}`
        </js>
        """
        let generatedURL = try await engine.evaluateStringAsync(
            rule: bookUrlRule,
            in: payloadJSON,
            isURL: true,
            parseJSResultAsJSON: true
        )
        XCTAssertTrue(generatedURL.hasPrefix("data:;base64,"))
    }

    func testSanitizeChapterProseStripsCommentAndSvgMarkup() {
        let raw = """
        <div rs-native>第一段正文内容。<comment count="12" onPress="java.showReadingBrowser('x','段评')"></div>
        <div rs-native>第二段正文内容。<img src="data:image/svg+xml;base64,PHN2Zz4="></div>
        """
        let clean = LegadoProvider.sanitizeChapterProse(raw)
        XCTAssertTrue(clean.contains("第一段正文内容。"))
        XCTAssertTrue(clean.contains("第二段正文内容。"))
        XCTAssertFalse(clean.contains("<div"))
        XCTAssertFalse(clean.contains("svg+xml"))
    }

    func testExploreUrlParsingStaticJSONAndJS() async throws {
        let textKinds = LegadoProvider.parseExploreKinds(from: "男频热榜::/rank/male&&女频热榜::/rank/female\n分组标题::")
        XCTAssertEqual(textKinds.count, 3)
        XCTAssertEqual(textKinds[0].title, "男频热榜")
        XCTAssertEqual(textKinds[0].url, "/rank/male")
        XCTAssertTrue(textKinds[2].isHeader)

        let jsSource = LegadoBookSource(
            bookSourceUrl: "https://explore.demo",
            bookSourceName: "发现测试源",
            exploreUrl: """
            <js>
            JSON.stringify([
              { title: "总榜", url: "https://explore.demo/top?page={{page}}" },
              { title: "完本", url: "" }
            ]);
            </js>
            """
        )
        let kinds = try await LegadoProvider(source: jsSource, store: isolatedStore).fetchExploreKinds()
        XCTAssertEqual(kinds.count, 2)
        XCTAssertEqual(kinds[0].title, "总榜")
        XCTAssertFalse(kinds[0].isHeader)
        XCTAssertTrue(kinds[1].isHeader)
    }

    func testTripleDESCryptoAndJSBridge() throws {
        // Direct 3DES CBC round-trip
        let key24 = "1234567890abcdef12345678"
        let iv8 = "\0\0\0\0\0\0\0\0"
        let encrypted = LegadoJSSandbox.symmetricCryptBase64(
            input: "hello-qidian-sign",
            key: key24,
            iv: iv8,
            transformation: "DESede/CBC/PKCS5Padding",
            decrypt: false
        )
        XCTAssertFalse(encrypted.isEmpty)
        let decrypted = LegadoJSSandbox.symmetricCryptBase64(
            input: encrypted,
            key: key24,
            iv: iv8,
            transformation: "DESede/CBC/PKCS5Padding",
            decrypt: true
        )
        XCTAssertEqual(decrypted, "hello-qidian-sign")

        // Verify both `createSymmetricCrypto('DESede/CBC/PKCS5Padding', ...)` and `tripleDESEncodeBase64Str`
        let config = LegadoJSContextConfig(baseUrl: "https://crypto.demo", store: isolatedStore)
        let jsOut = try LegadoJSSandbox.evaluateSync(
            script: """
            var c = java.createSymmetricCrypto('DESede/CBC/PKCS5Padding', '1234567890abcdef12345678', '\\0\\0\\0\\0\\0\\0\\0\\0');
            var a = c.encryptBase64('hello-qidian-sign');
            var b = java.tripleDESEncodeBase64Str('hello-qidian-sign', '1234567890abcdef12345678', 'CBC', 'PKCS5Padding', '\\0\\0\\0\\0\\0\\0\\0\\0');
            (a === b && a.length > 0 && java.getThemeMode() === '6') ? 'OK:' + a : 'FAIL:' + a + '|' + b;
            """,
            result: "",
            config: config
        )
        XCTAssertTrue(jsOut.hasPrefix("OK:"), "Unexpected 3DES JS output: \(jsOut)")
        XCTAssertEqual(jsOut, "OK:\(encrypted)")
    }

    func testCookiesAreIsolatedPerSourceAndHiddenFromJS() throws {
        let suite = "LegadoCookieTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        store.setCookie("session=sourceA", for: "https://a.example.com", sourceKey: "sourceA")
        store.setCookie("session=sourceB", for: "https://a.example.com", sourceKey: "sourceB")
        XCTAssertEqual(store.getCookie(for: "https://a.example.com", sourceKey: "sourceA"), "session=sourceA")
        XCTAssertEqual(store.getCookie(for: "https://a.example.com", sourceKey: "sourceB"), "session=sourceB")
        XCTAssertNotEqual(
            store.getCookie(for: "https://b.example.com", sourceKey: "sourceA"),
            "session=sourceA"
        )

        let response = HTTPURLResponse(
            url: URL(string: "https://a.example.com")!, statusCode: 200, httpVersion: nil,
            headerFields: ["Set-Cookie": "httponly=secret; HttpOnly; Path=/"]
        )!
        store.captureResponseCookies(from: response, url: URL(string: "https://a.example.com")!, sourceKey: "sourceA")
        XCTAssertTrue(store.getCookie(for: "https://a.example.com", sourceKey: "sourceA").contains("httponly=secret"))
        XCTAssertFalse(store.getCookie(for: "https://a.example.com", sourceKey: "sourceB").contains("httponly"))
        XCTAssertFalse(store.getCookie(for: "https://b.example.com", sourceKey: "sourceA").contains("httponly"))
    }

    func testTimeFormatClampsOutOfRangeTimestamps() throws {
        let config = LegadoJSContextConfig(baseUrl: "https://time.demo", store: isolatedStore)
        let script = """
        [java.timeFormat(1e300), java.timeFormat(-1e300), java.timeFormat(1e18),
         java.timeFormat(Infinity), java.timeFormat(NaN),
         java.timeFormat(1700000000)].join('|');
        """
        let output = try LegadoJSSandbox.evaluateSync(script: script, result: "", config: config)
        let parts = output.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(parts.count, 6)
        // Out-of-range finite values are clamped to time_t's safe bound instead of trapping;
        // the exact rendered year depends on the clamped epoch and platform localtime.
        XCTAssertFalse(parts[0].isEmpty)
        XCTAssertFalse(parts[1].isEmpty)
        XCTAssertTrue(!parts[2].isEmpty)
        XCTAssertEqual(parts[3], "")
        XCTAssertEqual(parts[4], "")
        XCTAssertFalse(parts[5].isEmpty)
    }

    func testJSONPathFilterPredicatesAndJSONPathInsideJS() throws {
        let payload = """
        {
          "Data": {
            "CategoryName": "玄幻",
            "FreshManSimple": { "IsInBlackList": 0 },
            "CardList": [
              {
                "Body": [
                  { "ItemType": 1, "ItemData": { "BookId": 999, "BookName": "广告卡片" } },
                  { "ItemType": 0, "ItemData": { "BookId": 1001, "BookName": "诡秘之主" } }
                ]
              },
              {
                "Body": [
                  { "ItemType": 0, "ItemData": { "BookId": 1002, "BookName": "道诡异仙" } }
                ]
              }
            ]
          }
        }
        """

        let engine = LegadoRuleEngine(baseUrl: "https://filter.demo")
        let filtered = try engine.evaluateList(
            rule: "$.Data.CardList[*].Body[?(@.ItemType==0)]",
            in: payload
        )
        XCTAssertEqual(filtered.count, 2)
        XCTAssertEqual(try engine.evaluateString(rule: "$.ItemData.BookName", in: filtered[0]), "诡秘之主")
        XCTAssertEqual(try engine.evaluateString(rule: "$.ItemData.BookName", in: filtered[1]), "道诡异仙")

        let kindRule = """
        $.Data.CategoryName
        @js:
        let zt = "{{$.Data.FreshManSimple.IsInBlackList}}";
        let tip = zt == 0 ? "限免" : "付费";
        result + '•' + tip
        """
        let kindOut = try engine.evaluateString(rule: kindRule, in: payload)
        XCTAssertEqual(kindOut, "玄幻•限免")
    }

    func testDynamicJSLoginUIAndSelectOptionPersistence() async throws {
        let source = LegadoBookSource(
            bookSourceUrl: "https://loginui-\(UUID().uuidString).demo",
            bookSourceName: "动态登录界面源",
            jsLib: """
            function hqbl(key) {
                const { source } = this;
                try {
                    let cfg = JSON.parse(source.getVariable() || '{}');
                    return cfg[key] || '';
                } catch (e) { return ''; }
            }
            """,
            loginUi: """
            @js:
            let ui = [
                { "name": "评论", "type": "select", "chars": ["已开", "已关"], "action": "hqbl('评论')" },
                { "name": "Token", "type": "password" },
                { "name": "圆角", "type": "text", "default": 20 },
                { "name": "登录", "type": "button", "action": "login()" }
            ];
            JSON.stringify(ui);
            """
        )

        let provider = LegadoProvider(source: source, store: isolatedStore)
        let items = await provider.resolveLoginUI()
        XCTAssertEqual(items.count, 4)
        XCTAssertTrue(items[0].isSelect)
        XCTAssertEqual(items[0].chars, ["已开", "已关"])
        XCTAssertEqual(items[2].defaultValue, "20")

        let initialVal = await provider.resolveLoginUISelectValue(for: items[0])
        XCTAssertEqual(initialVal, "已开")

        _ = try await provider.applyLoginUISelectChange(
            item: items[0],
            selectedValue: "已关",
            formValues: [:]
        )
        let updatedVal = await provider.resolveLoginUISelectValue(for: items[0])
        XCTAssertEqual(updatedVal, "已关")
    }

    func testAESGCMShimS2TLoginHeaderMapGetAndHTMLFragmentHref() throws {
        // 1. Encrypt a payload with CryptoKit AES-256-GCM and verify Rhino Packages.javax.crypto.Cipher decrypts it in JS
        let keyStr = "0123456789abcdef0123456789abcdef" // 32 bytes
        let symKey = SymmetricKey(data: Data(keyStr.utf8))
        let ivData = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
        let nonce = try AES.GCM.Nonce(data: ivData)
        let plain = #"{"ok":true,"title":"测试书籍"}"#
        let sealed = try AES.GCM.seal(Data(plain.utf8), using: symKey, nonce: nonce)

        let payloadJSON = """
        {
          "iv": "\(ivData.base64EncodedString())",
          "data": "\(sealed.ciphertext.base64EncodedString())",
          "tag": "\(sealed.tag.base64EncodedString())"
        }
        """

        let source = LegadoBookSource(
            bookSourceUrl: "https://gcm-\(UUID().uuidString).demo",
            bookSourceName: "GCM与繁简测试"
        )
        let config = LegadoJSContextConfig(source: source, baseUrl: source.bookSourceUrl, store: isolatedStore)
        let decryptedOut = try LegadoJSSandbox.evaluateSync(
            script: """
            var C = Packages.javax.crypto.Cipher;
            var K = Packages.javax.crypto.spec.SecretKeySpec;
            var G = Packages.javax.crypto.spec.GCMParameterSpec;
            var S = Packages.java.lang.String;
            var A = Packages.java.util.Arrays;
            var Sys = Packages.java.lang.System;
            var keyBytes = new S("\(keyStr)").getBytes("UTF-8");
            var ivBytes = java.base64DecodeToByteArray(result.get("iv"));
            var tagBytes = java.base64DecodeToByteArray(result.get("tag"));
            var dataBytes = java.base64DecodeToByteArray(result.get("data"));
            var combined = A.copyOf(dataBytes, dataBytes.length + tagBytes.length);
            Sys.arraycopy(tagBytes, 0, combined, dataBytes.length, tagBytes.length);
            var cipher = C.getInstance("AES/GCM/NoPadding");
            cipher.init(C.DECRYPT_MODE, new K(keyBytes, "AES"), new G(128, ivBytes));
            var text = new S(cipher.doFinal(combined), "UTF-8").toString();
            source.putLoginHeader("Bearer xyz");
            var hdr = source.getLoginHeader();
            var trad = java.s2t("简体中文");
            var simp = java.t2s(trad);
            text + "|" + hdr + "|" + simp + "|" + (String(src).length > 0);
            """,
            result: payloadJSON,
            config: config,
            parseResultAsJSON: true
        )
        XCTAssertEqual(decryptedOut, "\(plain)|Bearer xyz|简体中文|true")

        // 2. Bare `href` attribute on HTML fragment `<a href="...">`
        let engine = LegadoRuleEngine(baseUrl: "https://uxx.demo")
        let href = try engine.evaluateString(
            rule: "href",
            in: #"<a href="/read/987.html">第一章</a>"#,
            isURL: true
        )
        XCTAssertEqual(href, "https://uxx.demo/read/987.html")

        // 3. Audio URL & mode markers for UXX (`?uxt=3`, `{mode:'有声'}`) and Shushan (`"tab":"audio"`, `{discover_mode:'audio'}`)
        XCTAssertTrue(LegadoProvider.isAudioBookURL("https://uxx.demo/show/123.html?uxt=3"))
        XCTAssertFalse(LegadoProvider.isAudioBookURL("https://uxx.demo/show/123.html?uxt=2"))
        let encodedShushanAudio = Data(#"{"tab":"audio","book_id":"42"}"#.utf8).base64EncodedString()
        XCTAssertTrue(LegadoProvider.isAudioBookURL("data:detailsUrl;base64,\(encodedShushanAudio),{\"type\":\"susan\"}"))
        isolatedStore.setSourceVariable(#"{"discover_mode":"audio"}"#, sourceKey: source.bookSourceUrl)
        XCTAssertTrue(LegadoProvider.isSourceInAudioMode(sourceURL: source.bookSourceUrl, store: isolatedStore))
    }
}
