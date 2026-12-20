import SwiftUI
import Testing
@testable import NovelReader

struct Bookshelf3DRingLayoutTests {

    @Test("Seamless 360° wrap works for small and large book counts without dead ends")
    func activeIndexWrapsContinuouslyAcrossRevolutions() {
        for count in [2, 3, 4, 15, 40] {
            #expect(Bookshelf3DRingLayout.activeIndex(scrollPosition: 0, count: count) == 0)
            #expect(Bookshelf3DRingLayout.activeIndex(scrollPosition: CGFloat(count), count: count) == 0)
            #expect(Bookshelf3DRingLayout.activeIndex(scrollPosition: CGFloat(count * 3 + 1), count: count) == 1)
            #expect(Bookshelf3DRingLayout.activeIndex(scrollPosition: -1, count: count) == count - 1)
            #expect(Bookshelf3DRingLayout.activeIndex(scrollPosition: CGFloat(-count), count: count) == 0)
        }
    }

    @Test("No positional or depth seam when crossing from last book back to first book")
    func closedRingIsContinuousAcrossFullLap() {
        let count = 15
        let beforeWrap = Bookshelf3DRingLayout.placements(
            scrollPosition: CGFloat(count) - 0.001,
            totalCount: count,
            stageWidth: 400,
            isFullscreen: true
        )
        let afterWrap = Bookshelf3DRingLayout.placements(
            scrollPosition: 0.001,
            totalCount: count,
            stageWidth: 400,
            isFullscreen: true
        )

        #expect(beforeWrap.count == count)
        #expect(afterWrap.count == count)

        for idx in 0..<count {
            let a = beforeWrap[idx]
            let b = afterWrap[idx]
            #expect(a.bookIndex == idx)
            #expect(b.bookIndex == idx)
            #expect(abs(a.xOffset - b.xOffset) < 0.5)
            #expect(abs(a.yOffset - b.yOffset) < 0.5)
            #expect(abs(a.scale - b.scale) < 0.01)
            #expect(abs(a.opacity - b.opacity) < 0.01)
            #expect(abs(a.zIndex - b.zIndex) < 2.0)
        }

        // Front book is centered and strictly in front of rear books
        let centered = Bookshelf3DRingLayout.placements(
            scrollPosition: 0,
            totalCount: count,
            stageWidth: 400,
            isFullscreen: false
        )
        let front = centered[0]
        let rear = centered[7]
        #expect(front.isCenter)
        #expect(!rear.isCenter)
        #expect(abs(front.xOffset) < 0.01)
        #expect(front.zIndex > rear.zIndex)
        #expect(front.scale > rear.scale)
        #expect(front.yOffset > rear.yOffset)
    }

    @Test("Tapping a neighboring book across the 1/N boundary rotates along shortest arc")
    func shortestTargetAcrossWrapBoundary() {
        // From book 15 (index 14), tapping book 1 (index 0) advances +1 to 15, not -14 to 0.
        let forward = Bookshelf3DRingLayout.shortestTargetScrollPosition(
            forBookIndex: 0,
            from: 14,
            count: 15
        )
        #expect(forward == 15)

        // From book 1 (index 0), tapping book 15 (index 14) steps -1 to -1, not +14 to 14.
        let backward = Bookshelf3DRingLayout.shortestTargetScrollPosition(
            forBookIndex: 14,
            from: 0,
            count: 15
        )
        #expect(backward == -1)
    }

    @Test("Large libraries cap rendered ring slots at 16 with zero-opacity handoff at rear apex")
    func virtualRingCapsViewsAndFadesHandoffInvisibly() {
        let count = 50
        let atBoundary = Bookshelf3DRingLayout.placements(
            scrollPosition: 0.499,
            totalCount: count,
            stageWidth: 400,
            isFullscreen: true
        )

        #expect(atBoundary.count == Bookshelf3DRingLayout.maxVisibleRingSlots)
        let leavingSlot = try! #require(atBoundary.first(where: { $0.slot == -7 }))
        #expect(leavingSlot.opacity == 0.0)

        // Wrapping across index 49 -> 0 still keeps book 0 and book 49 adjacent on the ring
        let wrapView = Bookshelf3DRingLayout.placements(
            scrollPosition: 49.0,
            totalCount: count,
            stageWidth: 400,
            isFullscreen: true
        )
        let book49 = try! #require(wrapView.first(where: { $0.bookIndex == 49 }))
        let book0 = try! #require(wrapView.first(where: { $0.bookIndex == 0 }))
        #expect(book49.isCenter)
        #expect(book0.slot == 50)
        #expect(book0.xOffset > 0)
    }

    @Test("Bookshelf3DSpineCarouselView body stays within SwiftUI 8 KB stack budget")
    func stackBudgetIsSafe() {
        let bodySize = MemoryLayout<Bookshelf3DSpineCarouselView<EmptyView>.Body>.size
        #expect(bodySize < 8192)
    }
}
