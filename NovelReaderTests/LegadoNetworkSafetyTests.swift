import Foundation
import XCTest
import WebKit
@testable import NovelReader

private final class LegadoCookieProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url!.path.hasPrefix("/redirect-") {
            let host = request.url!.path == "/redirect-same" ? "target.test" : "other.test"
            let destination = URL(string: "https://\(host)/private/echo")!
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil, headerFields: ["Location": destination.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: destination), redirectResponse: response)
            return
        }
        let headers = request.url!.path == "/seed" || request.url!.path == "/disabled-seed"
            ? ["Set-Cookie": "secret=one; HttpOnly; Secure; Path=/private"] : [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
        let body = try! JSONSerialization.data(withJSONObject: ["cookie": request.value(forHTTPHeaderField: "Cookie") ?? "none", "system": request.httpShouldHandleCookies])
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class LegadoNetworkSafetyTests: XCTestCase {
    func testVisibleBrowserCookieMergeDoesNotEnableAutomaticHTTPJar() async throws {
        let suite = "BrowserDisabledHTTP.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let key = "disabled-browser"
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: ".target.test",
            .path: "/",
            .name: "sessionid",
            .value: "browser",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]))
        store.mergeBrowserCookies([cookie], sourceKey: key)
        XCTAssertEqual(store.getCookieValue(for: "target.test", key: "sessionid", sourceKey: key), "browser")
        // Domain cookie on .fanqienovel.com (real Fanqie sessionid) matches root and subdomains.
        let domainCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: ".fanqienovel.com",
            .path: "/",
            .name: "sid_tt",
            .value: "fq-sid-999",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]))
        // Host-only cookie on m.fanqienovel.com resolves for parent domain fanqienovel.com without leaking to sibling subdomains.
        let subCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "m.fanqienovel.com",
            .path: "/",
            .name: "sessionid",
            .value: "fq-session-123",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]))
        store.mergeBrowserCookies([domainCookie, subCookie], sourceKey: key)
        XCTAssertEqual(store.getCookieValue(for: "fanqienovel.com", key: "sid_tt", sourceKey: key), "fq-sid-999")
        XCTAssertEqual(store.getCookieValue(for: "https://www.fanqienovel.com", key: "sid_tt", sourceKey: key), "fq-sid-999")
        XCTAssertEqual(store.getCookieValue(for: "fanqienovel.com", key: "sessionid", sourceKey: key), "fq-session-123")
        XCTAssertEqual(store.getCookieValue(for: "https://m.fanqienovel.com", key: "sessionid", sourceKey: key), "fq-session-123")
        XCTAssertEqual(store.getCookieValue(for: "https://www.fanqienovel.com", key: "sessionid", sourceKey: key), "")
        XCTAssertEqual(store.getCookieValue(for: "other.com", key: "sessionid", sourceKey: key), "")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LegadoCookieProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let response = try await LegadoNetwork.fetch(urlSpec: "https://target.test/private/echo", baseUrl: "https://source.test",
                                                     store: store, session: session, sourceKey: key, enabledCookieJar: false)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])
        XCTAssertEqual(body["cookie"] as? String, "none")
    }

    func testExplicitCookieSurvivesOnlySameOriginRedirectsWhenJarIsDisabled() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LegadoCookieProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for (path, expected) in [("/private/echo", "manual=explicit"), ("/redirect-same", "manual=explicit"), ("/redirect-other", "none")] {
            let response = try await LegadoNetwork.fetch(urlSpec: "https://target.test\(path)", baseUrl: "https://source.test", sourceHeaderJSON: #"{"Cookie":"manual=explicit"}"#, session: session, sourceKey: "explicit-source", enabledCookieJar: false)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])
            XCTAssertEqual(body["cookie"] as? String, expected, path)
        }
    }

    @MainActor
    func testBrowserCookieStoresSeedOnlyTheirSourceAndPreserveHTTPOnly() async throws {
        let suite = "LegadoWebCookies.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let url = URL(string: "https://target.test/private/login")!
        store.captureResponseCookies(from: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "secret=one; HttpOnly; Secure; Path=/private"])!, url: url, sourceKey: "A")
        store.setCookie("visible=two", for: url.absoluteString, sourceKey: "B")
        let a = LegadoBrowserRequest(id: UUID(), url: url.absoluteString, title: "A", htmlContent: nil, sourceKey: "A", enabledCookieJar: true, store: store)
        let b = LegadoBrowserRequest(id: UUID(), url: url.absoluteString, title: "B", htmlContent: nil, sourceKey: "B", enabledCookieJar: true, store: store)
        var disabled = a
        disabled.enabledCookieJar = false
        let configA = a.makeWebConfiguration()
        let configB = b.makeWebConfiguration()
        let configDisabled = disabled.makeWebConfiguration()
        XCTAssertFalse(configA.websiteDataStore.isPersistent)
        await a.seedCookies(in: configA.websiteDataStore.httpCookieStore)
        await b.seedCookies(in: configB.websiteDataStore.httpCookieStore)
        await disabled.seedCookies(in: configDisabled.websiteDataStore.httpCookieStore)
        let cookiesA = await configA.websiteDataStore.httpCookieStore.allCookies()
        let cookiesB = await configB.websiteDataStore.httpCookieStore.allCookies()
        let cookiesDisabled = await configDisabled.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertEqual(cookiesA.map(\.name), ["secret"])
        XCTAssertEqual(cookiesB.map(\.name), ["visible"])
        XCTAssertEqual(cookiesDisabled.map(\.name), ["secret"])
        XCTAssertEqual(cookiesA.first?.isHTTPOnly, true)
        store.synchronizeBrowserCookies(cookiesA, sourceKey: "A")
        XCTAssertEqual(store.getCookie(for: url.absoluteString, sourceKey: "A"), "secret=one")
        XCTAssertEqual(store.requestCookieHeader(for: url.absoluteString, sourceKey: "A"), "secret=one")
        XCTAssertEqual(store.requestCookieHeader(for: "http://target.test/private/login", sourceKey: "A"), "")
        XCTAssertEqual(store.requestCookieHeader(for: "https://target.test/public", sourceKey: "A"), "")
    }

    func testProductionProviderAndJSRespectSourceCookieSwitchAndMetadata() async throws {
        let suite = "LegadoNetworkSafety.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LegadoCookieProtocol.self]
        configuration.httpCookieStorage?.setCookie(HTTPCookie(properties: [.domain: "target.test", .path: "/", .name: "system", .value: "must-not-leak"])!)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var source = LegadoBookSource(bookSourceUrl: "https://source-a.test", bookSourceName: "A", enabledCookieJar: true, ruleContent: LegadoRuleContent(content: "$.cookie"))
        let book = BookDescriptor(id: UUID(), title: "书", sourceType: .legadoSource, sourceIdentifier: source.bookSourceUrl, bookURL: "", tocURL: "")
        func content(_ source: LegadoBookSource, _ url: String) async throws -> String {
            try await LegadoProvider(source: source, store: store, session: session).fetchContent(for: book, chapter: ChapterMeta(index: 0, title: "章", url: url))
        }
        _ = try await content(source, "https://target.test/seed")
        let own = try await content(source, "https://target.test/private/echo")
        XCTAssertEqual(own, "secret=one")
        let publicPath = try await content(source, "https://target.test/public")
        XCTAssertEqual(publicPath, "none")
        var other = source
        other.bookSourceUrl = "https://source-b.test"
        let foreign = try await content(other, "https://target.test/private/echo")
        XCTAssertEqual(foreign, "none")
        let js = try await LegadoJSSandbox.evaluateAsync(script: "JSON.parse(java.ajax('https://target.test/private/echo')).cookie + ':' + cookie.getCookie('https://target.test/private/echo');", result: "", config: LegadoJSContextConfig(source: source, baseUrl: "https://target.test", store: store, session: session))
        XCTAssertEqual(js, "secret=one:secret=one")
        source.enabledCookieJar = false
        let disabled = try await content(source, "https://target.test/private/echo")
        XCTAssertEqual(disabled, "none")
        let disabledJS = try await LegadoJSSandbox.evaluateAsync(script: "JSON.parse(java.ajax('https://target.test/private/echo')).cookie;", result: "", config: LegadoJSContextConfig(source: source, baseUrl: "https://target.test", store: store, session: session))
        XCTAssertEqual(disabledJS, "none")
        other.bookSourceUrl = "https://disabled-source.test"
        other.enabledCookieJar = false
        _ = try await content(other, "https://target.test/disabled-seed")
        other.enabledCookieJar = true
        let notCaptured = try await content(other, "https://target.test/private/echo")
        XCTAssertEqual(notCaptured, "none")
        let response = try await LegadoNetwork.fetch(urlSpec: "https://target.test/private/echo", baseUrl: source.bookSourceUrl, store: store, session: session, sourceKey: source.bookSourceUrl, enabledCookieJar: true)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])
        XCTAssertEqual(json["system"] as? Bool, false)
    }
}
