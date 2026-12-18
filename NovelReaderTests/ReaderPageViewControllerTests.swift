import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ReaderPageViewControllerTests: XCTestCase {
    func testDoubleSidedPageCurlTransitionsDoNotCrash() {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let body = Array(repeating: "测试仿真翻页的正文内容，用于验证双面卷页动画与点击翻页不会产生分裂或异常。", count: 40).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 2)

        let representable = ReaderPageViewControllerRepresentable(
            transitionStyle: .pageCurl,
            chapterTitle: "第一章",
            chapterProgressText: "10.0%",
            fullAttributedText: attr,
            slices: slices,
            currentPageIndex: 0,
            config: config,
            renderToken: UUID(),
            onPageChanged: { _ in },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {}
        )

        let coord = representable.makeCoordinator()
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pvc.dataSource = coord
        pvc.delegate = coord
        pvc.isDoubleSided = true
        pvc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        coord.pageViewController = pvc

        let first = coord.makePageVC(at: 0)
        pvc.setViewControllers([first], direction: .forward, animated: false)
        XCTAssertEqual((pvc.viewControllers?.first as? ReaderPageContentViewController)?.pageIndex, 0)

        // Verify dataSource double-sided sequence: front(0) -> back(0) -> front(1)
        let afterFront = coord.pageViewController(pvc, viewControllerAfter: first)
        XCTAssertTrue(afterFront is ReaderPageBackViewController)
        let afterBack = coord.pageViewController(pvc, viewControllerAfter: afterFront!)
        XCTAssertEqual((afterBack as? ReaderPageContentViewController)?.pageIndex, 1)

        // Verify reverse sequence: front(1) -> back(0) -> front(0)
        let beforeFront1 = coord.pageViewController(pvc, viewControllerBefore: afterBack!)
        XCTAssertTrue(beforeFront1 is ReaderPageBackViewController)
        let beforeBack0 = coord.pageViewController(pvc, viewControllerBefore: beforeFront1!)
        XCTAssertEqual((beforeBack0 as? ReaderPageContentViewController)?.pageIndex, 0)

        // Verify programmatic animated forward & reverse transitions via Coordinator.navigate
        coord.navigate(to: 1, direction: .forward, animated: true)
        XCTAssertEqual(coord.lastDisplayedPage, 1)
        coord.isTransitioning = false
        coord.navigate(to: 0, direction: .reverse, animated: true)
        XCTAssertEqual(coord.lastDisplayedPage, 0)
    }

    func testCurlBackViewFillsBoundsAndCompletedSwipeDiscardsStalePendingNavigation() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .day
        )
        let body = Array(repeating: "仿真翻页背面与尾帧防闪白验证文本，确保页尾与书脊边界完整填充。", count: 40).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 2)

        let token = UUID()
        var reportedPages: [Int] = []
        let representable = ReaderPageViewControllerRepresentable(
            transitionStyle: .pageCurl,
            chapterTitle: "第一章",
            chapterProgressText: "10.0%",
            fullAttributedText: attr,
            slices: slices,
            currentPageIndex: 0,
            config: config,
            renderToken: token,
            onPageChanged: { reportedPages.append($0) },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {}
        )

        let coord = representable.makeCoordinator()
        coord.lastRenderToken = token
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pvc.dataSource = coord
        pvc.delegate = coord
        pvc.isDoubleSided = true
        pvc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        coord.pageViewController = pvc

        let page0 = coord.makePageVC(at: 0)
        pvc.setViewControllers([page0], direction: .forward, animated: false)
        let backVC = try? XCTUnwrap(coord.pageViewController(pvc, viewControllerAfter: page0) as? ReaderPageBackViewController)
        XCTAssertNotNil(backVC)
        if let backVC {
            backVC.view.frame = CGRect(x: 0, y: 0, width: 414, height: 896)
            backVC.view.setNeedsLayout()
            backVC.view.layoutIfNeeded()
            for subview in backVC.view.subviews {
                XCTAssertEqual(subview.bounds.size, backVC.view.bounds.size, "Backface subviews must cover full bounds without edge gaps")
            }
        }

        // Simulate a stale SwiftUI update recording old page 0 while swipe to page 1 is in flight.
        let page1 = coord.makePageVC(at: 1)
        coord.pageViewController(pvc, willTransitionTo: [page1])
        coord.recordDesiredNavigation(page: 0, token: token)
        pvc.setViewControllers([page1], direction: .forward, animated: false)
        coord.pageViewController(pvc, didFinishAnimating: true, previousViewControllers: [page0], transitionCompleted: true)

        XCTAssertEqual(coord.lastDisplayedPage, 1)
        XCTAssertEqual((pvc.viewControllers?.first as? ReaderPageContentViewController)?.pageIndex, 1)
        XCTAssertEqual(reportedPages, [1])
    }

    func testAllTenNewInteractivePageTurnModesTransitionCleanlyForwardAndBack() async throws {
        let customModes = PageTurnMode.allCases.filter(\.usesCustomInteractiveContainer)
        XCTAssertEqual(customModes.count, 12)
        XCTAssertTrue(PageTurnMode.slide.usesCustomInteractiveContainer)
        XCTAssertEqual(PageTurnMode.allCases.count, 14)
        XCTAssertEqual(Set(PageTurnMode.allCases.filter(\.isVerticalPaged)), [.verticalSlide, .verticalCover])

        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "十种翻页方式单元测试正文，验证前翻、回翻、视图清理与变换复位。", count: 40).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 2)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for mode in customModes {
            var reported: [Int] = []
            let token = UUID()
            let state = InteractiveReaderPageRepresentable(
                pageTurnMode: mode,
                bookTitle: "测试书",
                chapterTitle: "第一章",
                chapterProgressText: "10%",
                fullAttributedText: attr,
                slices: slices,
                currentPageIndex: 0,
                config: config,
                renderToken: token,
                hasPreviousChapter: true,
                hasNextChapter: true,
                onPageChanged: { reported.append($0) },
                onRequestNextChapter: {},
                onRequestPreviousChapter: {},
                onToggleHUD: {}
            )
            let container = InteractiveReaderPageContainerController()
            window.rootViewController = container
            window.makeKeyAndVisible()
            container.view.frame = window.bounds
            container.apply(state: state, animatedIfSameChapter: false)
            XCTAssertEqual(container.lastDisplayedPage, 0, "Initial page for \(mode.rawValue)")

            container.triggerProgrammaticTurn(direction: .forward)
            for _ in 0..<40 where container.isTransitioning {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertFalse(container.isTransitioning, "Forward transition must finish for \(mode.rawValue)")
            XCTAssertEqual(container.lastDisplayedPage, 1, "Forward turn should advance to page 1 for \(mode.rawValue)")
            XCTAssertEqual(reported.last, 1, "onPageChanged must fire for \(mode.rawValue)")
            XCTAssertNil(container.currentVC?.view.layer.mask, "Layer mask must be cleared after \(mode.rawValue)")
            XCTAssertEqual(container.currentVC?.view.alpha, 1.0, "Alpha must reset after \(mode.rawValue)")

            container.triggerProgrammaticTurn(direction: .reverse)
            for _ in 0..<40 where container.isTransitioning {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertFalse(container.isTransitioning, "Reverse transition must finish for \(mode.rawValue)")
            XCTAssertEqual(container.lastDisplayedPage, 0, "Reverse turn should return to page 0 for \(mode.rawValue)")
            XCTAssertEqual(reported.last, 0)
            XCTAssertEqual(container.children.count, 1, "Old page VC must be detached after \(mode.rawValue)")
        }
    }

    func testCurlBackImageIsRealBitmapAndStaleSwiftUIEchoesDoNotRevertRapidTurns() throws {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "验证仿真翻页背面位图与快速连翻不回弹测试正文内容。", count: 60).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 3)

        let token = UUID()
        var reported: [Int] = []
        let representable = ReaderPageViewControllerRepresentable(
            transitionStyle: .pageCurl,
            chapterTitle: "第一章",
            chapterProgressText: "10.0%",
            fullAttributedText: attr,
            slices: slices,
            currentPageIndex: 0,
            config: config,
            renderToken: token,
            onPageChanged: { reported.append($0) },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {}
        )

        let coord = representable.makeCoordinator()
        coord.lastRenderToken = token
        coord.lastObservedSwiftUIPage = 0
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pvc.dataSource = coord
        pvc.delegate = coord
        pvc.isDoubleSided = true
        pvc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        coord.pageViewController = pvc

        let page0 = coord.makePageVC(at: 0)
        pvc.setViewControllers([page0], direction: .forward, animated: false)

        // Backface must be a real zero-copy mirrored UIImage embedded in a UIImageView (never blank _UIReplicantView).
        let backImage = try XCTUnwrap(page0.makeMirroredBackImage())
        XCTAssertNotNil(backImage.cgImage)
        XCTAssertEqual(backImage.imageOrientation, .upMirrored)
        XCTAssertGreaterThanOrEqual(backImage.scale, 1.0)
        XCTAssertEqual(backImage.size.width, 390, accuracy: 1.0)
        XCTAssertEqual(backImage.size.height, 844, accuracy: 1.0)
        let backVC = try XCTUnwrap(coord.pageViewController(pvc, viewControllerAfter: page0) as? ReaderPageBackViewController)
        backVC.loadViewIfNeeded()
        XCTAssertTrue(backVC.view.subviews.contains { $0 is UIImageView })

        // Simulate rapid turns 0 -> 1 -> 2 followed by delayed stale SwiftUI echoes (0, then 1).
        let page1 = coord.makePageVC(at: 1)
        pvc.setViewControllers([page1], direction: .forward, animated: false)
        coord.pageViewController(pvc, didFinishAnimating: true, previousViewControllers: [page0], transitionCompleted: true)
        let page2 = coord.makePageVC(at: 2)
        pvc.setViewControllers([page2], direction: .forward, animated: false)
        coord.pageViewController(pvc, didFinishAnimating: true, previousViewControllers: [page1], transitionCompleted: true)

        XCTAssertEqual(coord.lastDisplayedPage, 2)
        XCTAssertEqual(reported, [1, 2])

        // Stale SwiftUI re-render still carrying 0 (unchanged from lastObserved) and delayed echo 1 must NOT revert page 2.
        coord.syncFromSwiftUI(page: 0, token: token)
        XCTAssertEqual(coord.lastDisplayedPage, 2)
        coord.syncFromSwiftUI(page: 1, token: token)
        XCTAssertEqual(coord.lastDisplayedPage, 2)

        // A genuine external jump (e.g. scrubber to page 3) must still work.
        coord.syncFromSwiftUI(page: 3, token: token)
        XCTAssertEqual(coord.lastDisplayedPage, 3)
    }

    func testInteractiveContainerRapidTurnsSnapCleanlyAndIgnoreStaleSwiftUIEchoes() async throws {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "快速连续翻页测试正文，验证中断上一页动画并立刻开启下一页动画不丢失。", count: 60).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 3)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for mode in [PageTurnMode.customCurl, .cover] {
            var reported: [Int] = []
            let token = UUID()
            func makeState(page: Int) -> InteractiveReaderPageRepresentable {
                InteractiveReaderPageRepresentable(
                    pageTurnMode: mode,
                    bookTitle: "测试书",
                    chapterTitle: "第一章",
                    chapterProgressText: "10%",
                    fullAttributedText: attr,
                    slices: slices,
                    currentPageIndex: page,
                    config: config,
                    renderToken: token,
                    hasPreviousChapter: true,
                    hasNextChapter: true,
                    onPageChanged: { reported.append($0) },
                    onRequestNextChapter: {},
                    onRequestPreviousChapter: {},
                    onToggleHUD: {}
                )
            }

            let container = InteractiveReaderPageContainerController()
            window.rootViewController = container
            window.makeKeyAndVisible()
            container.view.frame = window.bounds
            container.apply(state: makeState(page: 0), animatedIfSameChapter: false)

            // Rapidly trigger two forward turns back-to-back before the first finishes.
            container.triggerProgrammaticTurn(direction: .forward)
            XCTAssertTrue(container.isTransitioning)
            container.triggerProgrammaticTurn(direction: .forward)
            XCTAssertTrue(container.isTransitioning)

            for _ in 0..<40 where container.isTransitioning {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertFalse(container.isTransitioning)
            XCTAssertEqual(container.lastDisplayedPage, 2)
            XCTAssertEqual(reported, [1, 2])
            XCTAssertEqual(container.children.count, 1)

            // Delayed SwiftUI echo for page 1 must NOT yank back from page 2.
            container.apply(state: makeState(page: 1), animatedIfSameChapter: true)
            XCTAssertFalse(container.isTransitioning)
            XCTAssertEqual(container.lastDisplayedPage, 2)
        }
    }

    func testBackgroundPageRenderCachePrewarmsNeighborPages() async throws {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "离屏预渲染缓存验证文本，确保相邻页在后台线程提前绘制完成。", count: 60).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 3)

        let token = UUID()
        let size = CGSize(width: 390, height: 844)
        ReaderPageRenderCache.shared.prewarmPages(
            around: 0,
            renderToken: token,
            fullAttributedText: attr,
            slices: slices,
            config: config,
            size: size,
            scale: 2.0,
            safeTop: 59,
            safeBottom: 34,
            paragraphHighlights: [:]
        )

        let expectedKey = try XCTUnwrap(ReaderPageRenderCache.cacheKey(
            renderToken: token,
            pageIndex: 1,
            boundaryRole: .current,
            size: size,
            scale: 2.0,
            safeTop: 59,
            safeBottom: 34,
            highlightedParagraphIndex: nil,
            paragraphHighlightsSignature: ReaderPageRenderCache.paragraphHighlightsSignature([:]),
            ttsSpokenParagraphIndex: nil
        ))
        for _ in 0..<40 where ReaderPageRenderCache.shared.cachedEntry(forKey: expectedKey) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let cached = try XCTUnwrap(ReaderPageRenderCache.shared.cachedEntry(forKey: expectedKey))
        XCTAssertGreaterThan(cached.visibleLength, 0)
        XCTAssertEqual(cached.image.size.width, 390, accuracy: 1.0)
        XCTAssertEqual(cached.image.size.height, 844, accuracy: 1.0)
    }

    func testWillTransitionWatchdogRecoversWhenDidFinishAnimatingIsDropped() async throws {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "手势翻页超时看门狗恢复测试，确认丢回调后不会永久锁死页面。", count: 40).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 2)

        let token = UUID()
        let representable = ReaderPageViewControllerRepresentable(
            transitionStyle: .pageCurl,
            chapterTitle: "第一章",
            chapterProgressText: "10.0%",
            fullAttributedText: attr,
            slices: slices,
            currentPageIndex: 0,
            config: config,
            renderToken: token,
            onPageChanged: { _ in },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {}
        )
        let coord = representable.makeCoordinator()
        coord.lastRenderToken = token
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pvc.dataSource = coord
        pvc.delegate = coord
        pvc.isDoubleSided = true
        pvc.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        coord.pageViewController = pvc
        pvc.setViewControllers([coord.makePageVC(at: 0)], direction: .forward, animated: false)

        // Simulate UIKit starting a swipe/curl transition without ever firing `didFinishAnimating`.
        let page1 = coord.makePageVC(at: 1)
        coord.pageViewController(pvc, willTransitionTo: [page1])
        XCTAssertTrue(coord.isTransitioning)
        coord.recordDesiredNavigation(page: 2, token: token)

        for _ in 0..<80 where coord.isTransitioning {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertFalse(coord.isTransitioning, "Watchdog must clear stuck gesture transitioning state")
        XCTAssertEqual(coord.lastDisplayedPage, 2, "Pending navigation must apply once watchdog unlocks")
    }

    func testInteractiveContainerViewWillDisappearFinalizesActiveTransition() throws {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
        let body = Array(repeating: "自定义翻页容器在页面消失时应当结算过渡动画，避免回页后手势永久失效。", count: 40).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 740), config: config)
        XCTAssertGreaterThan(slices.count, 2)

        let token = UUID()
        let state = InteractiveReaderPageRepresentable(
            pageTurnMode: .cover,
            chapterTitle: "第一章",
            chapterProgressText: "10%",
            fullAttributedText: attr,
            slices: slices,
            currentPageIndex: 0,
            config: config,
            renderToken: token,
            onPageChanged: { _ in },
            onRequestNextChapter: {},
            onRequestPreviousChapter: {},
            onToggleHUD: {}
        )
        let controller = InteractiveReaderPageContainerController()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        controller.apply(state: state, animatedIfSameChapter: false)
        controller.triggerProgrammaticTurn(direction: .forward)
        XCTAssertTrue(controller.isTransitioning)

        controller.viewWillDisappear(false)
        XCTAssertFalse(controller.isTransitioning, "viewWillDisappear must settle activeTransition instead of leaving it stranded")
        XCTAssertEqual(controller.lastDisplayedPage, 1)
    }
}
