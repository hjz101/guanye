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

    @Test("Curved-arc 3D spine layout creates non-flat arc, wave lift, fanning yaw, and seamless wrap")
    func curvedSpineArcGeometryAndLooping() {
        #expect(BookshelfLayoutMode.spine3D.displayName == "立体书脊")
        #expect(BookshelfLayoutMode.kaleidoscope.displayName == "万花筒")
        #expect(BookshelfLayoutMode.spine3D.isInteractiveShowcase)
        #expect(BookshelfLayoutMode.kaleidoscope.isInteractiveShowcase)

        let items = BookshelfCurved3DSpineLayout.placements(scrollPosition: 0, totalCount: 15)
        #expect(items.count == 15)
        let center = try! #require(items.first(where: { $0.slot == 0 }))
        let next = try! #require(items.first(where: { $0.slot == 1 }))
        let farLeft = try! #require(items.first(where: { $0.slot == -5 }))
        let farRight = try! #require(items.first(where: { $0.slot == 5 }))

        #expect(center.isCenter)
        #expect(center.waveLift > 0.99)
        // Adjacent neighbor rides the multi-book Gaussian wave lift
        #expect(next.waveLift > 0.25)
        // Curved arc: center rises highest, far wings drop along curved perspective rail with opposite 3D fanning yaw
        #expect(center.yOffset < farLeft.yOffset)
        #expect(center.yOffset < farRight.yOffset)
        #expect(farRight.yOffset > farLeft.yOffset)
        #expect(farLeft.yawDegrees > 0)
        #expect(farRight.yawDegrees < 0)
        #expect(center.scale > farLeft.scale)

        // Seamless wrapping even for small libraries (count == 2)
        #expect(BookshelfCurved3DSpineLayout.activeIndex(scrollPosition: 2, count: 2) == 0)
        #expect(BookshelfCurved3DSpineLayout.activeIndex(scrollPosition: -1, count: 2) == 1)
    }

    @Test("Both 3D bookshelf views stay within SwiftUI 8 KB stack budget")
    func stackBudgetIsSafe() {
        let spineSize = MemoryLayout<Bookshelf3DSpineCarouselView<EmptyView>.Body>.size
        let kaleidoscopeSize = MemoryLayout<BookshelfKaleidoscopeCarouselView<EmptyView>.Body>.size
        let woodenPlankSize = MemoryLayout<BookshelfWoodenPlankView<EmptyView>.Body>.size
        #expect(spineSize < 8192)
        #expect(kaleidoscopeSize < 8192)
        #expect(woodenPlankSize < 8192)
    }

    @Test("Wooden plank bookshelf mode provides deterministic spine heights and 4-column shelf rows")
    func woodenPlankShelfMetricsAndChunking() {
        #expect(BookshelfLayoutMode.woodenPlank.displayName == "实木书架")
        #expect(!BookshelfLayoutMode.woodenPlank.isInteractiveShowcase)
        #expect(BookshelfLayoutMode.allCases.contains(.woodenPlank))

        let id = UUID()
        let m1 = BookshelfWoodenPlankView<EmptyView>.spineMetrics(for: id, index: 2, isLeaning: false)
        let m2 = BookshelfWoodenPlankView<EmptyView>.spineMetrics(for: id, index: 2, isLeaning: false)
        #expect(m1 == m2)
        #expect(m1.width >= 26 && m1.width <= 34)
        #expect(m1.height >= 116 && m1.height <= 188)

        let leaning = BookshelfWoodenPlankView<EmptyView>.spineMetrics(for: id, index: 10, isLeaning: true)
        #expect(leaning.height <= 138)

        let rows = BookshelfWoodenPlankView<EmptyView>.chunkIntoRows(Array(1...10), columns: 4)
        #expect(rows.count == 3)
        #expect(rows[0] == [1, 2, 3, 4])
        #expect(rows[1] == [5, 6, 7, 8])
        #expect(rows[2] == [9, 10])
    }
}
