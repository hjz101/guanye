import CoreGraphics
import Foundation
import UIKit

/// Shared reading-state payload used by both UIKit paged renderers and SwiftUI overlays
/// to format all 21 header/footer widget types consistently.
struct ReaderMarginDisplayContext: Equatable, Sendable {
    var bookTitle: String
    var chapterTitle: String
    var pageIndex: Int
    var pageCount: Int
    var chapterIndex: Int
    var totalChapters: Int
    var chapterProgressText: String
    var sessionReadingMinutes: Int
    var remainingChapterMinutes: Int
    /// Optional 0...1 chapter progress override used by continuous vertical scroll mode
    /// where `pageIndex`/`pageCount` reflect head-only pagination.
    var chapterProgressFractionOverride: Double? = nil

    var chapterProgressFraction: Double {
        if let override = chapterProgressFractionOverride {
            return min(1.0, max(0.0, override))
        }
        return Double(pageIndex + 1) / Double(max(1, pageCount))
    }

    var totalBookProgressPercent: Double {
        guard totalChapters > 0 else { return chapterProgressFraction * 100.0 }
        let completed = Double(max(0, chapterIndex)) + chapterProgressFraction
        return min(100.0, max(0.0, (completed / Double(totalChapters)) * 100.0))
    }

    var shortChapterTitle: String {
        let trimmed = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return bookTitle }
        // Strip leading "第XXX章/节/回/卷 " prefix for compact display
        if let range = trimmed.range(of: #"^第[零一二三四五六七八九十百千万两\d]+[章节回卷集话篇部]\s*[:：\-—·]?\s*"#, options: .regularExpression) {
            let suffix = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty { return suffix }
        }
        return trimmed
    }

    nonisolated func formattedText(
        for widget: ReaderFreeMarginWidget,
        timeText: String,
        timeWithSecondsText: String,
        dateText: String,
        weekdayText: String,
        batteryPercentText: String,
        customDateString: ((String) -> String)? = nil
    ) -> String {
        switch widget.kind {
        case .bookTitle:
            return bookTitle.isEmpty ? chapterTitle : bookTitle
        case .chapterTitle:
            return chapterTitle.isEmpty ? bookTitle : chapterTitle
        case .chapterTitleShort:
            return shortChapterTitle
        case .chapterPageRatio:
            return "\(pageIndex + 1)/\(max(1, pageCount))"
        case .chapterPageText:
            return "第\(pageIndex + 1)/\(max(1, pageCount))页"
        case .totalProgress:
            if !chapterProgressText.isEmpty && totalChapters <= 0 {
                return chapterProgressText
            }
            let pct = totalBookProgressPercent
            if pct < 10 && pct > 0 {
                return String(format: "%.1f%%", pct)
            }
            return "\(Int(pct.rounded()))%"
        case .progressBar:
            return ""
        case .chapterCount:
            return "\(chapterIndex + 1)/\(max(1, totalChapters))章"
        case .chapterCountShort:
            return "\(chapterIndex + 1)/\(max(1, totalChapters))"
        case .time:
            return timeText
        case .timeWithSeconds:
            return timeWithSecondsText
        case .currentDate:
            return dateText
        case .customDateFormat:
            let pattern = (widget.customDateFormat?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "MM/dd"
            return customDateString?(pattern) ?? dateText
        case .weekday:
            return weekdayText
        case .batteryPercent:
            return batteryPercentText
        case .battery:
            return ""
        case .batteryIconWithNumber:
            return batteryPercentText.replacingOccurrences(of: "%", with: "")
        case .batteryBar:
            return ""
        case .timeAndBattery:
            return timeText
        case .readingDuration:
            let mins = max(1, sessionReadingMinutes)
            if mins >= 60 {
                return "\(mins / 60)小时\(mins % 60)分"
            }
            return "已读\(mins)分"
        case .remainingTime:
            let rem = max(1, remainingChapterMinutes)
            return "剩\(rem)分钟"
        case .customText:
            let text = widget.customText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? "观页书房" : text
        }
    }

    static let sample = ReaderMarginDisplayContext(
        bookTitle: "观页示例藏书",
        chapterTitle: "第一章 初入江湖",
        pageIndex: 0,
        pageCount: 10,
        chapterIndex: 0,
        totalChapters: 324,
        chapterProgressText: "5%",
        sessionReadingMinutes: 18,
        remainingChapterMinutes: 6
    )
}

