import CryptoKit
import Foundation
import XCTest
@testable import NovelReader

final class AuditBatch2FixesTests: XCTestCase {

    // MARK: - 1. Bounded Disk Cache (File-backed, not UserDefaults)

    func testDiskCacheUsesFilesInsteadOfUserDefaultsAndEnforcesLimitsAndTTL() async throws {
        let suite = "AuditBatch2.DiskCache.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch2-DiskCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let store = LegadoRuntimeStore(
            defaults: defaults,
            diskCacheDirectory: cacheDir,
            maxDiskCacheEntryBytes: 512 * 1024,
            maxDiskCacheTotalBytes: 2048,
            maxDiskCacheFiles: 3
        )

        // 1. Standard write/read does NOT write into UserDefaults
        store.putDiskCache(key: "k1", value: "hello-cache")
        XCTAssertEqual(store.getDiskCacheOptional(key: "k1"), "hello-cache")
        let diskCacheDefaultsKeys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("legado.diskCache.") }
        XCTAssertTrue(diskCacheDefaultsKeys.isEmpty, "putDiskCache must not write to UserDefaults")

        // 2. Single-entry > 512 KB is rejected/ignored
        let oversized = String(repeating: "A", count: 512 * 1024 + 1)
        store.putDiskCache(key: "too-big", value: oversized)
        XCTAssertNil(store.getDiskCacheOptional(key: "too-big"))

        // 3. Legacy UserDefaults key is cleaned up on cache miss
        let legacyKeyName = "legacy-dirty-key"
        let legacyHash = SHA256.hash(data: Data(legacyKeyName.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let legacyDefaultsKey = "legado.diskCache." + legacyHash
        defaults.set("old-dirty-value", forKey: legacyDefaultsKey)
        XCTAssertNotNil(defaults.object(forKey: legacyDefaultsKey))
        XCTAssertNil(store.getDiskCacheOptional(key: legacyKeyName))
        XCTAssertNil(defaults.object(forKey: legacyDefaultsKey), "Miss should clean up legacy UserDefaults key")

        // 4. File-count & total-bytes LRU eviction + expired TTL pruning
        store.putDiskCache(key: "expiring", value: String(repeating: "E", count: 400), ttlSeconds: 1)
        try await Task.sleep(for: .milliseconds(1200))
        // Writing new entries triggers pruning of expired entry first, then LRU by file count (max 3)
        store.putDiskCache(key: "lru1", value: String(repeating: "1", count: 500))
        try await Task.sleep(for: .milliseconds(50))
        store.putDiskCache(key: "lru2", value: String(repeating: "2", count: 500))
        try await Task.sleep(for: .milliseconds(50))
        store.putDiskCache(key: "lru3", value: String(repeating: "3", count: 500))
        // Touch lru1 so lru2 becomes oldest
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.getDiskCacheOptional(key: "lru1"), String(repeating: "1", count: 500))
        try await Task.sleep(for: .milliseconds(50))
        store.putDiskCache(key: "lru4", value: String(repeating: "4", count: 500))

        XCTAssertNil(store.getDiskCacheOptional(key: "expiring"))
        let remainingFiles = try FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "cache" }
        XCTAssertLessThanOrEqual(remainingFiles.count, 3)
        XCTAssertNotNil(store.getDiskCacheOptional(key: "lru4"))
        XCTAssertNil(store.getDiskCacheOptional(key: "k1"), "Oldest entry k1 should have been evicted")

        store.deleteDiskCache(key: "lru4")
        XCTAssertNil(store.getDiskCacheOptional(key: "lru4"))
    }

    // MARK: - 2. Cookie Keychain Encryption & Smooth Migration from UserDefaults

    func testCookieKeychainStorageAndLegacyUserDefaultsMigration() throws {
        let suite = "AuditBatch2.CookieKeychain.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let sourceKey = "https://legacy-cookie.test"
        let cookieURL = "https://legacy-cookie.test/member"

        // Seed a legacy plaintext cookie jar into UserDefaults using an isolated non-keychain store
        let legacyStore = LegadoRuntimeStore(defaults: defaults, useKeychainForCookies: false)
        legacyStore.setCookie("sid=legacy-secret-123; Path=/", for: cookieURL, sourceKey: sourceKey)
        let legacyDefaultsKey = try XCTUnwrap(
            defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("legado.cookie3.") }
        )
        XCTAssertNotNil(defaults.data(forKey: legacyDefaultsKey))

        // Open store with Keychain cookie storage enabled (backed by KeychainFixture)
        let security = KeychainFixture()
        let secureStore = LegadoRuntimeStore(
            defaults: defaults,
            keychain: security.operations,
            useKeychainForCookies: true
        )

        // Reading migrates legacy cookie from UserDefaults into Keychain and removes plaintext key
        XCTAssertEqual(secureStore.getCookieValue(for: cookieURL, key: "sid", sourceKey: sourceKey), "legacy-secret-123")
        XCTAssertNil(defaults.data(forKey: legacyDefaultsKey), "Legacy plaintext cookie key must be deleted from UserDefaults after migration")
        XCTAssertNotNil(security.values[legacyDefaultsKey], "Migrated cookie payload must be stored in Keychain")

        // New cookie writes persist strictly to Keychain, never back to UserDefaults
        secureStore.setCookie("token=fresh-xyz; Path=/", for: cookieURL, sourceKey: sourceKey)
        XCTAssertNil(defaults.data(forKey: legacyDefaultsKey))
        XCTAssertEqual(secureStore.getCookieValue(for: cookieURL, key: "token", sourceKey: sourceKey), "fresh-xyz")

        // Reloading with the same Keychain reads both migrated and new cookies
        let reloaded = LegadoRuntimeStore(
            defaults: defaults,
            keychain: security.operations,
            useKeychainForCookies: true
        )
        XCTAssertEqual(reloaded.getCookieValue(for: cookieURL, key: "sid", sourceKey: sourceKey), "legacy-secret-123")
        XCTAssertEqual(reloaded.getCookieValue(for: cookieURL, key: "token", sourceKey: sourceKey), "fresh-xyz")

        // Clearing removes from Keychain
        reloaded.clearAllCookies(sourceKey: sourceKey)
        XCTAssertNil(security.values[legacyDefaultsKey])
        XCTAssertEqual(reloaded.getCookie(for: cookieURL, sourceKey: sourceKey), "")
    }

    // MARK: - 3. HTML Bare Tag Terminal Parsing vs Attributes

    func testHTMLBareTagEndingAndAttributeExtraction() throws {
        let html = """
        <div id="info">
          <h1>诡秘之主</h1>
          <dl>
            <dt>最新章节</dt>
            <dd><a href="/book/100/ch1.html" data-url="/api/ch1">第一章 绯红</a></dd>
          </dl>
        </div>
        <div id="content">
          <p>第一段正文。</p>
          <p>第二段正文。</p>
        </div>
        <div class="cover" aria-label="封面图">
          <img src="/placeholder.png" data-src="https://cdn.example.test/cover.jpg" data-lazy-src="https://cdn.example.test/lazy.jpg" />
        </div>
        """

        let engine = LegadoRuleEngine(baseUrl: "https://books.example.test")

        // Bare HTML tags at the end of `@` chains must select child elements and return their text
        XCTAssertEqual(try engine.evaluateString(rule: "div#info@h1", in: html), "诡秘之主")
        XCTAssertEqual(try engine.evaluateString(rule: "dd@a", in: html), "第一章 绯红")
        XCTAssertEqual(try engine.evaluateString(rule: "div#content@p", in: html), "第一段正文。\n第二段正文。")

        // Explicit terminal attributes & data-*/aria-* attributes still extract attribute values
        XCTAssertEqual(try engine.evaluateString(rule: "dd@a@href", in: html, isURL: true), "https://books.example.test/book/100/ch1.html")
        XCTAssertEqual(try engine.evaluateString(rule: "a@href", in: html), "/book/100/ch1.html")
        XCTAssertEqual(try engine.evaluateString(rule: "img@data-src", in: html), "https://cdn.example.test/cover.jpg")
        XCTAssertEqual(try engine.evaluateString(rule: "img@data-lazy-src", in: html), "https://cdn.example.test/lazy.jpg")
        XCTAssertEqual(try engine.evaluateString(rule: "div.cover@aria-label", in: html), "封面图")
    }

    // MARK: - 4. JSON POST Search Key Escaping vs Form POST Percent Encoding

    func testJSONPostSearchUsesJSONEscapingWhileFormPostUsesPercentEncoding() async throws {
        let suite = "AuditBatch2.NetworkJSON.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LegadoRuntimeStore(defaults: defaults)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditBatch2CaptureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        AuditBatch2CaptureProtocol.reset()

        let keyword = "诡秘 \"之主\" 卷一\\测\n试"

        // 1. JSON object POST body with Chinese, quotes, spaces, backslash, newline
        let jsonSpec = #"https://search.batch2.test/api/json?q={{key}},{"method":"POST","body":"{\"keyword\":\"{{key}}\",\"page\":{{page}}}"}"#
        _ = try await LegadoNetwork.fetch(
            urlSpec: jsonSpec,
            baseUrl: "https://search.batch2.test",
            keyword: keyword,
            page: 2,
            store: store,
            session: session,
            sourceKey: "batch2-json",
            enabledCookieJar: false
        )
        let jsonCapture = try XCTUnwrap(AuditBatch2CaptureProtocol.lastCapture(forPath: "/api/json"))
        // Query param in URL must still be percent-encoded
        XCTAssertTrue(jsonCapture.query.contains("%E8%AF%A1%E7%A7%98"), "URL query must stay percent-encoded")
        // Body must be valid JSON with exact unencoded Chinese & escaped quotes/backslash/newline
        let parsedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonCapture.bodyData) as? [String: Any])
        XCTAssertEqual(parsedJSON["keyword"] as? String, keyword)
        XCTAssertEqual(parsedJSON["page"] as? Int, 2)
        XCTAssertTrue(jsonCapture.contentType.lowercased().contains("application/json"))

        // 2. JSON array POST body starting with `[`
        let jsonArraySpec = #"https://search.batch2.test/api/json-array,{"method":"POST","body":"[\"{{key}}\", {{page}}]"}"#
        _ = try await LegadoNetwork.fetch(
            urlSpec: jsonArraySpec,
            baseUrl: "https://search.batch2.test",
            keyword: keyword,
            page: 3,
            store: store,
            session: session,
            sourceKey: "batch2-json-arr",
            enabledCookieJar: false
        )
        let arrayCapture = try XCTUnwrap(AuditBatch2CaptureProtocol.lastCapture(forPath: "/api/json-array"))
        let parsedArray = try XCTUnwrap(JSONSerialization.jsonObject(with: arrayCapture.bodyData) as? [Any])
        XCTAssertEqual(parsedArray.first as? String, keyword)
        XCTAssertEqual(parsedArray.last as? Int, 3)
        XCTAssertTrue(arrayCapture.contentType.lowercased().contains("application/json"))

        // 3. Non-JSON form POST body still uses URL percent-encoding
        let formSpec = #"https://search.batch2.test/api/form,{"method":"POST","body":"q={{key}}&page={{page}}"}"#
        _ = try await LegadoNetwork.fetch(
            urlSpec: formSpec,
            baseUrl: "https://search.batch2.test",
            keyword: "诡秘 \"之主\" 测试",
            page: 1,
            store: store,
            session: session,
            sourceKey: "batch2-form",
            enabledCookieJar: false
        )
        let formCapture = try XCTUnwrap(AuditBatch2CaptureProtocol.lastCapture(forPath: "/api/form"))
        let formBody = String(decoding: formCapture.bodyData, as: UTF8.self)
        XCTAssertTrue(formBody.contains("q=%E8%AF%A1%E7%A7%98%20%22%E4%B9%8B%E4%B8%BB%22%20%E6%B5%8B%E8%AF%95"), "Form POST body must remain percent-encoded, got: \(formBody)")
        XCTAssertTrue(formBody.hasSuffix("&page=1"))
        XCTAssertTrue(formCapture.contentType.lowercased().contains("application/x-www-form-urlencoded"))
    }
}

private final class AuditBatch2CaptureProtocol: URLProtocol, @unchecked Sendable {
    struct CapturedRequest: Sendable {
        let query: String
        let contentType: String
        let bodyData: Data
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var capturesByPath: [String: CapturedRequest] = [:]

    static func reset() {
        lock.withLock { capturesByPath.removeAll() }
    }

    static func lastCapture(forPath path: String) -> CapturedRequest? {
        lock.withLock { capturesByPath[path] }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "search.batch2.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var bodyData = request.httpBody ?? Data()
        if bodyData.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                bodyData.append(buffer, count: count)
            }
        }
        let captured = CapturedRequest(
            query: url.query ?? "",
            contentType: request.value(forHTTPHeaderField: "Content-Type") ?? "",
            bodyData: bodyData
        )
        Self.lock.withLock {
            Self.capturesByPath[url.path] = captured
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"ok":true}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
