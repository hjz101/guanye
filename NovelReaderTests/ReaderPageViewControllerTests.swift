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
}