/// Pure coordinate, clamping, and magnetic snapping engine for freely draggable
/// reader header/footer widgets across iPhone, iPad, portrait, and landscape layouts.
enum ReaderMarginLayoutEngine {

    struct CanvasMetrics: Equatable, Sendable {
        let boundsSize: CGSize
        let safeTop: CGFloat
        let safeBottom: CGFloat
        let safeLeft: CGFloat
        let safeRight: CGFloat
        let contentLeft: CGFloat
        let contentRight: CGFloat
        let headerHeight: CGFloat
        let footerHeight: CGFloat

        /// Reconstructs the full screen bounds from a SwiftUI `GeometryReader` that respects safe area
        /// (`geo.size` is already inset by `geo.safeAreaInsets`), matching UIKit `view.bounds.size` 1:1.
        static func fullBoundsSize(safeAreaSize: CGSize, safeInsets: UIEdgeInsets) -> CGSize {
            CGSize(
                width: max(0, safeAreaSize.width + safeInsets.left + safeInsets.right),
                height: max(0, safeAreaSize.height + safeInsets.top + safeInsets.bottom)
            )
        }

        /// Horizontal usable span for normalized `xRatio` (0...1).
        var minX: CGFloat { max(safeLeft + 6, contentLeft) }
        var maxX: CGFloat { max(minX + 20, boundsSize.width - max(safeRight + 6, contentRight)) }
        var usableWidth: CGFloat { max(20, maxX - minX) }
        var centerX: CGFloat { minX + usableWidth * 0.5 }

        /// Vertical usable span for normalized `yRatio` (0...1).
        var minY: CGFloat { safeTop + 6 }
        var maxY: CGFloat { max(minY + 40, boundsSize.height - safeBottom - 6) }
        var usableHeight: CGFloat { max(40, maxY - minY) }
        var centerY: CGFloat { minY + usableHeight * 0.5 }

        /// Header & footer zone boundaries derived from user-adjustable `headerHeight` / `footerHeight`.
        var headerBandBottomY: CGFloat { min(maxY - 20, safeTop + max(0, headerHeight)) }
        var footerBandTopY: CGFloat { max(minY + 20, boundsSize.height - safeBottom - max(0, footerHeight)) }
        var headerBandCenterRatio: Double {
            let y = safeTop + max(0, headerHeight) * 0.5
            return Double(min(max((y - minY) / max(1, usableHeight), -0.25), 1.25))
        }
        var footerBandCenterRatio: Double {
            let y = boundsSize.height - safeBottom - max(0, footerHeight) * 0.5
            return Double(min(max((y - minY) / max(1, usableHeight), -0.25), 1.25))
        }

        /// Normalized `yRatio` corresponding to the very top / very bottom edges of the physical screen
        /// (allowing free-canvas widgets to sit above `safeTop` or below `safeBottom` in full-screen reading).
        var screenTopRatio: Double {
            let raw = Double((fullScreenRect.minY - minY) / max(1, usableHeight))
            return min(max(raw, -0.25), 0.0)
        }
        var screenBottomRatio: Double {
            let raw = Double((fullScreenRect.maxY - minY) / max(1, usableHeight))
            return min(max(raw, 1.0), 1.25)
        }

