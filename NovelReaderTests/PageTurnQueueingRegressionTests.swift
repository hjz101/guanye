import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class PageTurnQueueingRegressionTests: XCTestCase {
    func testExternalPageChangesDuringAnAnimationMustKeepTheLastRequestedPage() async throws {
        let suite = "PageTurnQueueingRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        let models = try ModelContainer(
            for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(models)
        let body = String(repeating: "音量键快速翻页时，正文画面应当跟随最后一次请求。\n", count: 100)
        let book = Book(title: "Navigation probe", sourceType: .localTXT, totalChapters: 1)
        context.insert(book)
        let chapter = Chapter(index: 0, title: "Chapter one", cachedContent: body, book: book)
        context.insert(chapter)
        book.chapters = [chapter]
        try context.save()
        let vm = ReaderViewModel(
            book: book, modelContext: context, settings: settings,
            chapterResolver: { _ in ParsedStructuredChapter(plainText: body, comments: .empty) }
        )
        vm.viewportSize = CGSize(width: 390, height: 740)
        vm.deferIntraChapterPersistence = true
        await vm.loadInitialChapter()
        XCTAssertNil(vm.errorMessage)
        XCTAssertGreaterThan(vm.pageSlices.count, 3)
        guard vm.pageSlices.count > 3 else { return }

        func makeState() -> InteractiveReaderPageRepresentable {
            InteractiveReaderPageRepresentable(
                pageTurnMode: .cover, bookTitle: book.title, chapterTitle: vm.currentChapterTitle,
                chapterProgressText: vm.chapterProgressText, fullAttributedText: vm.fullAttributedText,
                slices: vm.pageSlices, currentPageIndex: vm.currentPageIndex,
                config: vm.activeTypographyConfig, renderToken: vm.renderToken,
                onPageChanged: { vm.handlePageChanged(to: $0) },
                onRequestNextChapter: {}, onRequestPreviousChapter: {}, onToggleHUD: {}
            )
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = InteractiveReaderPageContainerController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        controller.apply(state: makeState(), animatedIfSameChapter: false)
        XCTAssertEqual(controller.lastDisplayedPage, 0)

        // These are the production calls made by onVolumeDown, followed by the SwiftUI update.
        await vm.turnPageForward()
        controller.apply(state: makeState(), animatedIfSameChapter: true)
        XCTAssertTrue(controller.isTransitioning)
        await vm.turnPageForward()
        controller.apply(state: makeState(), animatedIfSameChapter: true)
        XCTAssertEqual(vm.currentPageIndex, 2)
        vm.flushProgressSave()
        XCTAssertEqual(book.currentCharOffset, vm.pageSlices[2].range.location)

        for _ in 0..<80 where controller.isTransitioning {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(controller.isTransitioning)
        // An ordinary later SwiftUI rerender should also reconcile the latest desired page.
        controller.apply(state: makeState(), animatedIfSameChapter: true)
        for _ in 0..<80 where controller.isTransitioning {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.lastDisplayedPage, vm.currentPageIndex, "The page shown must match the latest volume-key request and saved progress")
        XCTAssertEqual(controller.currentVC?.pageIndex, 2, "The second requested page must not be silently dropped while the first animation runs")
    }
}
