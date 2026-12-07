import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Guards the "turning past the last page used to snap instead of curl" regression.
/// Both engines must produce at least one intermediate frame when crossing a chapter boundary,
/// and the chapter must still be requested exactly once.
@MainActor
final class ReaderChapterTurnAnimationTests: XCTestCase {
    private let size = CGSize(width: 390, height: 844)

    private func makeConfig() -> ReaderTypographyConfig {
        ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 58,
            verticalInsetBottom: 46,
            theme: .paper
        )
    }

    private func makeChapters() -> (NSAttributedString, [PageSlice], NSAttributedString, [PageSlice]) {
        let config = makeConfig()
        let first = Array(repeating: "第一章正文内容甲甲甲甲甲甲甲甲甲甲甲甲甲。", count: 80).joined(separator: "\n")
        let second = Array(repeating: "第二章正文内容乙乙乙乙乙乙乙乙乙乙乙乙乙。", count: 80).joined(separator: "\n")
        let attrA = TextPaginator.buildAttributedChapter(title: "第一章", content: first, config: config)
        let attrB = TextPaginator.buildAttributedChapter(title: "第二章", content: second, config: config)
        return (
            attrA,
            TextPaginator.paginate(attributedText: attrA, pageSize: size, config: config),
            attrB,
            TextPaginator.paginate(attributedText: attrB, pageSize: size, config: config)
        )
    }

    /// Screenshots the window once and returns its raw pixels.
    private func snapshot(_ window: UIWindow) -> [UInt8] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data,
              let pointer = CFDataGetBytePtr(data) else { return [] }
        return Array(UnsafeBufferPointer(start: pointer, count: CFDataGetLength(data)))
    }

    /// Fraction of pixels that differ noticeably between two snapshots.
    private func changedPixelRatio(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return -1 }
        var changed = 0
        for index in stride(from: 0, to: lhs.count, by: 4) where abs(Int(lhs[index]) - Int(rhs[index])) > 8 {
            changed += 1
        }
        return Double(changed) / Double(lhs.count / 4)
    }

    private func makeWindow() throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        return window
    }

    func testCurlTurningPastLastPageAnimatesIntoNextChapter() async throws {
        let config = makeConfig()
        let (attrA, slicesA, attrB, slicesB) = makeChapters()
        let lastPage = slicesA.count - 1
        let tokenA = UUID()
        let tokenB = UUID()
        var chapterRequests = 0

        func makeRepresentable(page: Int, token: UUID, attr: NSAttributedString, slices: [PageSlice], title: String) -> ReaderPageViewControllerRepresentable {
            ReaderPageViewControllerRepresentable(
                transitionStyle: .pageCurl,
                bookTitle: "测试书",
                chapterTitle: title,
                chapterProgressText: "10%",
                fullAttributedText: attr,
                slices: slices,
                currentPageIndex: page,
                config: config,
                renderToken: token,
                hasPreviousChapter: true,
                hasNextChapter: true,
                onPageChanged: { _ in },
                onRequestNextChapter: { chapterRequests += 1 },
                onRequestPreviousChapter: { chapterRequests += 1 },
                onToggleHUD: {}
            )
        }

        var representable = makeRepresentable(page: lastPage, token: tokenA, attr: attrA, slices: slicesA, title: "第一章")
        let coordinator = representable.makeCoordinator()
        coordinator.lastRenderToken = tokenA
        coordinator.lastDisplayedPage = lastPage
        coordinator.lastObservedSwiftUIPage = lastPage

        let pageViewController = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pageViewController.dataSource = coordinator
        pageViewController.delegate = coordinator
        pageViewController.isDoubleSided = true
        coordinator.pageViewController = pageViewController

        let window = try makeWindow()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.rootViewController = pageViewController
        window.makeKeyAndVisible()
        pageViewController.view.frame = window.bounds
        pageViewController.view.layoutIfNeeded()
        pageViewController.setViewControllers([coordinator.makePageVC(at: lastPage)], direction: .forward, animated: false)
        try await Task.sleep(for: .milliseconds(350))

        // Exactly what a right-side tap does while sitting on the last page.
        coordinator.goToNextPage()
        try await Task.sleep(for: .milliseconds(100))
        let midFlight = snapshot(window)
        try await Task.sleep(for: .milliseconds(800))
        let settled = snapshot(window)

        XCTAssertGreaterThan(
            changedPixelRatio(midFlight, settled), 0.010,
            "Turning past the last page must curl into the next chapter instead of snapping"
        )
        XCTAssertEqual(chapterRequests, 1, "The next chapter must be requested exactly once")

        // The chapter then arrives through SwiftUI with a brand-new render token.
        representable = makeRepresentable(page: 0, token: tokenB, attr: attrB, slices: slicesB, title: "第二章")
        coordinator.parent = representable
        coordinator.syncFromSwiftUI(page: 0, token: tokenB)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(coordinator.lastDisplayedPage, 0)
        XCTAssertEqual(coordinator.isTransitioning, false)
        XCTAssertEqual(chapterRequests, 1, "Handing the chapter over must not request it again")
    }

    func testCustomContainerTurningPastLastPageAnimates() async throws {
        let config = makeConfig()
        let (attrA, slicesA, _, _) = makeChapters()
        let lastPage = slicesA.count - 1
        let token = UUID()

        func makeState(page: Int) -> InteractiveReaderPageRepresentable {
            InteractiveReaderPageRepresentable(
                pageTurnMode: .cover,
                bookTitle: "测试书",
                chapterTitle: "第一章",
                chapterProgressText: "10%",
                fullAttributedText: attrA,
                slices: slicesA,
                currentPageIndex: page,
                config: config,
                renderToken: token,
                hasPreviousChapter: true,
                hasNextChapter: true,
                onPageChanged: { _ in },
                onRequestNextChapter: {},
                onRequestPreviousChapter: {},
                onToggleHUD: {}
            )
        }

        let window = try makeWindow()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let container = InteractiveReaderPageContainerController()
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.view.frame = window.bounds
        container.apply(state: makeState(page: lastPage), animatedIfSameChapter: false)
        try await Task.sleep(for: .milliseconds(400))

        container.triggerProgrammaticTurn(direction: .forward)
        try await Task.sleep(for: .milliseconds(100))
        let midFlight = snapshot(window)
        try await Task.sleep(for: .milliseconds(800))
        let settled = snapshot(window)

        XCTAssertGreaterThan(
            changedPixelRatio(midFlight, settled), 0.010,
            "Boundary turn must animate in the interactive container too"
        )
        XCTAssertFalse(container.isTransitioning)
    }
}
