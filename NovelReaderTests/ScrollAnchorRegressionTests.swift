import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ScrollAnchorRegressionTests: XCTestCase {
    func testPartiallyVisibleLongParagraphUpdatesAndPersistsReadingPosition() async throws {
        let prefix = (0..<20).map { "第\($0)段灯火照见纸页，风过长安城。" }.joined(separator: "\n")
        let longParagraph = String(repeating: "这一整段比视口高得多，仍然需要保存阅读位置。", count: 90)
        let fixture = try AuditScrollReaderFixture(body: prefix + "\n" + longParagraph + "\n尾段。")
        defer { fixture.cleanup() }
        var ready = false
        let (window, host) = try fixture.hostReader { ready = true }
        defer { window.isHidden = true; window.rootViewController = nil }
        let loaded = await eventually { ready && fixture.vm.pendingVerticalScrollAnchor == nil && self.readerScrollView(in: host.view) != nil }
        XCTAssertTrue(loaded)
        let scroll = try XCTUnwrap(readerScrollView(in: host.view))
        // In iOS 27 LazyVStack, offscreen paragraph 20 is estimated at average row height until scrolled near the viewport.
        if scroll.contentSize.height <= scroll.bounds.height * 4 {
            scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
            host.view.layoutIfNeeded()
        }
        let materialized = await eventually { scroll.contentSize.height > scroll.bounds.height * 4 }
        XCTAssertTrue(materialized, "Paragraph 20 must expand contentSize well beyond viewport height once materialized")
        let longParagraphPage = try XCTUnwrap(fixture.vm.pageIndex(containingParagraph: 20))
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height * 0.6), animated: false)
        host.view.layoutIfNeeded()
        let updated = await eventually { fixture.vm.currentCharOffset > 0 && fixture.vm.currentPageIndex == longParagraphPage }
        XCTAssertTrue(updated, "A paragraph taller than the viewport can never reach full visibility")
        fixture.vm.flushProgressSave()
        XCTAssertGreaterThan(fixture.book.currentCharOffset, 0)
        XCTAssertEqual(fixture.vm.currentPageIndex, longParagraphPage)
    }

    func testVisibleParagraphSetTracksTheTopParagraphAndRejectsOldRenders() {
        var visibility = ReaderVerticalParagraphVisibility()
        let oldToken = UUID()
        let token = UUID()
        XCTAssertEqual(visibility.update(paragraphIndex: 7, isVisible: true, renderToken: token, currentRenderToken: token), 7)
        XCTAssertEqual(visibility.update(paragraphIndex: 4, isVisible: true, renderToken: token, currentRenderToken: token), 4)
        XCTAssertEqual(visibility.update(paragraphIndex: 8, isVisible: true, renderToken: token, currentRenderToken: token), 4)
        XCTAssertEqual(visibility.update(paragraphIndex: 4, isVisible: false, renderToken: token, currentRenderToken: token), 7)
        XCTAssertNil(visibility.update(paragraphIndex: 0, isVisible: true, renderToken: oldToken, currentRenderToken: token))
        XCTAssertEqual(visibility.firstVisibleParagraph, 7)
        XCTAssertEqual(visibility.update(paragraphIndex: 1, isVisible: true, renderToken: oldToken, currentRenderToken: oldToken), 1)
        XCTAssertEqual(visibility.visibleParagraphs, [1], "A new chapter/render must clear the old visible set")
        XCTAssertNil(visibility.update(paragraphIndex: 1, isVisible: false, renderToken: oldToken, currentRenderToken: oldToken))
    }

    func testVisibilityCannotOverwriteAPendingAnchorOrUseAnOldRenderToken() async throws {
        let fixture = try AuditScrollReaderFixture()
        defer { fixture.cleanup() }
        let vm = fixture.vm
        defer { vm.setPrivacyLocked(true) }
        await vm.loadInitialChapter()
        let anchor = try XCTUnwrap(vm.pendingVerticalScrollAnchor)
        vm.updateVerticalReadingPosition(paragraphIndex: 60, renderToken: vm.renderToken)
        XCTAssertEqual(vm.currentCharOffset, 0, "Restoration owns the position until its scroll anchor is applied")
        vm.didApplyVerticalScrollAnchor(anchor)
        vm.updateVerticalReadingPosition(paragraphIndex: 60, renderToken: UUID())
        XCTAssertEqual(vm.currentCharOffset, 0)
        vm.updateVerticalReadingPosition(paragraphIndex: 60, renderToken: vm.renderToken)
        XCTAssertGreaterThan(vm.currentCharOffset, 0)
    }

    func testSearchingForTheEndOfTheChapterMustScrollToTheResult() async throws {
        let fixture = try AuditScrollReaderFixture()
        defer { fixture.cleanup() }
        var ready = false
        let (window, host) = try fixture.hostReader { ready = true }
        defer { window.isHidden = true; window.rootViewController = nil }
        let readerReady = await eventually { ready && fixture.vm.errorMessage == nil && !fixture.vm.currentChapterText.isEmpty }
        XCTAssertTrue(readerReady, "The production ReaderView must finish loading")
        let laidOut = await eventually { self.readerScrollView(in: host.view).map { $0.contentSize.height > $0.bounds.height * 3 } == true }
        XCTAssertTrue(laidOut, "The chapter must be substantially taller than the reader viewport")
        let scroll = try XCTUnwrap(readerScrollView(in: host.view))
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        let match = try XCTUnwrap(ChapterBodyText.searchMatches(
            chapterIndex: 0, chapterTitle: fixture.chapter.title, content: fixture.body,
            needle: "UNIQUE-TAIL-SEARCH-TARGET"
        ).first)
        XCTAssertGreaterThan(match.bodyParagraphIndex, 60)

        // This is the actual callback invoked when the user selects a search result.
        await fixture.vm.loadSearchMatch(match)
        XCTAssertGreaterThan(fixture.vm.currentCharOffset, 0, "Control: the view model found the end-of-chapter result")
        try await Task.sleep(for: .milliseconds(600))
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.contentOffset.y, scroll.bounds.height / 2, "The scroll reader must move its viewport to the selected distant result")
    }

    func testScrollingDownMustUpdateAndPersistTheReadingPosition() async throws {
        let fixture = try AuditScrollReaderFixture()
        defer { fixture.cleanup() }
        var ready = false
        let (window, host) = try fixture.hostReader { ready = true }
        defer { window.isHidden = true; window.rootViewController = nil }
        let readerReady = await eventually { ready && fixture.vm.errorMessage == nil && !fixture.vm.currentChapterText.isEmpty }
        XCTAssertTrue(readerReady)
        let laidOut = await eventually { self.readerScrollView(in: host.view).map { $0.contentSize.height > $0.bounds.height * 3 } == true }
        XCTAssertTrue(laidOut)
        let scroll = try XCTUnwrap(readerScrollView(in: host.view))
        XCTAssertEqual(fixture.vm.currentCharOffset, 0)
        let targetY = min(
            scroll.contentSize.height * 0.65,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        )
        scroll.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertGreaterThan(scroll.contentOffset.y, scroll.bounds.height, "Control: the production scroll view did move well beyond the first screen")
        fixture.vm.flushProgressSave()
        XCTAssertGreaterThan(fixture.vm.currentCharOffset, 0, "Scrolling visible body paragraphs must advance the reading anchor")
        XCTAssertGreaterThan(fixture.book.currentCharOffset, 0, "Leaving or backgrounding must save the scrolled reading anchor")
    }

    func testCleanedParagraphsAndParagraphPageMapCacheHitAndInvalidation() async throws {
        let ch0Body = (0..<40).map { "第一章第\($0)段，灯火照见纸页，风过长安城。" }.joined(separator: "\n")
        let ch1Body = (0..<35).map { "第二章第\($0)段，雨打青石巷，书声渐远。" }.joined(separator: "\n")
        let fixture = try AuditScrollReaderFixture(body: ch0Body)
        defer { fixture.cleanup() }

        let chapter1 = Chapter(index: 1, title: "第二章 缓存失效验证", cachedContent: ch1Body, book: fixture.book)
        fixture.context.insert(chapter1)
        fixture.book.chapters.append(chapter1)
        fixture.book.totalChapters = 2
        try fixture.context.save()

        let vm = ReaderViewModel(
            book: fixture.book,
            modelContext: fixture.context,
            settings: fixture.settings,
            chapterResolver: { chapter in
                ParsedStructuredChapter(
                    plainText: chapter.index == 0 ? ch0Body : ch1Body,
                    comments: .empty
                )
            }
        )
        defer { vm.setPrivacyLocked(true) }

        await vm.loadChapter(at: 0)
        let firstCleaned = vm.cleanedParagraphs
        XCTAssertEqual(firstCleaned.count, 40)
        XCTAssertEqual(firstCleaned.first, "第一章第0段，灯火照见纸页，风过长安城。")
        // Repeated access hits cache and returns identical paragraphs.
        XCTAssertEqual(vm.cleanedParagraphs, firstCleaned)

        // Verify cached pageIndex(containingParagraph:) matches direct scan across all paragraphs.
        XCTAssertGreaterThan(vm.pageSlices.count, 1)
        let pageForFirst = try XCTUnwrap(vm.pageIndex(containingParagraph: 0))
        let pageForLast = try XCTUnwrap(vm.pageIndex(containingParagraph: 39))
        XCTAssertEqual(pageForFirst, 0)
        XCTAssertGreaterThanOrEqual(pageForLast, pageForFirst)
        XCTAssertEqual(vm.pageIndex(containingParagraph: 39), pageForLast)
        XCTAssertNil(vm.pageIndex(containingParagraph: 999))

        // Switching chapter invalidates both cleanedParagraphs and renderToken-keyed page map.
        let previousToken = vm.renderToken
        await vm.loadChapter(at: 1)
        XCTAssertNotEqual(vm.renderToken, previousToken)
        let secondCleaned = vm.cleanedParagraphs
        XCTAssertEqual(secondCleaned.count, 35)
        XCTAssertEqual(secondCleaned.first, "第二章第0段，雨打青石巷，书声渐远。")
        XCTAssertEqual(vm.pageIndex(containingParagraph: 0), 0)
        XCTAssertNotNil(vm.pageIndex(containingParagraph: 34))
        XCTAssertNil(vm.pageIndex(containingParagraph: 39))

        // Direct text mutation also invalidates cleanedParagraphs cache immediately.
        vm.currentChapterText = "单段更新文本A\n单段更新文本B"
        XCTAssertEqual(vm.cleanedParagraphs, ["单段更新文本A", "单段更新文本B"])
    }

    private func eventually(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return predicate()
    }

    private func readerScrollView(in view: UIView) -> UIScrollView? {
        descendants(of: view).compactMap { $0 as? UIScrollView }
            .max { $0.contentSize.height < $1.contentSize.height }
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

@MainActor
private final class AuditScrollReaderFixture {
    let suite = "ScrollAnchorRegressionTests.\(UUID().uuidString)"
    let storage = FileManager.default.temporaryDirectory.appendingPathComponent("nr-audit-scroll-\(UUID().uuidString)", isDirectory: true)
    let defaults: UserDefaults
    let manager: ThemeManager
    let settings: ReaderSettingsStore
    let api: CustomAPIConfigStore
    let tts: TTSPlayer
    let models: ModelContainer
    let context: ModelContext
    let book: Book
    let chapter: Chapter
    let body: String
    let vm: ReaderViewModel

    init(body customBody: String? = nil) throws {
        defaults = UserDefaults(suiteName: suite)!
        manager = ThemeManager(defaults: defaults, storageDirectory: storage)
        settings = ReaderSettingsStore(defaults: defaults, themeManager: manager)
        settings.pageTurnMode = .vertical
        settings.keepScreenAwake = false
        settings.hideStatusBarWhileReading = false
        api = CustomAPIConfigStore(defaults: defaults)
        tts = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
        models = try ModelContainer(
            for: Book.self, Chapter.self, Bookmark.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(models)
        body = customBody ?? ((0..<80).map { "第\($0)段，灯火落在书页上，窗外的风掠过长安城。阅读会继续向下展开，位置应当随之保存。" }.joined(separator: "\n")
            + "\nUNIQUE-TAIL-SEARCH-TARGET 全章最后一段。")
        book = Book(title: "滚动定位测试", sourceType: .localTXT, totalChapters: 1)
        context.insert(book)
        chapter = Chapter(index: 0, title: "第一章 滚动定位", cachedContent: body, book: book)
        context.insert(chapter)
        book.chapters = [chapter]
        try context.save()
        let rawBody = body
        vm = ReaderViewModel(
            book: book, modelContext: context, settings: settings,
            chapterResolver: { _ in ParsedStructuredChapter(plainText: rawBody, comments: .empty) }
        )
        vm.deferIntraChapterPersistence = true
    }

    func hostReader(onReady: @escaping @MainActor () -> Void) throws -> (UIWindow, UIViewController) {
        let root = ReaderView(book: book, initialPresentation: .body, viewModel: vm, onReaderReady: onReady)
            .environment(settings).environment(manager).environment(api).environment(tts)
            .modelContainer(models)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: storage)
    }
}