        /// Absolute outer safe bounds (used by default safe-area layout and magnetic guides).
        var safeRect: CGRect {
            let x = safeLeft + 4
            let y = safeTop + 4
            let w = max(20, boundsSize.width - safeLeft - safeRight - 8)
            let h = max(40, boundsSize.height - safeTop - safeBottom - 8)
            return CGRect(x: x, y: y, width: w, height: h)
        }

        /// Full-screen vertical bounds allowing widgets to tuck all the way to the top/bottom screen edges.
        var fullScreenRect: CGRect {
            let x = safeLeft + 4
            let y: CGFloat = 4
            let w = max(20, boundsSize.width - safeLeft - safeRight - 8)
            let h = max(40, boundsSize.height - 8)
            return CGRect(x: x, y: y, width: w, height: h)
        }

        nonisolated static func make(
            boundsSize: CGSize,
            safeInsets: UIEdgeInsets,
            leftMargin: CGFloat,
            rightMargin: CGFloat,
            headerHeight: CGFloat = 28,
            footerHeight: CGFloat = 26
        ) -> CanvasMetrics {
            CanvasMetrics(
                boundsSize: boundsSize,
                safeTop: max(0, safeInsets.top),
                safeBottom: max(0, safeInsets.bottom),
                safeLeft: max(0, safeInsets.left),
                safeRight: max(0, safeInsets.right),
                contentLeft: max(safeInsets.left + 8, leftMargin),
                contentRight: max(safeInsets.right + 8, rightMargin),
                headerHeight: min(max(headerHeight, 0), 72),
                footerHeight: min(max(footerHeight, 0), 72)
            )
        }
    }

    struct PlacedGeometry: Equatable, Sendable {
        /// Unrotated size of the widget's content bounds.
        let unrotatedSize: CGSize
        /// Visual center point inside the canvas bounds.
        let center: CGPoint
        /// Visual bounding box after applying rotation.
        let visualFrame: CGRect
    }

    struct SnapResult: Equatable, Sendable {
        let xRatio: Double
        let yRatio: Double
        let verticalGuideX: CGFloat?
        let horizontalGuideY: CGFloat?
        let didSnap: Bool
    }

    /// Computes exact clamped placement for a widget given its natural (unrotated) size.
    nonisolated static func placement(
        for widget: ReaderFreeMarginWidget,
        naturalSize: CGSize,
        in metrics: CanvasMetrics
    ) -> PlacedGeometry {
        let isVertical = abs(widget.rotationDegrees.truncatingRemainder(dividingBy: 180)) > 45
        let maxUnrotatedW: CGFloat = {
            if widget.kind.isBarKind {
                let defaultBarRatio: Double = widget.kind == .batteryBar ? 0.22 : 1.0
                let ratio = CGFloat(min(max(widget.widthRatio ?? defaultBarRatio, 0.15), 1.0))
                return max(36, (isVertical ? metrics.usableHeight : metrics.usableWidth) * ratio)
            }
            let cap = isVertical ? metrics.usableHeight * 0.65 : metrics.usableWidth * CGFloat(widget.widthRatio ?? 0.62)
            return min(max(12, naturalSize.width), max(40, cap))
        }()
        let unrotatedH = max(widget.kind.isBarKind ? 3 : 10, naturalSize.height)
        let unrotatedSize = CGSize(width: maxUnrotatedW, height: unrotatedH)

        let visualW = isVertical ? unrotatedSize.height : unrotatedSize.width
        let visualH = isVertical ? unrotatedSize.width : unrotatedSize.height

        let rawAnchorX = metrics.minX + CGFloat(min(max(widget.xRatio, 0), 1)) * metrics.usableWidth
        let yRatioBounded = min(max(widget.yRatio, metrics.screenTopRatio), metrics.screenBottomRatio)
        let rawY = metrics.minY + CGFloat(yRatioBounded) * metrics.usableHeight

        var centerX: CGFloat
        switch widget.anchor {
        case .leading:
            centerX = rawAnchorX + visualW * 0.5
        case .center:
            centerX = rawAnchorX
        case .trailing:
            centerX = rawAnchorX - visualW * 0.5
        }

        // Interpolate vertical edge anchoring: top (<=0) aligns top edge, middle (0.5) centers, bottom (>=1) aligns bottom edge.
        let yRatioEdge = CGFloat(min(max(yRatioBounded, 0), 1))
        var centerY = rawY + (0.5 - yRatioEdge) * visualH

        let bounds = metrics.fullScreenRect
        let halfW = visualW * 0.5
        let halfH = visualH * 0.5
        if bounds.width > visualW {
            centerX = min(max(centerX, bounds.minX + halfW), bounds.maxX - halfW)
        } else {
            centerX = bounds.midX
        }
        if bounds.height > visualH {
            centerY = min(max(centerY, bounds.minY + halfH), bounds.maxY - halfH)
        } else {
            centerY = bounds.midY
        }

        let visualFrame = CGRect(
            x: centerX - halfW,
            y: centerY - halfH,
            width: visualW,
            height: visualH
        )
        return PlacedGeometry(
            unrotatedSize: unrotatedSize,
            center: CGPoint(x: centerX, y: centerY),
            visualFrame: visualFrame
        )
    }

