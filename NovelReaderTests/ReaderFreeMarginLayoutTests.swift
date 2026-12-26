import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

struct ReaderFreeMarginLayoutTests {

    @Test func legacyHeaderFooterJSONDecodesAsClassicGridWithoutDataLoss() throws {
        let legacyJSON = #"""
        {
            "headerLeft": "bookTitle",
            "headerCenter": "none",
            "headerRight": "progressPercent",
            "footerLeft": "pageNumber",
            "footerCenter": "none",
            "footerRight": "timeAndBattery",
            "fontSize": 12.0,
            "opacity": 0.6,
            "showHeaderDivider": true,
            "chromeStyle": "glassCapsule",
            "progressBarStyle": "hairline"
        }
        """#.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: legacyJSON)
        #expect(decoded.layoutMode == .classicGrid)
        #expect(decoded.freeWidgets.isEmpty)
        #expect(decoded.firstPageWidgets.isEmpty)
        #expect(decoded.useSeparateFirstPageLayout == false)
        #expect(decoded.headerHeight == 28)
        #expect(decoded.footerHeight == 26)
        #expect(decoded.headerLeft == .bookTitle)
        #expect(decoded.footerRight == .timeAndBattery)

        let seeded = decoded.seededFreeWidgetsFromClassic()
        // bookTitle + progressPercent + pageNumber + timeAndBattery + progressBar = 5
        #expect(seeded.count == 5)
        let hasBookTitle = seeded.contains { $0.kind == .bookTitle && $0.xRatio == 0.0 && $0.yRatio == 0.0 }
        let hasProgressBar = seeded.contains { $0.kind == .progressBar && $0.yRatio == 1.0 }
        #expect(hasBookTitle)
        #expect(hasProgressBar)
    }

    @Test func freeCanvasWidgetsRoundTripThroughJSONWithClamping() throws {
        let widgets = [
            ReaderFreeMarginWidget(
                kind: .chapterTitle,
                xRatio: 0.02,
                yRatio: 0.5,
                anchor: .leading,
                fontSize: 13.5,
                opacity: 0.8,
                rotationDegrees: -90
            ),
            ReaderFreeMarginWidget(
                kind: .progressBar,
                xRatio: 0.5,
                yRatio: 0.98,
                anchor: .center,
                widthRatio: 0.75
            )
        ]
        var config = ReaderHeaderFooterConfig.default
        config.layoutMode = .freeCanvas
        config.freeWidgets = widgets

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: data)
        #expect(decoded.layoutMode == .freeCanvas)
        #expect(decoded.freeWidgets.count == 2)
        #expect(decoded.freeWidgets[0].rotationDegrees == -90)
        #expect(decoded.freeWidgets[0].fontSize == 13.5)
        #expect(decoded.freeWidgets[1].kind == .progressBar)
        #expect(decoded.freeWidgets[1].widthRatio == 0.75)
    }

    @Test func layoutEngineClampsHorizontalAndRotatedWidgetsInsideSafeBoundsAcrossDevices() {
        let iphoneMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: CGSize(width: 393, height: 852),
            safeInsets: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
            leftMargin: 22,
            rightMargin: 22
        )
        let ipadLandscapeMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: CGSize(width: 1194, height: 834),
            safeInsets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0),
            leftMargin: 48,
            rightMargin: 48
        )

        let cornerWidget = ReaderFreeMarginWidget(
            kind: .chapterTitle,
            xRatio: 1.0,
            yRatio: 1.0,
            anchor: .trailing
        )
        let rotatedWidget = ReaderFreeMarginWidget(
            kind: .bookTitle,
            xRatio: 0.0,
            yRatio: 0.5,
            anchor: .leading,
            rotationDegrees: -90
        )

        for metrics in [iphoneMetrics, ipadLandscapeMetrics] {
            let safe = metrics.safeRect
            let minXBound: CGFloat = safe.minX - 0.5
            let maxXBound: CGFloat = safe.maxX + 0.5
            let minYBound: CGFloat = safe.minY - 0.5
            let maxYBound: CGFloat = safe.maxY + 0.5

            let cornerPlaced = ReaderMarginLayoutEngine.placement(
                for: cornerWidget,
                naturalSize: CGSize(width: 180, height: 16),
                in: metrics
            )
            let cornerFrame = cornerPlaced.visualFrame
            #expect(cornerFrame.minX >= minXBound)
            #expect(cornerFrame.maxX <= maxXBound)
            #expect(cornerFrame.minY >= minYBound)
            #expect(cornerFrame.maxY <= maxYBound)

            let rotPlaced = ReaderMarginLayoutEngine.placement(
                for: rotatedWidget,
                naturalSize: CGSize(width: 140, height: 16),
                in: metrics
            )
            let rotFrame = rotPlaced.visualFrame
            // After -90 deg rotation, visual width should be ~16 and visual height ~140
            #expect(rotFrame.width < 25)
            #expect(rotFrame.height > 100)
            #expect(rotFrame.minX >= minXBound)
            #expect(rotFrame.maxY <= maxYBound)
        }
    }

    @Test func magneticSnapAlignsToCenterEdgesAndSiblingsWithinThreshold() {
        let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: CGSize(width: 400, height: 800),
            safeInsets: UIEdgeInsets(top: 50, left: 0, bottom: 30, right: 0),
            leftMargin: 20,
            rightMargin: 20
        )
        let movingID = UUID()
        let sibling = ReaderFreeMarginWidget(kind: .chapterPageRatio, xRatio: 0.25, yRatio: 0.80)

        // Near horizontal center (0.505 -> within ~1.8pt of 0.5) and near sibling Y (0.802 -> within ~1.4pt)
        let snapResult = ReaderMarginLayoutEngine.snap(
            rawXRatio: 0.505,
            rawYRatio: 0.802,
            widgetID: movingID,
            siblings: [sibling],
            in: metrics,
            thresholdPt: 7
        )
        #expect(snapResult.didSnap == true)
        #expect(snapResult.xRatio == 0.5)
        #expect(snapResult.yRatio == 0.80)
        #expect(snapResult.verticalGuideX != nil)
        #expect(snapResult.horizontalGuideY != nil)

        // Far from all guides should not snap
        let freeResult = ReaderMarginLayoutEngine.snap(
            rawXRatio: 0.37,
            rawYRatio: 0.33,
            widgetID: movingID,
            siblings: [sibling],
            in: metrics,
            thresholdPt: 7
        )
        #expect(freeResult.didSnap == false)
        #expect(freeResult.verticalGuideX == nil)
        #expect(freeResult.horizontalGuideY == nil)
    }

    @Test func allSixWidgetCategoriesFirstPageLayoutHeightsAndFormattingWork() throws {
        let totalPickerWidgets = ReaderFreeWidgetCategory.allCases.reduce(0) { sum, cat in
            sum + ReaderFreeWidgetKind.pickerCases(in: cat).count
        }
        #expect(totalPickerWidgets == 21)

        var cfg = ReaderHeaderFooterConfig.default
        cfg.layoutMode = .freeCanvas
        cfg.headerHeight = 46
        cfg.footerHeight = 38
        cfg.useSeparateFirstPageLayout = true
        cfg.freeWidgets = [
            ReaderFreeMarginWidget(kind: .chapterTitleShort, xRatio: 0.0, yRatio: 0.0),
            ReaderFreeMarginWidget(kind: .timeWithSeconds, xRatio: 1.0, yRatio: 0.0, anchor: .trailing)
        ]
        cfg.firstPageWidgets = [
            ReaderFreeMarginWidget(kind: .customText, xRatio: 0.5, yRatio: 1.0, anchor: .center, customText: "观页墨轩")
        ]

        let encoded = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: encoded)
        #expect(decoded.headerHeight == 46)
        #expect(decoded.footerHeight == 38)
        #expect(decoded.activeFreeWidgets(isChapterFirstPage: true).count == 1)
        #expect(decoded.activeFreeWidgets(isChapterFirstPage: false).count == 2)

        let ctx = ReaderMarginDisplayContext(
            bookTitle: "大奉打更人",
            chapterTitle: "第一章 初入江湖",
            pageIndex: 0,
            pageCount: 10,
            chapterIndex: 0,
            totalChapters: 324,
            chapterProgressText: "5%",
            sessionReadingMinutes: 15,
            remainingChapterMinutes: 5
        )
        let shortTitle = ctx.formattedText(
            for: ReaderFreeMarginWidget(kind: .chapterTitleShort, xRatio: 0, yRatio: 0),
            timeText: "16:21", timeWithSecondsText: "16:21:05", dateText: "12/22", weekdayText: "周二", batteryPercentText: "60%"
        )
        #expect(shortTitle == "初入江湖")

        let pageText = ctx.formattedText(
            for: ReaderFreeMarginWidget(kind: .chapterPageText, xRatio: 0, yRatio: 0),
            timeText: "16:21", timeWithSecondsText: "16:21:05", dateText: "12/22", weekdayText: "周二", batteryPercentText: "60%"
        )
        #expect(pageText == "第1/10页")

        let custom = ctx.formattedText(
            for: ReaderFreeMarginWidget(kind: .customText, xRatio: 0, yRatio: 0, customText: "观页墨轩"),
            timeText: "16:21", timeWithSecondsText: "16:21:05", dateText: "12/22", weekdayText: "周二", batteryPercentText: "60%"
        )
        #expect(custom == "观页墨轩")
    }

    @Test func customProgressBarFieldsRoundTripAndClampSafely() throws {
        var cfg = ReaderHeaderFooterConfig.default
        cfg.progressBarStyle = .glowCapsule
        cfg.progressBarHeight = 4.5
        cfg.progressBarCornerRadius = 2.5
        cfg.progressBarWidthRatio = 0.75
        cfg.progressBarFillColorHex = "#B83D2B"
        cfg.progressBarTrackColorHex = "#E5DDD0"

        let encoded = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: encoded)
        #expect(decoded.progressBarStyle == .glowCapsule)
        #expect(decoded.progressBarHeight == 4.5)
        #expect(decoded.progressBarCornerRadius == 2.5)
        #expect(decoded.progressBarWidthRatio == 0.75)
        #expect(decoded.progressBarFillColorHex == "#B83D2B")
        #expect(decoded.progressBarTrackColorHex == "#E5DDD0")
        #expect(decoded.resolvedProgressBarHeight == 4.5)
        #expect(decoded.resolvedProgressBarCornerRadius == 2.25)
    }

    @Test func swiftUISafeAreaGeometryMatchesUIKitFullBoundsFooterPlacement() {
        let safeInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let uikitBounds = CGSize(width: 430, height: 932)
        // SwiftUI GeometryReader inside safe area reports height = 932 - 59 - 34 = 839
        let swiftUISafeGeoSize = CGSize(width: 430, height: 932 - 59 - 34)
        let reconstructed = ReaderMarginLayoutEngine.CanvasMetrics.fullBoundsSize(
            safeAreaSize: swiftUISafeGeoSize,
            safeInsets: safeInsets
        )
        #expect(reconstructed == uikitBounds)

        let uikitMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: uikitBounds,
            safeInsets: safeInsets,
            leftMargin: 22,
            rightMargin: 22,
            headerHeight: 28,
            footerHeight: 26
        )
        let swiftUIMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: reconstructed,
            safeInsets: safeInsets,
            leftMargin: 22,
            rightMargin: 22,
            headerHeight: 28,
            footerHeight: 26
        )
        let expectedFooterTop: CGFloat = 872
        let expectedMaxY: CGFloat = 892
        #expect(swiftUIMetrics == uikitMetrics)
        #expect(abs(swiftUIMetrics.footerBandTopY - expectedFooterTop) < 0.001)
        #expect(abs(swiftUIMetrics.maxY - expectedMaxY) < 0.001)
    }

    @Test func freeCanvasWidgetsCanReachVeryTopAndVeryBottomScreenEdgesAndPersist() throws {
        let safeInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
            boundsSize: CGSize(width: 430, height: 932),
            safeInsets: safeInsets,
            leftMargin: 22,
            rightMargin: 22,
            headerHeight: 0,
            footerHeight: 0
        )

        #expect(metrics.screenTopRatio < 0)
        #expect(metrics.screenBottomRatio > 1)

        // Dragging past safeTop reaches top screen edge (y = 4pt)
        let topWidget = ReaderFreeMarginWidget(kind: .time, xRatio: 1.0, yRatio: metrics.screenTopRatio, anchor: .trailing)
        let topPlaced = ReaderMarginLayoutEngine.placement(for: topWidget, naturalSize: CGSize(width: 42, height: 14), in: metrics)
        #expect(abs(topPlaced.visualFrame.minY - 4) < 0.5)

        // Dragging past safeBottom reaches bottom screen edge (maxY = 932 - 4 = 928pt)
        let bottomWidget = ReaderFreeMarginWidget(kind: .progressBar, xRatio: 0.5, yRatio: metrics.screenBottomRatio, anchor: .center)
        let bottomPlaced = ReaderMarginLayoutEngine.placement(for: bottomWidget, naturalSize: CGSize(width: 380, height: 3), in: metrics)
        #expect(abs(bottomPlaced.visualFrame.maxY - 928) < 0.5)

        // Snap allows dragging all the way to screenTopRatio & screenBottomRatio
        let snapTop = ReaderMarginLayoutEngine.snap(rawXRatio: 0.99, rawYRatio: -0.2, widgetID: topWidget.id, siblings: [], in: metrics)
        #expect(abs(snapTop.yRatio - metrics.screenTopRatio) < 0.001)
        let snapBottom = ReaderMarginLayoutEngine.snap(rawXRatio: 0.5, rawYRatio: 1.2, widgetID: bottomWidget.id, siblings: [], in: metrics)
        #expect(abs(snapBottom.yRatio - metrics.screenBottomRatio) < 0.001)

        // Codable preserves negative & >1.0 yRatio and 0pt header/footer heights
        var cfg = ReaderHeaderFooterConfig.default
        cfg.layoutMode = .freeCanvas
        cfg.headerHeight = 0
        cfg.footerHeight = 0
        cfg.freeWidgets = [topWidget, bottomWidget]
        let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: try JSONEncoder().encode(cfg))
        #expect(decoded.headerHeight == 0)
        #expect(decoded.footerHeight == 0)
        #expect(decoded.freeWidgets[0].yRatio < 0)
        #expect(decoded.freeWidgets[1].yRatio > 1)
    }

    @Test func importedFreeCanvasThemeWithoutFreeWidgetsHydratesFromClassicSlotsImmediately() throws {
        // Matches AI_THEME_PROMPT_GUIDE.md / imported .qtheme payloads that set `layoutMode: "freeCanvas"`
        // alongside classic slots while omitting `freeWidgets` (or previously persisted as `[]`).
        for rawFreeWidgetsFragment in ["", #","freeWidgets": []"#] {
            let json = """
            {
                "headerLeft": "chapterTitle",
                "headerCenter": "none",
                "headerRight": "progressPercent",
                "footerLeft": "pageNumber",
                "footerCenter": "none",
                "footerRight": "timeAndBattery",
                "layoutMode": "freeCanvas",
                "progressBarStyle": "glowCapsule"\(rawFreeWidgetsFragment)
            }
            """.data(using: .utf8)!

            let decoded = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: json)
            #expect(decoded.layoutMode == .freeCanvas)
            #expect(decoded.freeWidgets.count == 5)
            #expect(decoded.activeFreeWidgets(isChapterFirstPage: false).count == 5)
            #expect(decoded.activeFreeWidgets(isChapterFirstPage: true).count == 5)
        }

        // Intentional blank canvas (user cleared all widgets + classic slots `.none` + `.hidden`) stays empty.
        let clearedJSON = """
        {
            "headerLeft": "none",
            "headerCenter": "none",
            "headerRight": "none",
            "footerLeft": "none",
            "footerCenter": "none",
            "footerRight": "none",
            "layoutMode": "freeCanvas",
            "progressBarStyle": "hidden",
            "freeWidgets": []
        }
        """.data(using: .utf8)!
        let cleared = try JSONDecoder().decode(ReaderHeaderFooterConfig.self, from: clearedJSON)
        #expect(cleared.freeWidgets.isEmpty)
        #expect(cleared.activeFreeWidgets(isChapterFirstPage: false).isEmpty)
    }
}
