import CoreText
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewReaderInteractionRegressionTests: XCTestCase {
    private let size = CGSize(width: 390, height: 844)

    private func config() -> ReaderTypographyConfig {
        ReaderTypographyConfig(
            fontFamily: .songti, fontSize: 19, lineSpacing: 10, paragraphSpacing: 14,
            horizontalMargin: 22, verticalInsetTop: 58, verticalInsetBottom: 46,
            theme: .paper
        )
    }

    private func payload() -> (NSAttributedString, [PageSlice]) {
        let attr = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: String(repeating: "正文的点击热区应当按用户设置执行动作。\n", count: 180),
            config: config()
        )
        return (attr, TextPaginator.paginate(attributedText: attr, pageSize: size, config: config()))
    }

    private func window(root: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.view.frame = window.bounds
        root.view.layoutIfNeeded()
        return window
    }

    private func nativeState(
        zones: TapZoneConfiguration,
        token: UUID,
        onPage: @escaping (Int) -> Void = { _ in },
        onMenu: @escaping () -> Void = {}
    ) -> ReaderPageViewControllerRepresentable {
        let (attr, slices) = payload()
        return ReaderPageViewControllerRepresentable(
            transitionStyle: .scroll,
            chapterTitle: "第一章", chapterProgressText: "10%",
            fullAttributedText: attr, slices: slices, currentPageIndex: 0,
            config: config(), renderToken: token,
            tapZones: zones,
            onPageChanged: onPage, onRequestNextChapter: {}, onRequestPreviousChapter: {},
            onToggleHUD: onMenu
        )
    }

    private func attachNative(
        _ state: ReaderPageViewControllerRepresentable
    ) throws -> (UIWindow, UIPageViewController, ReaderPageViewControllerRepresentable.Coordinator) {
        let coordinator = state.makeCoordinator()
        let pvc = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        coordinator.pageViewController = pvc
        coordinator.lastRenderToken = state.renderToken
        coordinator.lastDisplayedPage = 0
        coordinator.lastObservedSwiftUIPage = 0
        pvc.dataSource = coordinator
        pvc.delegate = coordinator
        let win = try window(root: pvc)
        pvc.setViewControllers([coordinator.makePageVC(at: 0)], direction: .forward, animated: false)
        pvc.view.layoutIfNeeded()
        return (win, pvc, coordinator)
    }

    func testNativeNoneZoneMustNotOpenTheMenu() throws {
        var menuCalls = 0
        let zones = TapZoneConfiguration(actions: Array(repeating: .none, count: 9)).withMenuGuaranteed
        let state = nativeState(zones: zones, token: UUID(), onMenu: { menuCalls += 1 })
        let (win, pvc, coordinator) = try attachNative(state)
        defer { win.isHidden = true; win.rootViewController = nil }
        let tap = Review2ReaderFixedTap(point: CGPoint(x: 195, y: 422))
        pvc.view.addGestureRecognizer(tap)

        // Same target as the recognizer installed by makeUIViewController. Centre is explicitly .none.
        coordinator.handleTap(tap)
        XCTAssertEqual(menuCalls, 0, "A cell labelled 无动作 must not run the legacy centre-menu fallback")
        XCTAssertEqual(coordinator.lastDisplayedPage, 0)
    }

    func testCustomNoneZoneMustNotOpenTheMenu() throws {
        var menuCalls = 0
        let zones = TapZoneConfiguration(actions: Array(repeating: .none, count: 9)).withMenuGuaranteed
        let (attr, slices) = payload()
        let state = InteractiveReaderPageRepresentable(
            pageTurnMode: .cover,
            chapterTitle: "第一章", chapterProgressText: "10%", fullAttributedText: attr,
            slices: slices, currentPageIndex: 0, config: config(), renderToken: UUID(),
            tapZones: zones,
            onPageChanged: { _ in }, onRequestNextChapter: {}, onRequestPreviousChapter: {},
            onToggleHUD: { menuCalls += 1 }
        )
        let controller = InteractiveReaderPageContainerController()
        let win = try window(root: controller)
        defer { win.isHidden = true; win.rootViewController = nil }
        controller.apply(state: state, animatedIfSameChapter: false)
        let tap = Review2ReaderFixedTap(point: CGPoint(x: 195, y: 422))
        controller.view.addGestureRecognizer(tap)

        // The installed private @objc recognizer target, without editing production access levels.
        _ = controller.perform(NSSelectorFromString("handleTap:"), with: tap)
        XCTAssertEqual(menuCalls, 0, "A cell labelled 无动作 must not run the legacy centre-menu fallback")
        XCTAssertEqual(controller.lastDisplayedPage, 0)
    }

    func testNativeTapDuringAnimationMustUseItsConfiguredDirection() async throws {
        var zones = TapZonePreset.classic.configuration
        zones[1, 2] = .previousPage
        let state = nativeState(zones: zones, token: UUID())
        XCTAssertGreaterThan(state.slices.count, 3)
        let (win, pvc, coordinator) = try attachNative(state)
        defer { win.isHidden = true; win.rootViewController = nil }
        let tap = Review2ReaderFixedTap(point: CGPoint(x: 350, y: 422))
        pvc.view.addGestureRecognizer(tap)

        // First page turn is still animating when the user taps their configured previous-page cell.
        coordinator.goToNextPage()
        XCTAssertTrue(coordinator.isTransitioning)
        coordinator.handleTap(tap)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(30))
            if !coordinator.isTransitioning { break }
        }
        XCTAssertFalse(coordinator.isTransitioning)
        XCTAssertEqual(coordinator.lastDisplayedPage, 0, "The queued action must be previousPage; legacy x > 70% advances to page 2")
    }

    func testNativeCenterNextZoneQueuesItsConfiguredTurnDuringAnimation() async throws {
        var zones = TapZonePreset.classic.configuration
        zones[1, 1] = .nextPage
        let state = nativeState(zones: zones, token: UUID())
        let (win, pvc, coordinator) = try attachNative(state)
        defer { win.isHidden = true; win.rootViewController = nil }
        let tap = Review2ReaderFixedTap(point: CGPoint(x: 195, y: 422))
        pvc.view.addGestureRecognizer(tap)

        coordinator.goToNextPage()
        XCTAssertTrue(coordinator.isTransitioning)
        coordinator.handleTap(tap)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(30))
            if !coordinator.isTransitioning { break }
        }
        XCTAssertFalse(coordinator.isTransitioning)
        XCTAssertEqual(coordinator.lastDisplayedPage, 2, "A configured centre-cell page turn must be queued too")
    }

    func testNativeNonPagingActionsDuringAnimationKeepTheirConfiguredEffects() async throws {
        let cases: [(TapZoneAction, [String])] = [
            (.toggleHUD, ["menu"]),
            (.addBookmark, ["bookmark"]),
            (.toggleTheme, ["theme"]),
            (.showAICompanion, ["ai"]),
            (.brightnessUp, ["brightness:0.05"]),
            (.brightnessDown, ["brightness:-0.05"]),
            (.none, [])
        ]
        for (action, expectedCalls) in cases {
            var calls: [String] = []
            var zones = TapZonePreset.classic.configuration
            zones[1, 2] = action
            var state = nativeState(zones: zones, token: UUID(), onMenu: { calls.append("menu") })
            state.onToggleBookmark = { calls.append("bookmark") }
            state.onToggleTheme = { calls.append("theme") }
            state.onShowAICompanion = { calls.append("ai") }
            state.onChangeBrightness = { calls.append("brightness:\($0)") }
            let (win, pvc, coordinator) = try attachNative(state)
            defer { win.isHidden = true; win.rootViewController = nil }
            let tap = Review2ReaderFixedTap(point: CGPoint(x: 350, y: 422))
            pvc.view.addGestureRecognizer(tap)

            coordinator.goToNextPage()
            XCTAssertTrue(coordinator.isTransitioning)
            coordinator.handleTap(tap)
            XCTAssertEqual(calls, expectedCalls, "\(action) must retain its effect during a page transition")
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(30))
                if !coordinator.isTransitioning { break }
            }
            XCTAssertFalse(coordinator.isTransitioning)
            XCTAssertEqual(coordinator.lastDisplayedPage, 1, "\(action) must not enqueue a page turn")
            XCTAssertEqual(calls, expectedCalls)
        }
    }

    func testSupplementaryHanCharacterUsesTheTappedWordThroughProductionHitTest() throws {
        let text = "A 𠮷野家"
        let cfg = config()
        let attr = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 24)])
        let vc = ReaderPageContentViewController(
            pageIndex: 0, pageCount: 1, chapterTitle: "", chapterProgressText: "",
            pageAttributedText: attr, config: cfg
        )
        vc.view.frame = CGRect(origin: .zero, size: size)
        vc.view.layoutIfNeeded()
        XCTAssertGreaterThan(vc.renderedVisibleStringLength, 0)
        let entry = ReaderPageRenderCache.shared.renderSynchronously(
            cacheKey: nil, attributedText: attr, config: cfg, size: size, scale: 1,
            safeTop: 0, safeBottom: 0, highlightedParagraphIndex: nil,
            paragraphHighlights: [:], ttsSpokenParagraphIndex: nil
        )
        let lines = CTFrameGetLines(entry.ctFrame) as NSArray
        let first = try XCTUnwrap(lines.firstObject) as! CTLine
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(entry.ctFrame, CFRange(location: 0, length: 1), &origin)
        let point = CGPoint(
            x: entry.drawRect.minX + origin.x + CTLineGetOffsetForStringIndex(first, 2, nil) + 1,
            y: entry.safeTop + entry.drawRect.minY + entry.drawRect.height - origin.y
        )
        let index = try XCTUnwrap(vc.characterIndex(at: point))
        XCTAssertEqual(index, 2, "CoreText returns the UTF-16 start of the supplementary Han character")
        let range = ReaderTextSelectionResolver.wordRange(at: index, in: vc.selectionText)
        XCTAssertEqual(
            ReaderTextSelectionResolver.selectedText(in: vc.selectionText, range: range),
            "𠮷野家", "Tapping 𠮷 must not return the preceding unrelated A"
        )
    }

    func testCustomNonPagingTapPreservesQueuedExternalNavigationAndNotificationPolicy() throws {
        for action in [TapZoneAction.none, .toggleHUD, .addBookmark, .toggleTheme, .showAICompanion, .brightnessUp, .brightnessDown] {
            var calls: [String] = []
            var pages: [Int] = []
            var zones = TapZonePreset.classic.configuration
            zones[1, 2] = action
            let (attr, slices) = payload()
            let state = InteractiveReaderPageRepresentable(
                pageTurnMode: .cover, chapterTitle: "第一章", chapterProgressText: "10%",
                fullAttributedText: attr, slices: slices, currentPageIndex: 0, config: config(), renderToken: UUID(),
                tapZones: zones, onPageChanged: { pages.append($0) },
                onRequestNextChapter: {}, onRequestPreviousChapter: {}, onToggleHUD: { calls.append("menu") },
                onToggleBookmark: { calls.append("bookmark") }, onToggleTheme: { calls.append("theme") },
                onShowAICompanion: { calls.append("ai") }, onChangeBrightness: { calls.append("brightness:\($0)") }
            )
            let controller = InteractiveReaderPageContainerController()
            let win = try window(root: controller)
            defer { win.isHidden = true; win.rootViewController = nil }
            controller.apply(state: state, animatedIfSameChapter: false)
            controller.triggerProgrammaticTurn(direction: .forward, targetPageIndex: 1, notifyPageChanged: false)
            controller.pendingPageIndex = 3
            let target = try XCTUnwrap(controller.activeTransition?.targetVC)
            let tap = Review2ReaderFixedTap(point: CGPoint(x: 350, y: 422))
            controller.view.addGestureRecognizer(tap)

            controller.handleTap(tap)

            XCTAssertEqual(controller.pendingPageIndex, 3, "\(action) must preserve external navigation")
            XCTAssertTrue(controller.activeTransition?.targetVC === target)
            XCTAssertFalse(controller.notifyOnCompletion)
            XCTAssertTrue(pages.isEmpty, "External turns must not emit a user-page callback")
            let expected: [String]
            switch action {
            case .none: expected = []
            case .toggleHUD: expected = ["menu"]
            case .addBookmark: expected = ["bookmark"]
            case .toggleTheme: expected = ["theme"]
            case .showAICompanion: expected = ["ai"]
            case .brightnessUp: expected = ["brightness:0.05"]
            case .brightnessDown: expected = ["brightness:-0.05"]
            default: XCTFail("Unexpected paging action"); expected = []
            }
            XCTAssertEqual(calls, expected)
            controller.finalizeTransition(completed: true, notifyCallback: controller.notifyOnCompletion)
            XCTAssertEqual(controller.lastDisplayedPage, 3)
            XCTAssertTrue(pages.isEmpty)
        }
    }

    func testCustomPagingTapInterruptsExternalAnimationWithoutEmittingItsCallback() throws {
        var pages: [Int] = []
        let (attr, slices) = payload()
        let state = InteractiveReaderPageRepresentable(
            pageTurnMode: .cover, chapterTitle: "第一章", chapterProgressText: "10%",
            fullAttributedText: attr, slices: slices, currentPageIndex: 0, config: config(), renderToken: UUID(),
            onPageChanged: { pages.append($0) }, onRequestNextChapter: {}, onRequestPreviousChapter: {}, onToggleHUD: {}
        )
        let controller = InteractiveReaderPageContainerController()
        let win = try window(root: controller)
        defer { win.isHidden = true; win.rootViewController = nil }
        controller.apply(state: state, animatedIfSameChapter: false)
        controller.triggerProgrammaticTurn(direction: .forward, targetPageIndex: 1, notifyPageChanged: false)
        controller.pendingPageIndex = 3
        let tap = Review2ReaderFixedTap(point: CGPoint(x: 350, y: 422))
        controller.view.addGestureRecognizer(tap)
        controller.handleTap(tap)
        XCTAssertNil(controller.pendingPageIndex)
        XCTAssertTrue(pages.isEmpty)
        XCTAssertEqual(controller.activeTransition?.targetVC.pageIndex, 2)
        controller.finalizeTransition(completed: true, notifyCallback: controller.notifyOnCompletion)
        XCTAssertEqual(pages, [2])
    }
}

@MainActor
private final class Review2ReaderFixedTap: UITapGestureRecognizer {
    let fixedPoint: CGPoint
    init(point: CGPoint) {
        fixedPoint = point
        super.init(target: nil, action: nil)
    }
    override func location(in view: UIView?) -> CGPoint { fixedPoint }
}
