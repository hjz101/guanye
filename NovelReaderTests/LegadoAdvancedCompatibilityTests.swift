import XCTest
import WebKit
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
        XCTAssertTrue(seeded.isEmpty)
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
        XCTAssertEqual(output, "visible|kept|")
        XCTAssertFalse(store.requestCookieHeader(for: request.url, sourceKey: source.bookSourceUrl).contains("secret="))
        XCTAssertEqual(store.getCookie(for: request.url, sourceKey: "聚合源B"), "")
        XCTAssertEqual(store.requestCookieHeader(for: "https://victim.co.uk", sourceKey: source.bookSourceUrl), "")
        // Pre-existing HttpOnly response cookies remain hidden from scripts and cannot be downgraded by visible browser cookies.
        store.captureResponseCookies(from: try XCTUnwrap(HTTPURLResponse(url: loginURL, statusCode: 200, httpVersion: nil,
            headerFields: ["Set-Cookie": "protected=server; HttpOnly; Secure; Path=/"])), url: loginURL, sourceKey: source.bookSourceUrl)
        let downgradeAttempt = try XCTUnwrap(HTTPCookie(properties: [.domain: "fanqienovel.com", .path: "/", .name: "protected", .value: "client"]))
        request.persistBrowserCookies([visible, downgradeAttempt])
        XCTAssertEqual(store.getCookieValue(for: "https://fanqienovel.com/", key: "protected", sourceKey: source.bookSourceUrl), "")
        XCTAssertTrue(store.requestCookieHeader(for: "https://fanqienovel.com/", sourceKey: source.bookSourceUrl).contains("protected=server"))
        await request.seedCookies(in: configuration.websiteDataStore.httpCookieStore)
        let stillNotSeeded = await configuration.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertTrue(stillNotSeeded.isEmpty)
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
}
