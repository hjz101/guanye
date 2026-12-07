import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class OPDSTests: XCTestCase {

    private let sampleFeed = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
      <title>我的书库</title>
      <id>urn:uuid:opds-root</id>
      <link rel="search" type="application/opensearchdescription+xml" href="/opds/search"/>
      <link rel="next" href="/opds?page=2"/>
      <entry>
        <id>book-1</id>
        <title>三体</title>
        <subtitle>刘慈欣 · 科幻</subtitle>
        <updated>2024-01-01T00:00:00Z</updated>
        <link rel="http://opds-spec.org/acquisition" href="/download/santi.epub" type="application/epub+zip"/>
        <link rel="http://opds-spec.org/image" href="/cover/santi.jpg" type="image/jpeg"/>
      </entry>
      <entry>
        <id>cat-1</id>
        <title>科幻分类</title>
        <link rel="subsection" href="/opds/cat/1" type="application/atom+xml;profile=opds-catalog"/>
      </entry>
    </feed>
    """

    func testParsesFeedTitleEntriesAndLinks() {
        let feed = OPDSFeedParser.parse(data: Data(sampleFeed.utf8))
        XCTAssertNotNil(feed)
        XCTAssertEqual(feed?.title, "我的书库")
        XCTAssertEqual(feed?.entries.count, 2)

        let book = feed?.entries.first
        XCTAssertEqual(book?.title, "三体")
        XCTAssertEqual(book?.subtitle, "刘慈欣 · 科幻")
        XCTAssertEqual(book?.acquisitionLinks.count, 1)
        XCTAssertEqual(book?.acquisitionLinks.first?.href, "/download/santi.epub")
        XCTAssertEqual(book?.thumbnail?.href, "/cover/santi.jpg")

        let category = feed?.entries.last
        XCTAssertEqual(category?.navigationLinks.count, 1)
        XCTAssertEqual(category?.navigationLinks.first?.href, "/opds/cat/1")
    }

    func testParsesFeedLevelOpenSearchAndNext() {
        let feed = OPDSFeedParser.parse(data: Data(sampleFeed.utf8))
        XCTAssertEqual(feed?.searchTemplate, "/opds/search")
        XCTAssertEqual(feed?.nextPage, "/opds?page=2")
    }

    func testRelativeLinkResolution() {
        let feed = OPDSFeedParser.parse(data: Data(sampleFeed.utf8))
        let base = URL(string: "https://nas.local/opds/root")!
        let link = feed?.entries.first?.acquisitionLinks.first
        XCTAssertEqual(link?.absolute(relativeTo: base)?.absoluteString, "https://nas.local/download/santi.epub")
    }

    func testMalformedFeedReturnsNil() {
        XCTAssertNil(OPDSFeedParser.parse(data: Data("<html>not a feed</html>".utf8)))
        XCTAssertNil(OPDSFeedParser.parse(data: Data("".utf8)))
    }

    // MARK: - Security

    func testCredentialsRequireHTTPS() {
        XCTAssertTrue(OPDSCatalogRules.isSafe(
            credentialsURL: URL(string: "https://nas.local/opds")!, hasCredentials: true
        ))
        XCTAssertFalse(OPDSCatalogRules.isSafe(
            credentialsURL: URL(string: "http://nas.local/opds")!, hasCredentials: true
        ))
        // No credentials: plain HTTP is still allowed for browsing.
        XCTAssertTrue(OPDSCatalogRules.isSafe(
            credentialsURL: URL(string: "http://nas.local/opds")!, hasCredentials: false
        ))
    }

    func testCatalogStoreRejectsInsecureCatalogWithCredentials() {
        let suite = "test.opds.store." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = OPDSCatalogStore(defaults: defaults)

        store.add(OPDSCatalog(name: "bad", url: URL(string: "http://nas.local/opds")!, hasCredentials: true))
        XCTAssertTrue(store.catalogs.isEmpty)

        store.add(OPDSCatalog(name: "good", url: URL(string: "https://nas.local/opds")!, hasCredentials: true))
        XCTAssertEqual(store.catalogs.count, 1)

        let reopened = OPDSCatalogStore(defaults: defaults)
        XCTAssertEqual(reopened.catalogs.first?.name, "good")
    }

    func testOpenSearchTemplateSubstitution() {
        let base = URL(string: "https://nas.local/opds")!
        let url = OPDSCatalogRules.searchURL(
            template: "/opds/search?q={searchTerms}", terms: "三体 电子书", relativeTo: base
        )
        XCTAssertEqual(url?.absoluteString, "https://nas.local/opds/search?q=%E4%B8%89%E4%BD%93%20%E7%94%B5%E5%AD%90%E4%B9%A6")
        XCTAssertNil(OPDSCatalogRules.searchURL(template: "/opds/no-template", terms: "x", relativeTo: base))
    }

    func testDownloadRejectsInsecureCredentialsAndBadExtension() async throws {
        do {
            _ = try await OPDSClient.download(
                url: URL(string: "http://nas.local/a.epub")!, username: "u", password: "p",
                expectedExtensions: ["epub"]
            )
            XCTFail("HTTP + credentials must be rejected")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .insecureCredentials)
        }

        do {
            _ = try await OPDSClient.download(
                url: URL(string: "https://nas.local/a.exe")!, expectedExtensions: ["epub"]
            )
            XCTFail("Unexpected extension must be rejected")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .badResponse)
        }
    }
}
