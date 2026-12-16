import UIKit
import XCTest
@testable import NovelReader

final class PageTurnModesAuditFixesTests: XCTestCase {

    func testDoubleTapSuppressedInZeroLatencyModesAndEdgePagingZones() {
        let size = CGSize(width: 390, height: 844)
        let classic = TapZonePreset.classic.configuration

        // Zero-latency & e-ink modes never wait for double-tap anywhere on screen.
        let center = CGPoint(x: 195, y: 422)
        XCTAssertFalse(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: center, in: size, mode: .none, tapZones: classic, tapPagingLayout: .standard
        ))
        XCTAssertFalse(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: center, in: size, mode: .eInkFlash, tapZones: classic, tapPagingLayout: .standard
        ))

        // Animated modes allow double-tap in the center non-paging zone,
        // but suppress it in right/left edge page-turn zones for 0ms tap turns.
        XCTAssertTrue(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: center, in: size, mode: .cover, tapZones: classic, tapPagingLayout: .standard
        ))
        let rightEdge = CGPoint(x: 360, y: 422)
        XCTAssertFalse(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: rightEdge, in: size, mode: .cover, tapZones: classic, tapPagingLayout: .standard
        ))
        let leftEdge = CGPoint(x: 30, y: 422)
        XCTAssertFalse(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: leftEdge, in: size, mode: .curl, tapZones: classic, tapPagingLayout: .standard
        ))
    }

    func testInkSpreadModeMetadataAndOriginGeometry() {
        XCTAssertTrue(PageTurnMode.inkSpread.usesCustomInteractiveContainer)
        XCTAssertFalse(PageTurnMode.inkSpread.isVerticalPaged)
        XCTAssertEqual(PageTurnMode.inkSpread.displayName, "水墨晕染")

        let size = CGSize(width: 400, height: 800)
        // Explicit tap point normalizes and clamps inside [0.04, 0.96]
        let tapOrigin = InkSpreadGeometry.normalizedOrigin(from: CGPoint(x: 300, y: 400), in: size, isForward: true)
        XCTAssertEqual(tapOrigin.x, 0.75, accuracy: 0.001)
        XCTAssertEqual(tapOrigin.y, 0.50, accuracy: 0.001)

        let clampedOrigin = InkSpreadGeometry.normalizedOrigin(from: CGPoint(x: 420, y: -10), in: size, isForward: true)
        XCTAssertEqual(clampedOrigin.x, 0.96, accuracy: 0.001)
        XCTAssertEqual(clampedOrigin.y, 0.04, accuracy: 0.001)

        // Programmatic fallback uses natural reading thumb corners
        let fallbackForward = InkSpreadGeometry.normalizedOrigin(from: nil, in: size, isForward: true)
        XCTAssertEqual(fallbackForward.x, 0.82, accuracy: 0.001)
        let fallbackReverse = InkSpreadGeometry.normalizedOrigin(from: nil, in: size, isForward: false)
        XCTAssertEqual(fallbackReverse.x, 0.18, accuracy: 0.001)

        // Corner distance from center of square (aspect 1.0) is sqrt(0.5)
        let dist = InkSpreadGeometry.maxCornerDistance(from: CGPoint(x: 0.5, y: 0.5), aspect: 1.0)
        XCTAssertEqual(dist, hypot(0.5, 0.5), accuracy: 0.0001)
    }
}