    /// Applies magnetic snapping to key structural guides (margins, center axis, header/footer bands, siblings).
    nonisolated static func snap(
        rawXRatio: Double,
        rawYRatio: Double,
        widgetID: UUID,
        siblings: [ReaderFreeMarginWidget],
        in metrics: CanvasMetrics,
        thresholdPt: CGFloat = 7
    ) -> SnapResult {
        let clampedX = min(max(rawXRatio, 0), 1)
        let clampedY = min(max(rawYRatio, metrics.screenTopRatio), metrics.screenBottomRatio)

        var xTargets: [Double] = [0.0, 0.5, 1.0]
        var yTargets: [Double] = [
            metrics.screenTopRatio,
            0.0,
            metrics.headerBandCenterRatio,
            0.5,
            metrics.footerBandCenterRatio,
            0.985,
            1.0,
            metrics.screenBottomRatio
        ]
        for sib in siblings where sib.id != widgetID {
            xTargets.append(sib.xRatio)
            yTargets.append(sib.yRatio)
        }

        let xThresholdRatio = Double(thresholdPt / max(1, metrics.usableWidth))
        let yThresholdRatio = Double(thresholdPt / max(1, metrics.usableHeight))

        var finalX = clampedX
        var verticalGuideX: CGFloat? = nil
        var bestXDist = xThresholdRatio
        for target in xTargets {
            let d = abs(clampedX - target)
            if d <= bestXDist {
                bestXDist = d
                finalX = target
                verticalGuideX = metrics.minX + CGFloat(target) * metrics.usableWidth
            }
        }

        var finalY = clampedY
        var horizontalGuideY: CGFloat? = nil
        var bestYDist = yThresholdRatio
        for target in yTargets {
            let d = abs(clampedY - target)
            if d <= bestYDist {
                bestYDist = d
                finalY = target
                horizontalGuideY = metrics.minY + CGFloat(target) * metrics.usableHeight
            }
        }

        return SnapResult(
            xRatio: finalX,
            yRatio: finalY,
            verticalGuideX: verticalGuideX,
            horizontalGuideY: horizontalGuideY,
            didSnap: verticalGuideX != nil || horizontalGuideY != nil
        )
    }
}

/// Lightweight main-actor signal used to hide static reader margin views while the live
/// drag-and-drop editor overlay is active on screen (preventing double-ghosting without re-paginating).
@MainActor
enum ReaderMarginEditorSession {
    static let visibilityDidChangeNotification = Notification.Name("ReaderMarginEditorSession.visibilityDidChange")
    static var isActive: Bool = false {
        didSet {
            guard oldValue != isActive else { return }
            NotificationCenter.default.post(name: visibilityDidChangeNotification, object: nil)
        }
    }
}
