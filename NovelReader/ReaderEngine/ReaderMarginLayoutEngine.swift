import CoreGraphics
import Foundation
import UIKit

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

        /// Absolute outer safe bounds (allows widgets to tuck cleanly into side white margins when rotated).
        var safeRect: CGRect {
            let x = safeLeft + 4
            let y = safeTop + 4
            let w = max(20, boundsSize.width - safeLeft - safeRight - 8)
            let h = max(40, boundsSize.height - safeTop - safeBottom - 8)
            return CGRect(x: x, y: y, width: w, height: h)
        }

        nonisolated static func make(
            boundsSize: CGSize,
            safeInsets: UIEdgeInsets,
            leftMargin: CGFloat,
            rightMargin: CGFloat
        ) -> CanvasMetrics {
            CanvasMetrics(
                boundsSize: boundsSize,
                safeTop: max(0, safeInsets.top),
                safeBottom: max(0, safeInsets.bottom),
                safeLeft: max(0, safeInsets.left),
                safeRight: max(0, safeInsets.right),
                contentLeft: max(safeInsets.left + 8, leftMargin),
                contentRight: max(safeInsets.right + 8, rightMargin)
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
            if widget.kind == .progressBar {
                let ratio = CGFloat(min(max(widget.widthRatio ?? 1.0, 0.15), 1.0))
                return max(36, (isVertical ? metrics.usableHeight : metrics.usableWidth) * ratio)
            }
            let cap = isVertical ? metrics.usableHeight * 0.65 : metrics.usableWidth * CGFloat(widget.widthRatio ?? 0.62)
            return min(max(12, naturalSize.width), max(40, cap))
        }()
        let unrotatedH = max(widget.kind == .progressBar ? 3 : 10, naturalSize.height)
        let unrotatedSize = CGSize(width: maxUnrotatedW, height: unrotatedH)

        let visualW = isVertical ? unrotatedSize.height : unrotatedSize.width
        let visualH = isVertical ? unrotatedSize.width : unrotatedSize.height

        let rawAnchorX = metrics.minX + CGFloat(min(max(widget.xRatio, 0), 1)) * metrics.usableWidth
        let rawY = metrics.minY + CGFloat(min(max(widget.yRatio, 0), 1)) * metrics.usableHeight

        var centerX: CGFloat
        switch widget.anchor {
        case .leading:
            centerX = rawAnchorX + visualW * 0.5
        case .center:
            centerX = rawAnchorX
        case .trailing:
            centerX = rawAnchorX - visualW * 0.5
        }

        // Interpolate vertical edge anchoring: top (0) aligns top edge, middle (0.5) centers, bottom (1) aligns bottom edge.
        let yRatioClamped = CGFloat(min(max(widget.yRatio, 0), 1))
        var centerY = rawY + (0.5 - yRatioClamped) * visualH

        let safe = metrics.safeRect
        let halfW = visualW * 0.5
        let halfH = visualH * 0.5
        if safe.width > visualW {
            centerX = min(max(centerX, safe.minX + halfW), safe.maxX - halfW)
        } else {
            centerX = safe.midX
        }
        if safe.height > visualH {
            centerY = min(max(centerY, safe.minY + halfH), safe.maxY - halfH)
        } else {
            centerY = safe.midY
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
        let clampedY = min(max(rawYRatio, 0), 1)

        var xTargets: [Double] = [0.0, 0.5, 1.0]
        var yTargets: [Double] = [0.0, 0.5, 0.985, 1.0]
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
