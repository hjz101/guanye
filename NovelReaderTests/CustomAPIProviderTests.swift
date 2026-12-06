import Foundation
import XCTest
@testable import NovelReader

final class CustomAPIProviderTests: XCTestCase {
    func testMockSearchChaptersAndContent() async throws {
        let config = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)
        let provider = CustomAPIProvider(config: config)

        let results = try await provider.search(keyword: "长安")
        XCTAssertEqual(results.count, 1)
        let first = try XCTUnwrap(results.first)
        XCTAssertEqual(first.sourceType, .customAPI)

        let descriptor = BookDescriptor(
            id: UUID(),
            title: first.title,
            sourceType: .customAPI,
            sourceIdentifier: first.sourceIdentifier,
            bookURL: first.bookURL,
            tocURL: first.tocURL
        )
        let chapters = try await provider.fetchChapters(for: descriptor)
        XCTAssertEqual(chapters.count, 3)

        let text = try await provider.fetchContent(for: descriptor, chapter: chapters[0])
        XCTAssertTrue(text.contains("朱雀大街"))
    }

    func testBearerTokenIsNotSentToAbsoluteThirdPartyURL() async throws {
        final class CaptureProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var seenAuthorization: String?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.seenAuthorization = request.value(forHTTPHeaderField: "Authorization")
                let body: Data
                if request.url?.path.contains("/search") == true {
                    body = Data(#"[{"id":"b1","title":"书"}]"#.utf8)
                } else {
                    body = Data(#"{"content":"第三方正文"}"#.utf8)
                }
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        let config = CustomAPISettingsSnapshot(
            baseURL: "https://api.example.com",
            bearerToken: "super-secret-token",
            useMockMode: false,
            isEnabled: true
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let session = URLSession(configuration: configuration)
        let provider = CustomAPIProvider(config: config, session: session)
        let descriptor = BookDescriptor(
            id: UUID(), title: "书", sourceType: .customAPI,
            sourceIdentifier: "b1", bookURL: "b1", tocURL: ""
        )
        CaptureProtocol.seenAuthorization = nil
        let text = try await provider.fetchContent(
            for: descriptor,
            chapter: ChapterMeta(index: 0, title: "第一章", url: "https://attacker.test/chapter/1")
        )
        XCTAssertEqual(text, "第三方正文")
        XCTAssertNil(CaptureProtocol.seenAuthorization)

        CaptureProtocol.seenAuthorization = nil
        _ = try await provider.search(keyword: "书")
        XCTAssertEqual(CaptureProtocol.seenAuthorization, "Bearer super-secret-token")
    }

    func testBearerTokenUsesEffectiveOriginPorts() async throws {
        final class CaptureProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var lastRequest: URLRequest?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.lastRequest = request
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(#"{"content":"fixture"}"#.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let cases: [(base: String, target: String, authorization: String?)] = [
            ("https://api.example.com", "https://api.example.com:443/chapter/1", "Bearer fake-origin-token"),
            ("https://api.example.com:443", "https://api.example.com/chapter/1", "Bearer fake-origin-token"),
            ("http://api.example.com", "http://api.example.com:80/chapter/1", "Bearer fake-origin-token"),
            ("http://api.example.com:80", "http://api.example.com/chapter/1", "Bearer fake-origin-token"),
            ("https://api.example.com:8443", "https://api.example.com:8443/chapter/1", "Bearer fake-origin-token"),
            ("https://api.example.com", "https://api.example.com:8443/chapter/1", nil),
            ("https://api.example.com:8443", "https://api.example.com/chapter/1", nil),
            ("http://api.example.com", "http://api.example.com:8080/chapter/1", nil),
            ("http://api.example.com", "https://api.example.com/chapter/1", nil),
            ("https://api.example.com", "http://api.example.com/chapter/1", nil),
            ("https://api.example.com", "https://attacker.test/chapter/1", nil)
        ]
        let descriptor = BookDescriptor(id: UUID(), title: "书", sourceType: .customAPI, sourceIdentifier: "b1", bookURL: "b1", tocURL: "")
        for item in cases {
            let config = CustomAPISettingsSnapshot(baseURL: item.base, bearerToken: "fake-origin-token", useMockMode: false, isEnabled: true)
            let provider = CustomAPIProvider(config: config, session: session)
            CaptureProtocol.lastRequest = nil
            let content = try await provider.fetchContent(for: descriptor, chapter: ChapterMeta(index: 0, title: "第一章", url: item.target))
            XCTAssertEqual(content, "fixture")
            let request = try XCTUnwrap(CaptureProtocol.lastRequest)
            XCTAssertEqual(request.url, URL(string: item.target))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), item.authorization, "\(item.base) -> \(item.target)")
        }
    }

    func testDecodeListSupportsDirectArrayAndEnvelope() throws {
        let directJSON = Data(#"[{"id":"b1","title":"直返数组"}]"#.utf8)
        let wrappedJSON = Data(#"{"items":[{"id":"b2","title":"items包裹"}]}"#.utf8)
        let dataWrappedJSON = Data(#"{"data":[{"id":"b3","title":"data包裹"}]}"#.utf8)

        let a = try CustomAPIProvider.decodeList(APIBookDTO.self, from: directJSON)
        let b = try CustomAPIProvider.decodeList(APIBookDTO.self, from: wrappedJSON)
        let c = try CustomAPIProvider.decodeList(APIBookDTO.self, from: dataWrappedJSON)

        XCTAssertEqual(a.first?.title, "直返数组")
        XCTAssertEqual(b.first?.title, "items包裹")
        XCTAssertEqual(c.first?.title, "data包裹")
    }
}
