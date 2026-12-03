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
