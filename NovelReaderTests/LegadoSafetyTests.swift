import Foundation
import XCTest
@testable import NovelReader

final class LegadoSafetyTests: XCTestCase {
    func testCancelledEvaluationDoesNotRunSideEffects() async throws {
        let bag = LegadoVarBag()
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await LegadoJSSandbox.evaluateAsync(script: "java.put('ran', 'yes'); 'done';", result: "", config: LegadoJSContextConfig(baseUrl: "https://cancel.test", varBag: bag))
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled evaluation ran") } catch is CancellationError {}
        XCTAssertEqual(bag.get("ran"), "")
    }
    func testQuotedJSONPathValuesRemainData() throws {
        let bag = LegadoVarBag()
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(baseUrl: "https://safe.test", varBag: bag))
        for value in ["hello", "; java.put('injected', 'yes'); //", "a\t\n\r\u{2028}\u{2029}\0\"'`\\${java.put('injected','yes')}"] {
            let data = try JSONSerialization.data(withJSONObject: ["title": value])
            let input = String(decoding: data, as: UTF8.self)
            for quote in ["\"", "'", "`", ""] {
                let output = try engine.evaluateString(rule: "<js>let t = \(quote){{$.title}}\(quote); t;</js>", in: input)
                XCTAssertEqual(output, value.trimmingCharacters(in: .whitespacesAndNewlines))
                XCTAssertEqual(bag.get("injected"), "")
            }
        }
    }

    func testJSONPathLiteralTypesAndMixedQuotedText() throws {
        let engine = LegadoRuleEngine(baseUrl: "https://safe.test")
        let input = #"{"n":7,"b":true,"a":[1,2],"o":{"x":3},"s":"7"}"#
        XCTAssertEqual(try engine.evaluateString(rule: "<js>typeof {{$.n}} + ':' + typeof {{$.b}} + ':' + {{$.a}}.length + ':' + {{$.o}}.x + ':' + typeof {{$.s}};</js>", in: input), "number:boolean:2:3:string")
        XCTAssertEqual(try engine.evaluateString(rule: "<js>\"prefix {{$.o}} / {{$.n}} suffix\";</js>", in: input), "prefix {\"x\":3} / 7 suffix")
        for quote in ["\"", "'", "`"] {
            XCTAssertEqual(try engine.evaluateString(rule: "<js>\(quote)x{{$.s}}y\(quote).length;</js>", in: input), "3")
        }
    }

    func testJSONPathInterpolationRecognizesCommentsRegexAndTemplateExpressions() throws {
        let bag = LegadoVarBag()
        let engine = LegadoRuleEngine(config: LegadoJSContextConfig(baseUrl: "https://safe.test", varBag: bag))
        let input = #"{"title":"java","n":7}"#
        XCTAssertEqual(try engine.evaluateString(rule: "<js>// ' ignored\nlet value = {{$.title}}; typeof value + ':' + value;</js>", in: input), "string:java")
        XCTAssertEqual(try engine.evaluateString(rule: "<js>/* \" ignored */ let value = {{$.title}}; typeof value;</js>", in: input), "string")
        XCTAssertEqual(try engine.evaluateString(rule: "<js>let re = /['\"]/; typeof {{$.title}};</js>", in: input), "string")
        XCTAssertEqual(try engine.evaluateString(rule: "<js>`${typeof {{$.title}}}:${{{$.n}} + 1}`;</js>", in: input), "string:8")
        XCTAssertThrowsError(try engine.evaluateString(rule: "<js>/{{$.title}}/;</js>", in: input))
        XCTAssertEqual(bag.get("injected"), "")
    }

    func testNestedPredicatesSelectorsAndRegexEscapesPreserveDelimiters() throws {
        let engine = LegadoRuleEngine(baseUrl: "https://safe.test")
        let json = #"{"items":[{"name":"a||b&&c","ok":true,"n":2},{"name":"other","ok":false,"n":3}],"title":"a'b##"}"#
        XCTAssertEqual(try engine.evaluateString(rule: "$.items[?((@.name=='a||b&&c' && @.ok==true) || @.n==9)].name", in: json), "a||b&&c")
        XCTAssertEqual(try engine.evaluateString(rule: "$.title##'##$1$$$literal&&tail||more##end", in: json), "a$1$$literal&&tail||more##endb##")
        XCTAssertEqual(try engine.evaluateString(rule: #"$.title##[##]+##X"#, in: json), "a'bX")
        let html = #"<a data-name="a||b&&c##d">kept</a>"#
        XCTAssertEqual(try engine.evaluateString(rule: #"a[data-name='a||b&&c##d']@text"#, in: html), "kept")
        XCTAssertEqual(try engine.evaluateList(rule: #"a[data-name='a||b&&c##d']"#, in: html).count, 1)
    }

    func testRuleDelimitersInsidePredicatesAndReplacementRemainLiteral() throws {
        let engine = LegadoRuleEngine(baseUrl: "https://safe.test")
        let input = #"{"items":[{"name":"a||b&&c","ok":true}],"title":"a"}"#
        XCTAssertEqual(try engine.evaluateString(rule: "$.items[?(@.name=='a||b&&c' && @.ok==true)].name", in: input), "a||b&&c")
        XCTAssertEqual(try engine.evaluateString(rule: "$.title##a##x&&y||z##tail", in: input), "x&&y||z##tail")
        XCTAssertEqual(engine.applyRegex(pattern: "(a)", replacement: "$1 $$ $literal", to: "a"), "a $ $literal")
    }

    func testCookieMetadataIsRetainedForNetworkButNotScript() throws {
        let suite = "LegadoSafety.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let url = URL(string: "https://a.example.test/private/login")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "secret=one; HttpOnly; Secure; Path=/private"])!
        store.captureResponseCookies(from: response, url: url, sourceKey: "A")
        // Same-source Legado scripts can read source-scoped HttpOnly login cookies, while Secure/Path/source boundaries hold.
        XCTAssertEqual(store.getCookie(for: url.absoluteString, sourceKey: "A"), "secret=one")
        store.setCookie("visible=two; Secure; Path=/private", for: url.absoluteString, sourceKey: "A")
        XCTAssertEqual(store.getCookie(for: "http://a.example.test/private/x", sourceKey: "A"), "")
        XCTAssertEqual(store.getCookie(for: "https://a.example.test/public", sourceKey: "A"), "")
        XCTAssertEqual(store.getCookie(for: url.absoluteString, sourceKey: "B"), "")
        store.setCookie("visible=deleted; Max-Age=0; Path=/private", for: url.absoluteString, sourceKey: "A")
        XCTAssertEqual(store.getCookie(for: url.absoluteString, sourceKey: "A"), "secret=one")
        // Script setCookie cannot overwrite an existing HttpOnly cookie.
        store.setCookie("secret=overwrite; Path=/private", for: url.absoluteString, sourceKey: "A")
        XCTAssertEqual(store.requestCookieHeader(for: url.absoluteString, sourceKey: "A"), "secret=one")
        // Explicit removeCookie clears matching source cookies (including HttpOnly) so source logout works.
        store.removeCookie(for: url.absoluteString, sourceKey: "A")
        XCTAssertEqual(store.requestCookieHeader(for: url.absoluteString, sourceKey: "A"), "")
    }

    func testCookieDomainHostOnlyPathOrderingExpiryAndPersistence() throws {
        let suite = "LegadoCookieMetadata.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let url = URL(string: "https://a.example.test/private/login")!
        func receive(_ line: String) {
            store.captureResponseCookies(from: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": line])!, url: url, sourceKey: "A")
        }
        receive("host=one; Path=/")
        receive("domain=two; Domain=example.test; Path=/")
        receive("id=root; Path=/")
        receive("id=private; Path=/private")
        receive("old=gone; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/")
        receive("foreign=bad; Domain=evil.test; Path=/")
        receive("default=private; Path=invalid")
        let header = store.requestCookieHeader(for: "https://b.example.test/private/x", sourceKey: "A")
        XCTAssertEqual(header, "domain=two")
        let own = store.requestCookieHeader(for: url.absoluteString, sourceKey: "A")
        XCTAssertTrue(own.hasPrefix("id=private; "))
        XCTAssertTrue(own.contains("id=root"))
        XCTAssertFalse(own.contains("old="))
        XCTAssertFalse(own.contains("foreign="))
        XCTAssertFalse(store.requestCookieHeader(for: "https://a.example.test/private-other", sourceKey: "A").contains("id=private"))
        XCTAssertFalse(store.requestCookieHeader(for: "https://a.example.test/private%2Fx", sourceKey: "A").contains("id=private"))
        XCTAssertFalse(store.requestCookieHeader(for: "https://a.example.test/public", sourceKey: "A").contains("default=private"))
        let reloaded = LegadoRuntimeStore(defaults: defaults)
        XCTAssertEqual(reloaded.requestCookieHeader(for: url.absoluteString, sourceKey: "A"), own)
        XCTAssertEqual(reloaded.requestCookieHeader(for: url.absoluteString, sourceKey: "B"), "")
    }

    func testPublicSuffixDomainCookiesAreRejectedAtScriptAndResponseIngress() throws {
        let suite = "LegadoCookiePSL.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let rejectedDomains = ["com", "co.uk", "tenant.ck", "github.io", "CO.UK", "公司.cn", "xn--55qx5d.cn", "網絡.hk"]
        for (index, domain) in rejectedDomains.enumerated() {
            let source = "rejected-\(index)"
            let url = try XCTUnwrap(URL(string: "https://evil.\(domain)/"))
            let victim = "https://victim.\(domain)/"
            store.setCookie("script=bad; Domain=\(domain); Path=/", for: url.absoluteString, sourceKey: source)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "network=bad; Domain=\(domain); Path=/"]))
            store.captureResponseCookies(from: response, url: url, sourceKey: source)
            XCTAssertEqual(store.requestCookieHeader(for: victim, sourceKey: source), "", domain)
            XCTAssertTrue(store.allCookies(sourceKey: source).isEmpty, domain)
        }
        for domain in ["example.test", "www.ck", "city.kawasaki.jp", "example.xn--55qx5d.cn"] {
            let url = try XCTUnwrap(URL(string: "https://a.\(domain)/"))
            store.setCookie("shared=yes; Domain=\(domain); Path=/", for: url.absoluteString, sourceKey: domain)
            XCTAssertEqual(store.requestCookieHeader(for: "https://b.\(domain)/", sourceKey: domain), "shared=yes", domain)
        }
        for host in ["localhost", "127.0.0.1", "github.io"] {
            let url = "https://\(host)/"
            store.setCookie("host=only; Path=/", for: url, sourceKey: host)
            XCTAssertEqual(store.requestCookieHeader(for: url, sourceKey: host), "host=only", host)
            XCTAssertEqual(store.requestCookieHeader(for: "https://sub.\(host)/", sourceKey: host), "", host)
        }
    }

    func testBrowserCookieSynchronizationRejectsPublicSuffixDomains() throws {
        let suite = "LegadoBrowserCookiePSL.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let domains = [".com", ".co.uk", ".tenant.ck", ".github.io", ".CO.UK", ".公司.cn", ".網絡.hk", ".example.test", ".www.ck", ".city.kawasaki.jp", "localhost", "127.0.0.1", "github.io"]
        let cookies = try domains.map { domain in
            try XCTUnwrap(HTTPCookie(properties: [.name: "session", .value: "fake", .domain: domain, .path: "/"]))
        }
        store.synchronizeBrowserCookies(cookies, sourceKey: "A")
        let retained = Set(store.allCookies(sourceKey: "A").map(\.domain))
        XCTAssertEqual(retained, [".example.test", ".www.ck", ".city.kawasaki.jp", "localhost", "127.0.0.1", "github.io"])
    }

    func testPersistedPublicSuffixDomainCookiesAreRemovedOnRead() throws {
        let suite = "LegadoPersistedCookiePSL.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        store.setCookie("safe=yes; Domain=example.test; Path=/", for: "https://a.example.test/", sourceKey: "A")
        let key = try XCTUnwrap(defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("legado.cookie3.") })
        let data = try XCTUnwrap(defaults.data(forKey: key))
        var records = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]])
        for domain in ["com", "co.uk", "tenant.ck", "github.io", "CO.UK", "公司.cn", "網絡.hk"] {
            records.append(["name": "attack", "value": "fake", "domain": domain, "path": "/", "hostOnly": false, "secure": false, "httpOnly": false])
        }
        records.append(["name": "local", "value": "safe", "domain": "localhost", "path": "/", "hostOnly": true, "secure": false, "httpOnly": false])
        defaults.set(try PropertyListSerialization.data(fromPropertyList: records, format: .binary, options: 0), forKey: key)
        let reloaded = LegadoRuntimeStore(defaults: defaults)
        XCTAssertEqual(reloaded.requestCookieHeader(for: "https://victim.com/", sourceKey: "A"), "")
        XCTAssertEqual(reloaded.getCookie(for: "https://victim.github.io/", sourceKey: "A"), "")
        XCTAssertEqual(reloaded.requestCookieHeader(for: "https://b.example.test/", sourceKey: "A"), "safe=yes")
        XCTAssertEqual(reloaded.requestCookieHeader(for: "https://localhost/", sourceKey: "A"), "local=safe")
        XCTAssertEqual(reloaded.allCookies(sourceKey: "A").count, 2)
        let cleanedData = try XCTUnwrap(defaults.data(forKey: key))
        let cleaned = try XCTUnwrap(PropertyListSerialization.propertyList(from: cleanedData, format: nil) as? [[String: Any]])
        XCTAssertEqual(cleaned.count, 2, "The invalid records must be removed from persistence, not only hidden")
    }

    func testReusableBookSessionInterpolatesEachItemInsteadOfTheEnvelope() async throws {
        let engine = LegadoRuleEngine(baseUrl: "https://safe.test")
        let rule = LegadoRuleSearch(bookList: "$.items", name: "<js>'{{$.title}}';</js>", author: nil, intro: nil, lastChapter: nil, coverUrl: nil, bookUrl: "$.url")
        let books = try await engine.extractBookResultsAsync(rule: rule, in: #"{"title":"wrong","items":[{"title":"one","url":"/1"},{"title":"two","url":"/2"}]}"#, sourceName: "test", sourceIdentifier: "https://safe.test")
        XCTAssertEqual(books.map(\.title), ["one", "two"])
    }

    func testExplicitScriptCookiesPersistWhenCookieJarIsDisabledAndSupportBareDomains() async throws {
        let suite = "LegadoScriptCookiesDisabledJar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)

        let sourceA = LegadoBookSource(bookSourceUrl: "大灰狼融合VIP5.0", bookSourceName: "A", enabledCookieJar: false)
        let sourceB = LegadoBookSource(bookSourceUrl: "其他聚合源", bookSourceName: "B", enabledCookieJar: false)

        let configA = LegadoJSContextConfig(source: sourceA, baseUrl: "https://api.example.test", store: store)
        let configB = LegadoJSContextConfig(source: sourceB, baseUrl: "https://api.example.test", store: store)

        let stored = try await LegadoJSSandbox.evaluateAsync(
            script: """
            cookie.setCookie('https://api.example.test', 'qttoken=secret-key;deviceId=dev-1');
            cookie.setCookie('fanqienovel.com', 'sessionid=fq-99');
            cookie.setCookie('javascript:alert(1)', 'bad=1');
            cookie.setCookie('/relative', 'bad=2');
            cookie.getKey('https://api.example.test', 'qttoken') + '|' + java.getCookie('https://api.example.test', 'deviceId') + '|' + cookie.getKey('fanqienovel.com', 'sessionid');
            """,
            result: "",
            config: configA
        )
        XCTAssertEqual(stored, "secret-key|dev-1|fq-99")
        XCTAssertEqual(store.getCookieValue(for: "https://fanqienovel.com/api", key: "sessionid", sourceKey: sourceA.bookSourceUrl), "fq-99")

        // Source B remains strictly isolated from Source A's script cookies.
        let leaked = try await LegadoJSSandbox.evaluateAsync(
            script: "cookie.getCookie('https://api.example.test') + '|' + cookie.getKey('fanqienovel.com', 'sessionid');",
            result: "",
            config: configB
        )
        XCTAssertEqual(leaked, "|")

        // Bare domain removeCookie cleans up cleanly.
        let afterRemove = try await LegadoJSSandbox.evaluateAsync(
            script: "cookie.removeCookie('fanqienovel.com'); cookie.getKey('fanqienovel.com', 'sessionid');",
            result: "",
            config: configA
        )
        XCTAssertEqual(afterRemove, "")
    }

    @MainActor
    func testMergedLoginInfoPreservesScriptManagedKeysAndDropsDeletedKeys() {
        let items = [
            LegadoLoginUIItem(name: "邮箱", type: "text"),
            LegadoLoginUIItem(name: "密码", type: "password"),
            LegadoLoginUIItem(name: "检测登录", type: "button", action: "checkStatus()")
        ]

        // Existing store has script-written `密钥`, while UI form leaves password blank (must preserve saved password).
        let merged = BookSourceLoginView.mergedLoginInfoForPersist(
            existing: ["邮箱": "old@qq.com", "密码": "old", "密钥": "token-abc"],
            formValues: ["邮箱": "new@qq.com", "密码": ""],
            uiItems: items
        )
        XCTAssertEqual(merged["邮箱"], "new@qq.com")
        XCTAssertEqual(merged["密码"], "old")
        XCTAssertEqual(merged["密钥"], "token-abc")

        // Entering a new non-empty password explicitly updates it.
        let updatedPassword = BookSourceLoginView.mergedLoginInfoForPersist(
            existing: ["邮箱": "old@qq.com", "密码": "old", "密钥": "token-abc"],
            formValues: ["邮箱": "new@qq.com", "密码": "new-secret"],
            uiItems: items
        )
        XCTAssertEqual(updatedPassword["密码"], "new-secret")

        // After logout removes `密钥` from store, stale formValues must not resurrect it.
        let afterLogout = BookSourceLoginView.mergedLoginInfoForPersist(
            existing: ["邮箱": "new@qq.com", "密码": ""],
            formValues: ["邮箱": "new@qq.com", "密码": "", "密钥": "stale-token"],
            uiItems: items
        )
        XCTAssertNil(afterLogout["密钥"])
    }

    func testParseAudioStreamSpecExtractsEscapedJSONURL() {
        let raw = #"{"url":"https:\/\/cdn.example.test\/audio\/ep001.mp3?token=abc"}"#
        let stream = LegadoProvider.parseAudioStreamSpec(raw, baseUrl: "https://source.example.test")
        XCTAssertEqual(stream?.url.absoluteString, "https://cdn.example.test/audio/ep001.mp3?token=abc")
    }

    func testJavaImporterImportClassURLAndHttpUrlTopPrivateDomain() throws {
        let script = """
        var ji = new JavaImporter();
        ji.importClass(Packages.android.util.Base64);
        ji.importClass(Packages.java.lang.String);
        ji.importClass(Packages.java.net.URL);
        ji.importClass(Packages.okhttp3.HttpUrl);
        with (ji) {
            var u1 = URL('https://sub.fanqienovel.com:8443/path/a?x=1');
            var u2 = new URL('http://example.co.uk/test');
            [
                u1.host,
                u1.getHost(),
                u1.protocol,
                u1.path,
                HttpUrl.parse('https://sub.fanqienovel.com/foo').topPrivateDomain(),
                HttpUrl.parse('https://a.example.co.uk/foo').topPrivateDomain(),
                Base64.encodeToString('ok', 2),
                String.fromCharCode(65) + String(42)
            ].join('|');
        }
        """
        let output = try LegadoJSSandbox.evaluate(script: script, result: "", baseUrl: "https://safe.test")
        XCTAssertEqual(output, "sub.fanqienovel.com|sub.fanqienovel.com|https|/path/a|fanqienovel.com|example.co.uk|ok|A42")
    }
}
