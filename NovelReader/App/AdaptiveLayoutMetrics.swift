import CoreGraphics
import SwiftUI
import UIKit

// MARK: - iPad & Wide-Screen Preference Enums

enum ReaderSingleColumnWidthMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case comfortable
    case wide
    case full

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .comfortable: return "适中 (680pt)"
        case .wide: return "宽幅 (820pt)"
        case .full: return "铺满"
        }
    }

    var shortName: String {
        switch self {
        case .comfortable: return "适中"
        case .wide: return "宽幅"
        case .full: return "铺满"
        }
    }

    /// Maximum horizontal line width when reading single-column on wide screens; `nil` means full width.
    var maxContentWidth: CGFloat? {
        switch self {
        case .comfortable: return 680
        case .wide: return 820
        case .full: return nil
        }
    }
}

enum IPadNavigationStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case topCapsule
    case leftSidebar
    case bottomCapsule

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topCapsule: return "顶部液态胶囊"
        case .leftSidebar: return "左侧液态边栏"
        case .bottomCapsule: return "底部悬浮胶囊"
        }
    }

    var systemImage: String {
        switch self {
        case .topCapsule: return "dock.arrow.up.rectangle"
        case .leftSidebar: return "sidebar.left"
        case .bottomCapsule: return "dock.rectangle"
        }
    }
}

enum LandscapeWallpaperFitMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case ambientExtend
    case focalCenter
    case topAnchored

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ambientExtend: return "氛围延展（不裁切）"
        case .focalCenter: return "居中智能填充"
        case .topAnchored: return "顶部对齐填充"
        }
    }

    var subtitle: String {
        switch self {
        case .ambientExtend: return "竖图横放时底层柔化铺满、上层完整展示主体"
        case .focalCenter: return "等比放大铺满屏幕，保留画面中心"
        case .topAnchored: return "保留画面上方主体（适合人物/枝叶构图）"
        }
    }
}

// MARK: - Container-Width-Driven Adaptive Breakpoints (Split View / Stage Manager Safe)

enum AdaptiveLayoutMetrics {
    /// Width threshold for Settings 2-column NavigationSplitView and wide navigation bar.
    static let wideSplitThreshold: CGFloat = 820
    /// Width threshold for BookDetail 2-column layout (cover + actions left, synopsis + TOC right).
    static let bookDetailSplitThreshold: CGFloat = 760
    /// Width threshold for 2-column bookshelf list / journal dashboard / discover cards.
    static let twoColumnThreshold: CGFloat = 700
    /// Maximum centered content column width for reading forms, discover feeds, and journals on iPad.
    static let centeredFormMaxWidth: CGFloat = 780
    /// Maximum HUD capsule width in reader views on wide screens.
    static let readerHUDMaxWidth: CGFloat = 640
    /// Clamped width range for the resizable reader companion sidebar.
    static let companionSidebarMinWidth: CGFloat = 300
    static let companionSidebarMaxWidth: CGFloat = 480
    static let companionSidebarDefaultWidth: CGFloat = 340

