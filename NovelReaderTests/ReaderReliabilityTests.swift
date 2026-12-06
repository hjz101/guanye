import SwiftData
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ReaderReliabilityTests: XCTestCase {
    func testColdReaderRestoresSavedChapterAndPageWithoutNetwork() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ReaderRestore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, url: directory.appendingPathComponent("library.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let book = Book(title: "离线恢复样本", sourceType: .customAPI)
        context.insert(book)
        let text = (0..<100).map { "第\($0)段：夜色如水，灯火阑珊，验证离线阅读位置恢复与连续跨章。" }.joined(separator: "\n")
        for index in 0..<3 {
            context.insert(Chapter(index: index, title: "章节\(index)", cachedContent: text, book: book))
        }
        try context.save()
        let suite = "test.reader.restore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        let offlineAPI = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: false, isEnabled: false)
        let reader = ReaderViewModel(book: book, modelContext: context, settings: settings, apiConfigSnapshot: offlineAPI)
        reader.updateViewportSize(CGSize(width: 390, height: 700))
        await reader.loadInitialChapter()
        await reader.goToNextChapter()
        reader.handlePageChanged(to: 2)
        let expectedOffset = reader.currentCharOffset
        XCTAssertGreaterThan(expectedOffset, 0)

        let reopenedContainer = try ModelContainer(for: schema, configurations: [config])
        let reopenedContext = ModelContext(reopenedContainer)
        let restoredBook = try XCTUnwrap(reopenedContext.fetch(FetchDescriptor<Book>()).first)
        let restored = ReaderViewModel(book: restoredBook, modelContext: reopenedContext, settings: settings, apiConfigSnapshot: offlineAPI)
        restored.updateViewportSize(CGSize(width: 390, height: 700))
        await restored.loadInitialChapter()
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(restored.currentChapterIndex, 1)
        XCTAssertEqual(restored.currentPageIndex, 2)
        XCTAssertEqual(restored.currentCharOffset, expectedOffset)
        await restored.goToNextChapter()
        XCTAssertEqual(restored.currentChapterIndex, 2)
        await restored.goToPreviousChapter()
        XCTAssertEqual(restored.currentChapterIndex, 1)
        XCTAssertEqual(restored.currentPageIndex, restored.pageSlices.count - 1)
    }

    func testLongChapterPaginationHasNoGapsAcrossPortraitAndLandscape() {
        let text = (0..<500).map { "第\($0)段😀：长章节验证标点、混合字符和多种视口下的完整分页。" }.joined(separator: "\n")
        for (size, fontSize) in [(CGSize(width: 390, height: 700), CGFloat(18)), (CGSize(width: 740, height: 350), CGFloat(28))] {
            let config = ReaderTypographyConfig(fontFamily: .system, fontSize: fontSize, lineSpacing: 8, paragraphSpacing: 12, horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper)
            let attributed = TextPaginator.buildAttributedChapter(title: "长章节", content: text, config: config)
            let startedAt = Date()
            let slices = TextPaginator.paginate(attributedText: attributed, pageSize: size, config: config)
            let attachment = XCTAttachment(string: "\(Int(size.width))×\(Int(size.height)), \(attributed.length) UTF-16 units, \(slices.count) pages, \(Date().timeIntervalSince(startedAt)) seconds")
            attachment.name = "Pagination baseline"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertGreaterThan(slices.count, 10)
            var position = 0
            for slice in slices {
                XCTAssertEqual(slice.range.location, position)
                XCTAssertGreaterThan(slice.range.length, 0)
                position = NSMaxRange(slice.range)
            }
            XCTAssertEqual(position, attributed.length)
        }
    }
}
