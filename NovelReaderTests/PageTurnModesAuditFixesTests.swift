import Metal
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

        // Animated modes allow double-tap in the center non-paging zone when HUD is hidden,
        // suppress it immediately when HUD is visible (0ms HUD dismiss),
        // and suppress it in right/left edge page-turn zones for 0ms tap turns.
        XCTAssertTrue(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: center, in: size, mode: .cover, tapZones: classic, tapPagingLayout: .standard
        ))
        XCTAssertFalse(ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: center, in: size, mode: .cover, tapZones: classic, tapPagingLayout: .standard, isHUDVisible: true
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

        // Zero dead zone on drag start: strictly 0 at p=0, already visibly blooming at p=0.02 (~8pt drag),
        // and exceeds farthest corner + feather at p=1.0.
        let r0 = InkSpreadGeometry.effectiveRadius(progress: 0.0, maxCornerDistance: 0.65, feather: 0.068, noiseAmp: 0.135)
        let rTiny = InkSpreadGeometry.effectiveRadius(progress: 0.02, maxCornerDistance: 0.65, feather: 0.068, noiseAmp: 0.135)
        let rFull = InkSpreadGeometry.effectiveRadius(progress: 1.0, maxCornerDistance: 0.65, feather: 0.068, noiseAmp: 0.135)
        XCTAssertEqual(r0, 0.0, accuracy: 0.0001)
        XCTAssertGreaterThan(rTiny, 0.04, "Ink wavefront must bloom immediately on small finger drags without dead zone")
        XCTAssertGreaterThan(rFull, 0.65 + 0.068)
    }

    @MainActor
    func testInkSpreadMetalShaderCompilesAndAdaptiveTintDiffersForLightAndDarkPaper() {
        let lightTint = InkSpreadGeometry.resolvedInkTint(paperColor: .white, accentHex: "#0F766E")
        let darkTint = InkSpreadGeometry.resolvedInkTint(paperColor: .black, accentHex: "#5EEAD4")
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var dr: CGFloat = 0, dg: CGFloat = 0, db: CGFloat = 0, da: CGFloat = 0
        lightTint.getRed(&lr, green: &lg, blue: &lb, alpha: &la)
        darkTint.getRed(&dr, green: &dg, blue: &db, alpha: &da)
        // Dark ink on light paper, luminous mist ink on dark paper
        XCTAssertLessThan(0.299 * lr + 0.587 * lg + 0.114 * lb, 0.35)
        XCTAssertGreaterThan(0.299 * dr + 0.587 * dg + 0.114 * db, 0.55)

        let frame = CGRect(x: 0, y: 0, width: 200, height: 300)
        let oldV = UIView(frame: frame); oldV.backgroundColor = .white
        let newV = UIView(frame: frame); newV.backgroundColor = .systemBackground
        let inkView = InkSpreadTransitionView(frame: frame, oldView: oldV, newView: newV, origin: CGPoint(x: 0.8, y: 0.6), inkTint: lightTint)
        inkView.render(progress: 0.5)
        if MTLCreateSystemDefaultDevice() != nil {
            XCTAssertTrue(
                inkView.layer.sublayers?.contains(where: { $0 is CAMetalLayer }) == true,
                "Upgraded inkSpreadFragment MSL shader must compile and attach CAMetalLayer"
            )
        }
    }

    func testPageTurnPhysicsCommitAndVelocityAwareSettleDuration() {
        // Gentle thumb drag past 16% or quick flick commits cleanly.
        XCTAssertTrue(ReaderPageTurnPhysics.shouldCompleteDrag(progress: 0.18, forwardVelocity: 0, wasCancelled: false))
        XCTAssertTrue(ReaderPageTurnPhysics.shouldCompleteDrag(progress: 0.06, forwardVelocity: 260, wasCancelled: false))
        XCTAssertFalse(ReaderPageTurnPhysics.shouldCompleteDrag(progress: 0.10, forwardVelocity: 120, wasCancelled: false))

        // Deliberate reverse flick cancels even past the distance threshold.
        XCTAssertFalse(ReaderPageTurnPhysics.shouldCompleteDrag(progress: 0.35, forwardVelocity: -320, wasCancelled: false))
        XCTAssertFalse(ReaderPageTurnPhysics.shouldCompleteDrag(progress: 0.80, forwardVelocity: 500, wasCancelled: true))

        // Faster flick finishes noticeably quicker than a zero-velocity release.
        let slowDuration = ReaderPageTurnPhysics.settleDuration(
            remainingProgress: 0.8, axisLength: 390, directedVelocity: 0, baseDuration: 0.23
        )
        let fastDuration = ReaderPageTurnPhysics.settleDuration(
            remainingProgress: 0.8, axisLength: 390, directedVelocity: 2200, baseDuration: 0.23
        )
        XCTAssertLessThan(fastDuration, slowDuration)
        XCTAssertGreaterThanOrEqual(fastDuration, 0.08)
        XCTAssertLessThanOrEqual(slowDuration, 0.23)
    }

    @MainActor
    func testGlobalPageTurnTuningClampingPersistenceAndSlideMigration() throws {
        XCTAssertTrue(PageTurnMode.slide.usesCustomInteractiveContainer)
        XCTAssertTrue(PageTurnMode.slide.supportsCustomTurnTuning)
        XCTAssertTrue(PageTurnMode.slide.supportsAnimationIntensity)
        XCTAssertFalse(PageTurnMode.curl.supportsCustomTurnTuning)
        XCTAssertFalse(PageTurnMode.vertical.supportsCustomTurnTuning)
        XCTAssertFalse(PageTurnMode.none.supportsAnimationIntensity)
        XCTAssertFalse(PageTurnMode.fade.supportsAnimationIntensity)

        // Clamping guards out-of-range inputs and scales effective duration inversely with speed.
        let clampedLow = PageTurnTuning(speedScale: 0.1, responsiveness: -1.0, animationIntensity: 0.0)
        XCTAssertEqual(clampedLow.speedScale, 0.6, accuracy: 0.0001)
        XCTAssertEqual(clampedLow.responsiveness, 0.0, accuracy: 0.0001)
        XCTAssertEqual(clampedLow.animationIntensity, 0.3, accuracy: 0.0001)

        let clampedHigh = PageTurnTuning(speedScale: 5.0, responsiveness: 3.0, animationIntensity: 9.0)
        XCTAssertEqual(clampedHigh.speedScale, 1.6, accuracy: 0.0001)
        XCTAssertEqual(clampedHigh.responsiveness, 1.0, accuracy: 0.0001)
        XCTAssertEqual(clampedHigh.animationIntensity, 1.6, accuracy: 0.0001)

        XCTAssertLessThan(
            PageTurnTuning.snappy.effectiveDuration(for: .cover),
            PageTurnTuning.gentle.effectiveDuration(for: .cover)
        )
        XCTAssertLessThan(
            PageTurnTuning.snappy.commitDistanceThreshold,
            PageTurnTuning.gentle.commitDistanceThreshold
        )
        XCTAssertLessThan(
            PageTurnTuning.snappy.dragActivationThreshold,
            PageTurnTuning.gentle.dragActivationThreshold
        )

        // Global persistence survives store recreation and is shared across per-book scopes.
        let suite = "PageTurnTuningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let storeA = ReaderSettingsStore(defaults: defaults)
        let custom = PageTurnTuning(speedScale: 1.4, responsiveness: 0.85, animationIntensity: 1.3)
        storeA.pageTurnTuning = custom

        let storeB = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(storeB.pageTurnTuning, custom)
    }
}
