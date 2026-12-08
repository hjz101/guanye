import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class OPDSCompatibilityRegressionTests: XCTestCase {
    func testRedirectedFeedUsesTheFinalURLForInlineSearchNavigationAndDownloads() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let original = URL(string: "https://opds.compatibility.test/shortcut")!
        let canonical = URL(string: "https://opds.compatibility.test/canonical/catalog.xml")!
        OPDSCompatibilityProtocol.install([
            "/shortcut": .init(type: "application/atom+xml", body: Data("""
                <feed xmlns="http://www.w3.org/2005/Atom"><title>Library</title><id>library</id>
                  <link rel="search" type="application/atom+xml" href="search?q={searchTerms}"/>
                  <entry><id>category</id><title>Category</title>
                    <link rel="subsection" type="application/atom+xml" href="children"/>
                  </entry>
                  <entry><id>42</id><title>Book</title>
                    <link rel="http://opds-spec.org/acquisition" type="application/epub+zip" href="books/42"/>
                  </entry>
                </feed>
                """.utf8), responseURL: canonical)
        ])

        let feed = try await OPDSClient.fetchFeed(url: original, session: session)
        let baseURL = feed.sourceURL ?? original
        XCTAssertEqual(baseURL, canonical)
        XCTAssertEqual(OPDSCatalogRules.searchURL(template: try XCTUnwrap(feed.searchTemplate), terms: "book", relativeTo: baseURL)?.absoluteString,
                       "https://opds.compatibility.test/canonical/search?q=book")
        XCTAssertEqual(feed.entries[0].navigationLinks.first?.absolute(relativeTo: baseURL)?.absoluteString,
                       "https://opds.compatibility.test/canonical/children")
        XCTAssertEqual(OPDSCatalogRules.supportedAcquisitionLink(in: feed.entries[1], relativeTo: baseURL)?.absolute(relativeTo: baseURL)?.absoluteString,
                       "https://opds.compatibility.test/canonical/books/42")
    }

    func testOpenSearchDescriptionResolvesTheAcquisitionTemplateRelativeToTheDescription() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/opds/root": .init(type: "application/atom+xml", body: Data("""
                <feed xmlns="http://www.w3.org/2005/Atom">
                  <title>Library</title><id>library</id>
                  <link rel="search" type="application/opensearchdescription+xml" href="search/description.xml"/>
                </feed>
                """.utf8)),
            "/opds/search/description.xml": .init(type: "application/opensearchdescription+xml", body: Data("""
                <OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
                  <ShortName>Library search</ShortName>
                  <Url type="text/html" template="../../web?q={searchTerms}"/>
                  <Url type="application/atom+xml" template="fallback?q={searchTerms}"/>
                  <Url type="application/atom+xml;profile=opds-catalog;kind=navigation" template="categories?q={searchTerms}"/>
                  <Url type="application/atom+xml;profile=opds-catalog;kind=acquisition" template="results?q={searchTerms}"/>
                </OpenSearchDescription>
                """.utf8))
        ])

        let feed = try await OPDSClient.fetchFeed(url: URL(string: "https://opds.compatibility.test/opds/root")!, session: session)
        let searchURL = OPDSCatalogRules.searchURL(
            template: try XCTUnwrap(feed.searchTemplate), terms: "三体",
            relativeTo: URL(string: "https://opds.compatibility.test/opds/root")!
        )
        XCTAssertEqual(searchURL?.absoluteString, "https://opds.compatibility.test/opds/search/results?q=%E4%B8%89%E4%BD%93")
    }

    func testCalibreWebOpenSearchAcceptsAnUnprofiledAtomResultsTemplate() {
        // Calibre-Web's official cps/templates/osd.xml declares Atom without profile or kind.
        let description = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
              <LongName>Calibre-Web</LongName><ShortName>Calibre-Web</ShortName>
              <Description>Calibre-Web eBook Catalog</Description><Developer>Janeczku</Developer>
              <Contact>https://github.com/janeczku/calibre-web</Contact>
              <Url type="text/html" template="/opds/search/{searchTerms}"/>
              <Url type="application/atom+xml" template="/opds/search?query={searchTerms}"/>
              <SyndicationRight>open</SyndicationRight><Language>en-EN</Language>
              <OutputEncoding>UTF-8</OutputEncoding><InputEncoding>UTF-8</InputEncoding>
            </OpenSearchDescription>
            """.utf8)
        let template = OPDSOpenSearchParser.template(data: description, relativeTo: URL(string: "https://opds.compatibility.test/opds/osd")!)
        XCTAssertEqual(template, "https://opds.compatibility.test/opds/search?query={searchTerms}")
    }

    func testOpenSearchRejectsExplicitNavigationAndHTMLResults() {
        let description = Data("""
            <OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
              <Url type="text/html" template="/web?q={searchTerms}"/>
              <Url type="application/atom+xml;profile=opds-catalog;kind=navigation" template="/categories?q={searchTerms}"/>
            </OpenSearchDescription>
            """.utf8)
        XCTAssertNil(OPDSOpenSearchParser.template(data: description, relativeTo: URL(string: "https://opds.compatibility.test/opds/osd")!))
    }

    func testExtensionlessCalibreDownloadUsesTheResponseFormat() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let bytes = Data([0x50, 0x4b, 0x03, 0x04, 0x00, 0x00])
        OPDSCompatibilityProtocol.install([
            "/opds/download/42/epub": .init(type: "application/epub+zip", body: bytes)
        ])

        let result = try await OPDSClient.download(
            url: URL(string: "https://opds.compatibility.test/opds/download/42/epub/")!,
            expectedExtensions: ["epub", "pdf", "txt", "cbz"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
        XCTAssertEqual(result.data, bytes)
    }

    func testDownloadRejectsHTMLReturnedFromAnEPUBAddress() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/book.epub": .init(type: "text/html", body: Data("<html>Sign in</html>".utf8))
        ])

        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://opds.compatibility.test/book.epub")!,
                expectedExtensions: ["epub"], session: session
            )
            XCTFail("An HTML login response must not be imported as an EPUB")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testDeclaredMediaTypeSupportsAnOctetStreamDownloadWithoutAFileExtension() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let bytes = Data([0x50, 0x4b, 0x03, 0x04])
        OPDSCompatibilityProtocol.install([
            "/download/42/epub": .init(type: "application/octet-stream", body: bytes)
        ])
        let result = try await OPDSClient.download(
            url: URL(string: "https://opds.compatibility.test/download/42/epub")!,
            mediaType: "application/epub+zip", expectedExtensions: ["epub"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
        XCTAssertEqual(result.data, bytes)
    }

    func testContentDispositionCanIdentifyAnExtensionlessDownload() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/download/42": .init(type: "application/octet-stream", body: Data([0x50, 0x4b, 0x03, 0x04]), headers: ["Content-Disposition": "attachment; filename=book.epub"])
        ])
        let result = try await OPDSClient.download(
            url: URL(string: "https://opds.compatibility.test/download/42")!,
            expectedExtensions: ["epub"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
    }

    func testDownloadRejectsAResponseFormatThatConflictsWithTheAcquisitionType() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/download/42": .init(type: "application/pdf", body: Data("%PDF-1.7".utf8))
        ])
        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://opds.compatibility.test/download/42")!,
                mediaType: "application/epub+zip", expectedExtensions: ["epub", "pdf"], session: session
            )
            XCTFail("A PDF response must not be accepted for a link advertised as an EPUB")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testUnknownFilenameSuffixDoesNotOverrideConsistentEPUBMediaTypes() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let bytes = Data([0x50, 0x4b, 0x03, 0x04])
        OPDSCompatibilityProtocol.install([
            "/download/42": .init(type: "application/epub+zip", body: bytes, headers: ["Content-Disposition": "attachment; filename=\"The.Book\""])
        ])
        let result = try await OPDSClient.download(
            url: URL(string: "https://opds.compatibility.test/download/42")!,
            mediaType: "application/epub+zip", expectedExtensions: ["epub"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
        XCTAssertEqual(result.data, bytes)
    }

    func testKnownFilenameFormatConflictingWithEPUBMediaTypesIsRejected() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/download/42": .init(type: "application/epub+zip", body: Data([0x50, 0x4b, 0x03, 0x04]), headers: ["Content-Disposition": "attachment; filename=book.pdf"])
        ])
        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://opds.compatibility.test/download/42")!,
                mediaType: "application/epub+zip", expectedExtensions: ["epub", "pdf"], session: session
            )
            XCTFail("A known PDF filename must conflict with declared EPUB metadata")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testUnknownURLSuffixCanBeIdentifiedByTheEPUBResponse() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/download/The.Book": .init(type: "application/epub+zip", body: Data([0x50, 0x4b, 0x03, 0x04]))
        ])
        let result = try await OPDSClient.download(
            url: URL(string: "https://opds.compatibility.test/download/The.Book")!,
            expectedExtensions: ["epub"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
    }

    func testKnownURLFormatConflictingWithEPUBMediaTypesIsRejected() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/book.pdf": .init(type: "application/epub+zip", body: Data([0x50, 0x4b, 0x03, 0x04]))
        ])
        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://opds.compatibility.test/book.pdf")!,
                mediaType: "application/epub+zip", expectedExtensions: ["epub"], session: session
            )
            XCTFail("A known PDF route must conflict with the EPUB metadata even if PDF is not an expected import format")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testDownloadRejectsAnUnsupportedFormatWithoutUsableResponseMetadata() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/book.exe": .init(type: "application/octet-stream", body: Data("MZ".utf8))
        ])
        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://opds.compatibility.test/book.exe")!,
                expectedExtensions: ["epub"], session: session
            )
            XCTFail("An unsupported suffix and generic response must not be imported")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testSupportedAcquisitionSkipsAnUnsupportedFirstFormat() throws {
        let feed = try XCTUnwrap(OPDSFeedParser.parse(data: Data("""
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Library</title><id>library</id>
              <entry><id>42</id><title>Book</title>
                <link rel="http://opds-spec.org/acquisition" type="application/x-mobipocket-ebook" href="/download/42/mobi"/>
                <link rel="http://opds-spec.org/acquisition" type="application/epub+zip" href="/download/42/epub"/>
              </entry>
            </feed>
            """.utf8)))
        let link = OPDSCatalogRules.supportedAcquisitionLink(in: try XCTUnwrap(feed.entries.first), relativeTo: URL(string: "https://opds.compatibility.test/catalog")!)
        XCTAssertEqual(link?.href, "/download/42/epub")
    }

    func testGenericExtensionlessAcquisitionReachesResponseFormatValidation() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let bytes = Data([0x50, 0x4b, 0x03, 0x04])
        OPDSCompatibilityProtocol.install([
            "/catalog": .init(type: "application/atom+xml", body: Data("""
                <feed xmlns="http://www.w3.org/2005/Atom"><title>Library</title><id>library</id>
                  <entry><id>42</id><title>Book</title>
                    <link rel="http://opds-spec.org/acquisition" type="application/octet-stream" href="/download/42"/>
                  </entry>
                </feed>
                """.utf8)),
            "/download/42": .init(type: "application/epub+zip", body: bytes)
        ])

        let feedURL = URL(string: "https://opds.compatibility.test/catalog")!
        let feed = try await OPDSClient.fetchFeed(url: feedURL, session: session)
        let link = try XCTUnwrap(OPDSCatalogRules.supportedAcquisitionLink(in: try XCTUnwrap(feed.entries.first), relativeTo: feedURL))
        let result = try await OPDSClient.download(url: try XCTUnwrap(link.absolute(relativeTo: feedURL)),
            mediaType: link.mediaType, expectedExtensions: OPDSCatalogRules.supportedExtensions, session: session)
        XCTAssertEqual(result.extension, "epub")
        XCTAssertEqual(result.data, bytes)
        XCTAssertEqual(OPDSCompatibilityProtocol.requests.last?.url?.path, "/download/42")
    }

    func testKnownSupportedFormatTakesPriorityOverAnUnidentifiedGenericAcquisition() throws {
        let feed = try XCTUnwrap(OPDSFeedParser.parse(data: Data("""
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Library</title><id>library</id>
              <entry><id>42</id><title>Book</title>
                <link rel="http://opds-spec.org/acquisition" type="application/x-mobipocket-ebook" href="/download/42/mobi"/>
                <link rel="http://opds-spec.org/acquisition" type="application/octet-stream" href="/download/42"/>
                <link rel="http://opds-spec.org/acquisition" type="application/epub+zip" href="/download/42/epub"/>
              </entry>
            </feed>
            """.utf8)))
        let link = OPDSCatalogRules.supportedAcquisitionLink(in: try XCTUnwrap(feed.entries.first), relativeTo: URL(string: "https://opds.compatibility.test/catalog")!)
        XCTAssertEqual(link?.href, "/download/42/epub")
    }

    func testGenericAcquisitionStillRejectsAnHTMLDownloadResponse() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/download/42": .init(type: "text/html", body: Data("<html>Sign in</html>".utf8))
        ])
        let entry = OPDSEntry(id: "42", title: "Book", subtitle: "", links: [
            OPDSLink(href: "/download/42", relation: .acquisition, mediaType: "application/octet-stream", title: nil)
        ], updated: nil)
        let feedURL = URL(string: "https://opds.compatibility.test/catalog")!
        let link = try XCTUnwrap(OPDSCatalogRules.supportedAcquisitionLink(in: entry, relativeTo: feedURL))
        do {
            _ = try await OPDSClient.download(url: try XCTUnwrap(link.absolute(relativeTo: feedURL)),
                mediaType: link.mediaType, expectedExtensions: OPDSCatalogRules.supportedExtensions, session: session)
            XCTFail("An offered generic acquisition must still pass response format validation")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }

    func testOpenSearchDescriptionOnAnotherOriginDoesNotReceiveCatalogCredentials() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/protected": .init(type: "application/atom+xml", body: Data("""
                <feed xmlns="http://www.w3.org/2005/Atom"><title>Protected</title><id>protected</id>
                  <link rel="search" type="application/opensearchdescription+xml" href="https://external.compatibility.test/search.xml"/>
                </feed>
                """.utf8)),
            "/search.xml": .init(type: "application/opensearchdescription+xml", body: Data("""
                <OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
                  <Url type="application/atom+xml;profile=opds-catalog;kind=acquisition" template="/results?q={searchTerms}"/>
                </OpenSearchDescription>
                """.utf8))
        ])
        let feed = try await OPDSClient.fetchFeed(
            url: URL(string: "https://opds.compatibility.test/protected")!,
            username: "reader", password: "secret", session: session
        )
        XCTAssertEqual(feed.searchTemplate, "https://external.compatibility.test/results?q={searchTerms}")
        XCTAssertEqual(OPDSCompatibilityProtocol.requests.count, 2)
        XCTAssertEqual(OPDSCompatibilityProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"), "Basic cmVhZGVyOnNlY3JldA==")
        XCTAssertNil(OPDSCompatibilityProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"))
    }

    func testDownloadOnAnotherOriginDoesNotReceiveCatalogCredentials() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OPDSCompatibilityProtocol.install([
            "/book.epub": .init(type: "application/epub+zip", body: Data([0x50, 0x4b, 0x03, 0x04]))
        ])
        let result = try await OPDSClient.download(
            url: URL(string: "https://external.compatibility.test/book.epub")!,
            username: "reader", password: "secret", credentialOrigin: URL(string: "https://opds.compatibility.test/catalog")!,
            mediaType: "application/epub+zip", expectedExtensions: ["epub"], session: session
        )
        XCTAssertEqual(result.extension, "epub")
        XCTAssertNil(OPDSCompatibilityProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testSameOriginRedirectRestoresTheOriginalAuthorizationAfterSystemHeaderRemoval() async throws {
        for target in [
            "https://opds.compatibility.test/canonical/catalog.xml",
            "https://opds.compatibility.test:443/canonical/catalog.xml"
        ] {
            let result = await redirectedRequest(to: target, existingAuthorization: nil)
            let redirected = try XCTUnwrap(result)
            XCTAssertEqual(redirected.value(forHTTPHeaderField: "Authorization"), "Basic cmVhZGVyOnNlY3JldA==")
        }
    }

    func testRedirectToAnotherHostPortOrHTTPRemovesAuthorization() async throws {
        for target in [
            "https://external.compatibility.test/catalog",
            "https://opds.compatibility.test:8443/catalog",
            "http://opds.compatibility.test/catalog"
        ] {
            let result = await redirectedRequest(to: target, existingAuthorization: "Basic cmVhZGVyOnNlY3JldA==")
            let redirected = try XCTUnwrap(result)
            XCTAssertNil(redirected.value(forHTTPHeaderField: "Authorization"))
        }
    }

    func testRedirectDoesNotAddCredentialsMissingFromTheInitialRequest() async throws {
        let result = await redirectedRequest(to: "https://opds.compatibility.test/catalog",
            existingAuthorization: nil, originalAuthorization: nil)
        XCTAssertNil(try XCTUnwrap(result).value(forHTTPHeaderField: "Authorization"))
    }

    func testCredentialsRoundTripUsesTheCatalogIDAndSurvivesCatalogReload() throws {
        let suite = "opds.credentials." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = OPDSCatalog(name: "Protected", url: URL(string: "https://opds.compatibility.test/catalog")!, hasCredentials: true)
        defer { KeychainHelper.save("", account: catalog.keychainAccount) }
        try OPDSCredentials(username: "reader", password: "secret").save(for: catalog)
        OPDSCatalogStore(defaults: defaults).add(catalog)
        let reloaded = try XCTUnwrap(OPDSCatalogStore(defaults: defaults).catalogs.first)
        let credentials = try XCTUnwrap(OPDSCredentials.read(for: reloaded))
        XCTAssertEqual(credentials.username, "reader")
        XCTAssertEqual(credentials.password, "secret")
        let stored = KeychainHelper.read(account: catalog.keychainAccount)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(stored.stringValue.utf8)) as? [String: String], ["username": "reader", "password": "secret"])
    }

    func testSearchTermsCannotInjectAdditionalQueryParameters() {
        let url = OPDSCatalogRules.searchURL(
            template: "/search?q={searchTerms}", terms: "title&admin=true+#fragment",
            relativeTo: URL(string: "https://opds.compatibility.test/opds")!
        )
        XCTAssertEqual(url?.absoluteString, "https://opds.compatibility.test/search?q=title%26admin%3Dtrue%2B%23fragment")
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OPDSCompatibilityProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func redirectedRequest(to target: String, existingAuthorization: String?,
                                   originalAuthorization: String? = "Basic cmVhZGVyOnNlY3JldA==") async -> URLRequest? {
        let origin = URL(string: "https://opds.compatibility.test/catalog")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let delegate = OPDSRedirectDelegate(credentialOrigin: origin, authorization: originalAuthorization)
        var request = URLRequest(url: URL(string: target)!)
        request.setValue(existingAuthorization, forHTTPHeaderField: "Authorization")
        let task = session.dataTask(with: origin)
        let response = HTTPURLResponse(url: origin, statusCode: 302, httpVersion: nil, headerFields: nil)!
        return await withCheckedContinuation { continuation in
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) {
                continuation.resume(returning: $0)
            }
        }
    }
}

private final class OPDSCompatibilityProtocol: URLProtocol, @unchecked Sendable {
    struct Response {
        let type: String
        let body: Data
        var headers: [String: String] = [:]
        var responseURL: URL? = nil
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [String: Response] = [:]
    nonisolated(unsafe) private static var captured: [URLRequest] = []
    static var requests: [URLRequest] { lock.withLock { captured } }
    static func install(_ fixtures: [String: Response]) {
        lock.withLock { responses = fixtures; captured = [] }
    }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".compatibility.test") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock { Self.captured.append(request) }
        guard let url = request.url, let fixture = Self.lock.withLock({ Self.responses[url.path] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        var headers = fixture.headers
        headers["Content-Type"] = fixture.type
        let response = HTTPURLResponse(url: fixture.responseURL ?? url, statusCode: 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: fixture.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