    nonisolated static func woodenPlankColumns(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 4 }
        if width >= 840 { return 8 }
        if width >= 520 { return 6 }
        return 4
    }

    nonisolated static func woodenPlankStandingSpineLimit(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 11 }
        if width >= 840 { return 22 }
        if width >= 520 { return 16 }
        return 11
    }

    nonisolated static func classicShelfColumns(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 3 }
        if width >= 840 { return 7 }
        if width >= 520 { return 5 }
        return 3
    }

    nonisolated static func shelfListColumns(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return width >= twoColumnThreshold ? 2 : 1
    }

    nonisolated static func discoverGridColumns(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        if width >= 960 { return 3 }
        if width >= 600 { return 2 }
        return 1
    }

    nonisolated static func journalCardColumns(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return width >= twoColumnThreshold ? 2 : 1
    }

    /// Computes effective left/right margin for single-column CoreText / vertical scroll reading
    /// so iPad portrait/single-column lines never stretch past comfortable reading measure.
    nonisolated static func singleColumnHorizontalPadding(
        containerWidth: CGFloat,
        baseLeft: CGFloat,
        baseRight: CGFloat,
        mode: ReaderSingleColumnWidthMode
    ) -> (left: CGFloat, right: CGFloat) {
        guard containerWidth.isFinite,
              containerWidth > 0,
              let maxMeasure = mode.maxContentWidth else {
            return (baseLeft, baseRight)
        }
        let naturalUsable = containerWidth - baseLeft - baseRight
        guard naturalUsable > maxMeasure else {
            return (baseLeft, baseRight)
        }
        let extra = floor((naturalUsable - maxMeasure) * 0.5)
        return (baseLeft + extra, baseRight + extra)
    }

    /// Automatic double-page spread rule for manga on wide landscape containers (iPad / Stage Manager).
    nonisolated static func effectiveMangaDoublePage(
        containerSize: CGSize,
        manualEnabled: Bool,
        autoInLandscape: Bool
    ) -> Bool {
        if manualEnabled { return true }
        guard autoInLandscape,
              containerSize.width.isFinite,
              containerSize.height.isFinite else {
            return false
        }
        return containerSize.width > containerSize.height && containerSize.width >= 700
    }

    nonisolated static func clampedCompanionSidebarWidth(_ raw: CGFloat) -> CGFloat {
        guard raw.isFinite else { return companionSidebarDefaultWidth }
        return min(max(raw, companionSidebarMinWidth), companionSidebarMaxWidth)
    }

    nonisolated static func isWideSplitEligible(width: CGFloat) -> Bool {
        width.isFinite && width >= wideSplitThreshold
    }

    nonisolated static func isBookDetailTwoColumn(width: CGFloat) -> Bool {
        width.isFinite && width >= bookDetailSplitThreshold
    }

    nonisolated static func hudConstrainedWidth(for containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return readerHUDMaxWidth }
        return min(containerWidth, readerHUDMaxWidth)
    }

    /// True when a portrait wallpaper image is displayed in a wide landscape viewport and risks heavy cropping.
    nonisolated static func shouldUseAmbientLandscapeExtend(
        imageSize: CGSize,
        viewportSize: CGSize,
        mode: LandscapeWallpaperFitMode
    ) -> Bool {
        guard mode == .ambientExtend,
              imageSize.width > 0, imageSize.height > 0,
              viewportSize.width > 0, viewportSize.height > 0 else {
            return false
        }
        let imageAspect = imageSize.width / imageSize.height
        let viewportAspect = viewportSize.width / viewportSize.height
        return viewportAspect > 1.15 && imageAspect < 0.92
    }
}

// MARK: - View Helpers

extension View {
    /// Centers wide-screen scrollable content to a comfortable measure while leaving narrow screens untouched.
    func adaptiveCenteredContent(maxWidth: CGFloat = AdaptiveLayoutMetrics.centeredFormMaxWidth) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }

    /// Constrains floating HUD capsules on wide iPad screens while keeping full-width on iPhone.
    func adaptiveHUDWidth(maxWidth: CGFloat = AdaptiveLayoutMetrics.readerHUDMaxWidth) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }

    /// Pointer hover lift feedback for iPad trackpad / mouse users.
    @ViewBuilder
    func ipadHoverLift() -> some View {
        hoverEffect(.lift)
    }

    /// Pointer hover highlight feedback for iPad trackpad / mouse users.
    @ViewBuilder
    func ipadHoverHighlight() -> some View {
        hoverEffect(.highlight)
    }

    /// Captures the exact `UIWindowScene` hosting this SwiftUI view so multi-window
    /// and external-display brightness/scale operations target the owning screen.
    func onWindowSceneChange(_ action: @escaping @MainActor (UIWindowScene?) -> Void) -> some View {
        background(
            WindowSceneObserverView(onChange: action)
                .allowsHitTesting(false)
                .frame(width: 0, height: 0)
        )
    }
}

// MARK: - Multi-Window & External Display Scene Resolver

@MainActor
enum WindowSceneResolver {
    static func activeWindowScene(preferring preferred: UIWindowScene? = nil) -> UIWindowScene? {
        if let preferred {
            return preferred
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyActive = scenes.first(where: {
            $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow)
        }) {
            return keyActive
        }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active
        }
        if let foreground = scenes.first(where: { $0.activationState == .foregroundInactive }) {
            return foreground
        }
        return scenes.first
    }

    static func screen(for preferred: UIWindowScene? = nil) -> UIScreen? {
        activeWindowScene(preferring: preferred)?.screen
    }

    static func displayScale(for view: UIView?) -> CGFloat {
        if let sceneScale = view?.window?.windowScene?.screen.scale, sceneScale > 0 {
            return sceneScale
        }
        if let traitScale = view?.traitCollection.displayScale, traitScale > 0 {
            return traitScale
        }
        if let activeScale = screen()?.scale, activeScale > 0 {
            return activeScale
        }
        return 2.0
    }
}

private struct WindowSceneObserverView: UIViewRepresentable {
    let onChange: @MainActor (UIWindowScene?) -> Void

    final class ProbeView: UIView {
        var onSceneChange: (@MainActor (UIWindowScene?) -> Void)?
        private weak var lastReportedScene: UIWindowScene?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            let current = window?.windowScene
            guard current !== lastReportedScene else { return }
            lastReportedScene = current
            let callback = onSceneChange
            DispatchQueue.main.async {
                callback?(current)
            }
        }
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.onSceneChange = onChange
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onSceneChange = onChange
        uiView.reportIfNeeded()
    }
}
