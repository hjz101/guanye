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
}
