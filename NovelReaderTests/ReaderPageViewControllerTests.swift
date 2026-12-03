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
}
