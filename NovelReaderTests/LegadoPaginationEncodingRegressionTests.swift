import Foundation
import XCTest
@testable import NovelReader

private final class AuditProviderURLProtocol: URLProtocol, @unchecked Sendable {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var responses: [String: String] = [:]
        var requests: [URLRequest] = []
    }
    private static let state = State()

    static func prepare(_ responses: [String: String]) {
        state.lock.withLock { state.responses = responses; state.requests = [] }
    }
    static var captured: [URLRequest] { state.lock.withLock { state.requests } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = Self.state.lock.withLock {
            Self.state.requests.append(request)
            return Self.state.responses[request.url!.path] ?? "[]"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json; charset=utf-8"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class LegadoPaginationEncodingRegressionTests: XCTestCase {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditProviderURLProtocol.self]
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }

    private var book: BookDescriptor {
        BookDescriptor(id: UUID(), title: "审查书", sourceType: .legadoSource,
                       sourceIdentifier: "https://audit.test", bookURL: "https://audit.test/toc1", tocURL: "https://audit.test/toc1")
    }

    func testUTF8SearchKeywordRemainsOneQueryParameter() async throws {
        AuditProviderURLProtocol.prepare([:])
        let session = session()
        defer { session.invalidateAndCancel() }
        _ = try await LegadoNetwork.fetch(urlSpec: "https://audit.test/search?q={{key}}", baseUrl: "https://audit.test", keyword: "A&B+C#D", session: session, sourceKey: "audit", enabledCookieJar: false)
        let request = try XCTUnwrap(AuditProviderURLProtocol.captured.last)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.count, 1, "搜索词中的 & 必须留在 q 值内")
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "q" })?.value, "A&B+C#D")
        XCTAssertTrue(components.percentEncodedQuery?.contains("%2B") == true, "表单搜索服务不能把 + 解成空格")
    }

    func testGBKSearchKeywordPreservesEncodedBytes() async throws {
        AuditProviderURLProtocol.prepare([:])
        let session = session()
        defer { session.invalidateAndCancel() }
        _ = try await LegadoNetwork.fetch(urlSpec: #"https://audit.test/search?q={{key}},{"charset":"gbk"}"#, baseUrl: "https://audit.test", keyword: "三体", session: session, sourceKey: "audit", enabledCookieJar: false)
        let request = try XCTUnwrap(AuditProviderURLProtocol.captured.last)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.percentEncodedQuery?.uppercased(), "Q=%C8%FD%CC%E5", "必须发送 GBK 字节，不能转成 Latin-1 字符再按 UTF-8 编码")
    }

    func testLegadoTOCFollowsConfiguredNextPage() async throws {
        AuditProviderURLProtocol.prepare([
            "/toc1": #"{"chapters":[{"title":"第一章","url":"/chapter1"}],"next":"/toc2"}"#,
            "/toc2": #"{"chapters":[{"title":"第二章","url":"/chapter2"}],"next":""}"#
        ])
        let session = session()
        defer { session.invalidateAndCancel() }
        let source = try JSONDecoder().decode(LegadoBookSource.self, from: Data(#"{"bookSourceUrl":"https://audit.test","bookSourceName":"审查书源","ruleToc":{"chapterList":"$.chapters[*]","chapterName":"$.title","chapterUrl":"$.url","nextTocUrl":"$.next"}}"#.utf8))
        let chapters = try await LegadoProvider(source: source, session: session).fetchChapters(for: book)
        XCTAssertEqual(chapters.map(\.title), ["第一章", "第二章"], "nextTocUrl 配置的目录后页必须可读")
        XCTAssertTrue(AuditProviderURLProtocol.captured.contains(where: { $0.url?.path == "/toc2" }))
    }

    func testLegadoContentFollowsConfiguredNextPage() async throws {
        AuditProviderURLProtocol.prepare([
            "/body1": #"{"content":"正文上半段","next":"/body2"}"#,
            "/body2": #"{"content":"正文下半段","next":""}"#
        ])
        let session = session()
        defer { session.invalidateAndCancel() }
        let source = try JSONDecoder().decode(LegadoBookSource.self, from: Data(#"{"bookSourceUrl":"https://audit.test","bookSourceName":"审查书源","ruleContent":{"content":"$.content","nextContentUrl":"$.next"}}"#.utf8))
        let content = try await LegadoProvider(source: source, session: session).fetchContent(for: book, chapter: ChapterMeta(index: 0, title: "第一章", url: "https://audit.test/body1"))
        XCTAssertTrue(content.contains("正文上半段"))
        XCTAssertTrue(content.contains("正文下半段"), "nextContentUrl 指向的本章后半段不可丢失")
        XCTAssertTrue(AuditProviderURLProtocol.captured.contains(where: { $0.url?.path == "/body2" }))
    }
}
