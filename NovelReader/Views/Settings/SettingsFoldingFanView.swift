import SwiftData
import SwiftUI
import UIKit

// MARK: - Architectural Folding Fan Geometry (方向 M · 极简现代折扇)

enum SettingsFanModule: Int, CaseIterable, Identifiable, Sendable {
    case appearance = 0
    case sources = 1
    case typography = 2
    case companion = 3
    case cloudSystem = 4

    var id: Int { rawValue }

    var rimTitle: String {
        switch self {
        case .appearance: return "外观"
        case .sources: return "书源"
        case .typography: return "排版"
        case .companion: return "伴读"
        case .cloudSystem: return "云端"
        }
    }

    var headline: String {
        switch self {
        case .appearance: return "外观与主题"
        case .sources: return "书源与书库"
        case .typography: return "阅读与排版"
        case .companion: return "听书与伴读"
        case .cloudSystem: return "云端与系统"
        }
    }

    var symbolName: String {
        switch self {
        case .appearance: return "paintpalette"
        case .sources: return "books.vertical"
        case .typography: return "textformat.size"
        case .companion: return "headphones"
        case .cloudSystem: return "icloud"
        }
    }
}

struct FanBladeSector: Equatable, Sendable {
    let index: Int
    let startDegrees: Double
    let endDegrees: Double

    var midDegrees: Double {
        (startDegrees + endDegrees) * 0.5
    }

    var spanDegrees: Double {
        endDegrees - startDegrees
    }
}

enum FanLayoutGeometry {
    /// Computes smoothly weighted angular sectors radiating from the bottom-right pivot.
    /// `-172°` points upper-left; `-78°` points nearly straight up (94° ergonomic right-thumb arc).
    static func sectors(
        count: Int,
        activeIndex: Int,
        startDegrees: Double = -172,
        endDegrees: Double = -78,
        activeWeight: Double = 2.75
    ) -> [FanBladeSector] {
        guard count > 0 else { return [] }
        let safeActive = min(max(0, activeIndex), count - 1)
        let totalSpan = endDegrees - startDegrees
        let totalWeight = Double(count - 1) + activeWeight
        guard totalWeight > 0 else { return [] }

        var cursor = startDegrees
        var result: [FanBladeSector] = []
        result.reserveCapacity(count)

        for idx in 0..<count {
            let weight = (idx == safeActive) ? activeWeight : 1.0
            let span = totalSpan * (weight / totalWeight)
            let next = cursor + span
            result.append(FanBladeSector(index: idx, startDegrees: cursor, endDegrees: next))
            cursor = next
        }
        return result
    }

    static func point(pivot: CGPoint, radius: CGFloat, angleDegrees: Double) -> CGPoint {
        let rad = angleDegrees * .pi / 180.0
        return CGPoint(
            x: pivot.x + radius * CGFloat(cos(rad)),
            y: pivot.y + radius * CGFloat(sin(rad))
        )
    }
}

/// Animatable architectural fan blade wedge with subtly rounded outer corners.
struct FanBladeSectorShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    let pivot: CGPoint
    let innerRadius: CGFloat
    let outerRadius: CGFloat

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(startDegrees, endDegrees) }
        set {
            startDegrees = newValue.first
            endDegrees = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let startAngle = Angle.degrees(startDegrees)
        let endAngle = Angle.degrees(endDegrees)
        let pInnerStart = FanLayoutGeometry.point(pivot: pivot, radius: innerRadius, angleDegrees: startDegrees)

        path.move(to: pInnerStart)
        path.addArc(
            center: pivot,
            radius: outerRadius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        path.addArc(
            center: pivot,
            radius: innerRadius,
            startAngle: endAngle,
            endAngle: startAngle,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

/// Delicate outer-arc accent highlight along the active fan leaf's rim.
private struct FanOuterRimArcShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    let pivot: CGPoint
    let outerRadius: CGFloat

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(startDegrees, endDegrees) }
        set {
            startDegrees = newValue.first
            endDegrees = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: pivot,
            radius: outerRadius,
            startAngle: .degrees(startDegrees),
            endAngle: .degrees(endDegrees),
            clockwise: false
        )
        return path
    }
}

// MARK: - Interactive Folding Fan Settings Stage (方向 M)

struct SettingsFanPillAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isHighlighted: Bool = false
    var isAlert: Bool = false
    var route: SettingsView.SettingsDetailRoute? = nil
    var customAction: (() -> Void)? = nil
}

struct SettingsFoldingFanStageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let palette: AppSkinPalette
    @Binding var activeModule: SettingsFanModule
    let subtitleForModule: (SettingsFanModule) -> String
    let actionsForModule: (SettingsFanModule) -> [SettingsFanPillAction]
    let secondaryRowForModule: (SettingsFanModule) -> (title: String, badge: String, route: SettingsView.SettingsDetailRoute)?
    let onNavigate: (SettingsView.SettingsDetailRoute) -> Void

    @State private var dragStartModuleIndex: Int?

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        GeometryReader { geo in
            let w = max(280, geo.size.width)
            let h = max(360, geo.size.height)
            let pivot = CGPoint(x: w * 0.80, y: h * 0.88)
            let outerRadius = min(w * 0.86, h * 0.82)
            let innerRadius: CGFloat = 26
            let sectors = FanLayoutGeometry.sectors(
                count: SettingsFanModule.allCases.count,
                activeIndex: activeModule.rawValue
            )

            ZStack {
                // 1. Subtle radial silk-rib texture lines inside the fan silhouette
                fanRibOverlay(pivot: pivot, innerRadius: innerRadius, outerRadius: outerRadius, sectors: sectors)

                // 2. Five animated architectural fan blades (inactive underneath, active unfolded on top)
                ForEach(SettingsFanModule.allCases) { module in
                    let sector = sectors[module.rawValue]
                    let isSelected = (module == activeModule)
                    let bladeRadius = isSelected ? outerRadius + 10 : outerRadius

                    fanBladeLayer(
                        module: module,
                        sector: sector,
                        pivot: pivot,
                        innerRadius: innerRadius,
                        outerRadius: bladeRadius,
                        isSelected: isSelected
                    )
                    .zIndex(isSelected ? 20 : Double(module.rawValue))
                }

                // 3. Upright focal editorial content centered cleanly over the unfolded fan belly
                activeModuleOverlay(width: w, height: h, pivot: pivot, outerRadius: outerRadius)
                    .zIndex(35)

                // 4. Precision pivot rivet pin at bottom-right axis
                pivotRivetView
                    .position(pivot)
                    .zIndex(40)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 22)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) * 0.85 else { return }
                        if dragStartModuleIndex == nil {
                            dragStartModuleIndex = activeModule.rawValue
                        }
                        let base = dragStartModuleIndex ?? activeModule.rawValue
                        let deltaSteps = Int((value.translation.width / 54.0).rounded())
                        let target = min(max(0, base + deltaSteps), SettingsFanModule.allCases.count - 1)
                        if target != activeModule.rawValue, let next = SettingsFanModule(rawValue: target) {
                            selectModule(next)
                        }
                    }
                    .onEnded { _ in
                        dragStartModuleIndex = nil
                    }
            )
        }
        .frame(minHeight: 410, maxHeight: 470)
    }

    @ViewBuilder
    private func fanBladeLayer(
        module: SettingsFanModule,
        sector: FanBladeSector,
        pivot: CGPoint,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        isSelected: Bool
    ) -> some View {
        let shape = FanBladeSectorShape(
            startDegrees: sector.startDegrees,
            endDegrees: sector.endDegrees,
            pivot: pivot,
            innerRadius: innerRadius,
            outerRadius: outerRadius
        )

        let baseFillOpacity: Double = {
            if reduceTransparency { return isSelected ? 0.98 : 0.90 }
            if isDark { return isSelected ? 0.86 : 0.56 }
            return isSelected ? 0.93 : 0.72
        }()

        let rimLabelRadius = outerRadius - 26
        let rimPoint = FanLayoutGeometry.point(
            pivot: pivot,
            radius: rimLabelRadius,
            angleDegrees: sector.midDegrees
        )
        let labelRotation = Angle.degrees(sector.midDegrees + 90)

        ZStack {
            shape
                .fill(isSelected ? palette.cardElevated.opacity(baseFillOpacity) : palette.cardSurface.opacity(baseFillOpacity))
                .overlay(
                    shape.stroke(
                        isSelected ? palette.accent.opacity(isDark ? 0.72 : 0.45) : palette.cardBorder.opacity(isDark ? 0.48 : 0.70),
                        lineWidth: isSelected ? 1.15 : 0.75
                    )
                )
                .overlay(
                    Group {
                        if isSelected {
                            FanOuterRimArcShape(
                                startDegrees: sector.startDegrees + 1.2,
                                endDegrees: sector.endDegrees - 1.2,
                                pivot: pivot,
                                outerRadius: outerRadius - 0.8
                            )
                            .stroke(
                                palette.accent.opacity(isDark ? 0.95 : 0.78),
                                style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                            )
                            .shadow(color: palette.accent.opacity(isDark ? 0.55 : 0.22), radius: 6, y: 1)
                        }
                    }
                )
                .shadow(
                    color: palette.shelfShadow.opacity(isSelected ? (isDark ? 0.45 : 0.16) : (isDark ? 0.25 : 0.08)),
                    radius: isSelected ? 16 : 6,
                    x: -2,
                    y: isSelected ? 6 : 3
                )
                .onTapGesture {
                    selectModule(module)
                }

            // Outer rim station title along the curved fan edge
            Button {
                selectModule(module)
            } label: {
                HStack(spacing: 4) {
                    if isSelected {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(module.rimTitle)
                        .font(.bookSerif(size: isSelected ? 15 : 13, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary.opacity(0.88))
                        .fixedSize()
                }
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .rotationEffect(labelRotation)
            .position(rimPoint)
            .accessibilityLabel("\(module.headline)扇面")
        }
    }

    private func fanRibOverlay(
        pivot: CGPoint,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        sectors: [FanBladeSector]
    ) -> some View {
        Canvas { ctx, _ in
            let ribColor = palette.cardBorder.opacity(isDark ? 0.22 : 0.35)
            // Subtle silk-fold radial spokes inside the fan span
            for step in stride(from: -172.0, through: -78.0, by: 4.7) {
                let p0 = FanLayoutGeometry.point(pivot: pivot, radius: innerRadius + 2, angleDegrees: step)
                let p1 = FanLayoutGeometry.point(pivot: pivot, radius: outerRadius * 0.48, angleDegrees: step)
                var line = Path()
                line.move(to: p0)
                line.addLine(to: p1)
                ctx.stroke(line, with: .color(ribColor), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
    }

    private func activeModuleOverlay(
        width: CGFloat,
        height: CGFloat,
        pivot: CGPoint,
        outerRadius: CGFloat
    ) -> some View {
        let actions = actionsForModule(activeModule)
        let secondary = secondaryRowForModule(activeModule)
        let focalCenter = CGPoint(
            x: max(136, min(width * 0.48, pivot.x - outerRadius * 0.36)),
            y: max(155, pivot.y - outerRadius * 0.46)
        )

        return VStack(spacing: 12) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    Text(String(format: "0%d", activeModule.rawValue + 1))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text(activeModule.headline)
                        .font(.bookSerif(size: 21, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                }

                Text(subtitleForModule(activeModule))
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            // Crisp tactile Liquid Glass pills directly on the unfolded fan face
            fanActionPillsRow(actions: actions)

            if let secondary {
                Button {
                    onNavigate(secondary.route)
                } label: {
                    HStack(spacing: 6) {
                        Text(secondary.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        Text(secondary.badge)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: min(width - 42, 296))
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.cardElevated.opacity(isDark ? 0.74 : 0.82))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(palette.cardBorder.opacity(isDark ? 0.55 : 0.72), lineWidth: 0.7)
                )
        )
        .shadow(color: palette.shelfShadow.opacity(isDark ? 0.35 : 0.10), radius: 14, y: 6)
        .id(activeModule)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .position(focalCenter)
    }

    @ViewBuilder
    private func fanActionPillsRow(actions: [SettingsFanPillAction]) -> some View {
        let rows: [[SettingsFanPillAction]] = actions.count <= 3
            ? [actions]
            : [Array(actions.prefix(2)), Array(actions.dropFirst(2))]

        VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    ForEach(row) { action in
                        Button {
                            if let custom = action.customAction {
                                custom()
                            } else if let route = action.route {
                                onNavigate(route)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if action.isAlert {
                                    Circle()
                                        .fill(palette.destructiveInk)
                                        .frame(width: 6, height: 6)
                                } else if action.isHighlighted {
                                    Circle()
                                        .fill(palette.accent)
                                        .frame(width: 6, height: 6)
                                } else {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                }
                                Text(action.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .contentShape(Capsule())
                            .liquidGlassSurface(
                                palette,
                                in: Capsule(),
                                interactive: true,
                                tintOverride: action.isHighlighted ? palette.accent.opacity(0.18) : nil
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.95))
                    }
                }
            }
        }
    }

    private var pivotRivetView: some View {
        ZStack {
            Circle()
                .fill(palette.cardElevated)
                .frame(width: 22, height: 22)
                .overlay(
                    Circle().strokeBorder(palette.cardBorder, lineWidth: 1.0)
                )
                .shadow(color: palette.shelfShadow.opacity(0.25), radius: 5, y: 2)

            Circle()
                .fill(palette.accent.opacity(0.85))
                .frame(width: 7, height: 7)
        }
        .allowsHitTesting(false)
    }

    private func selectModule(_ next: SettingsFanModule) {
        guard next != activeModule else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
            activeModule = next
        }
    }
}

// MARK: - Clean Level-2 Consolidated Hub Pages (浅一级 · 深二级)

struct SettingsRulesAndPurificationHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var replaceRules: [ReplaceRule]
    @State private var highlightRuleStore = HighlightRuleStore.shared
    @State private var contextualStore = ContextualTypesettingStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var enabledReplaceCount: Int {
        replaceRules.filter(\.isEnabled).count
    }

    var body: some View {
        let readerPaper = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
        let activeContextual = contextualStore.enabledFeatureCount(themePaper: readerPaper)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel("文本净化与标注")
                VStack(spacing: 0) {
                    NavigationLink { ReplaceRulesView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsReplace,
                            title: "正文净化规则",
                            badge: "\(enabledReplaceCount) 启用",
                            accentBadge: enabledReplaceCount > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { HighlightRulesView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsHighlight,
                            title: "正文高亮规则",
                            badge: "\(highlightRuleStore.enabledCount) 启用",
                            accentBadge: highlightRuleStore.enabledCount > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)

                sectionLabel("智能精排")
                VStack(spacing: 0) {
                    NavigationLink { ContextualTypesettingView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsContextualTypesetting,
                            title: "语境排版",
                            badge: contextualStore.statusBadgeText(themePaper: readerPaper),
                            accentBadge: activeContextual > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { WebNovelSmartFormatSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsSmartFormat,
                            title: "网文智能排版净化",
                            badge: WebNovelSmartFormatStore.shared.statusBadgeText,
                            accentBadge: WebNovelSmartFormatStore.shared.isEnabled
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    if UIDevice.current.userInterfaceIdiom == .pad {
                        Divider().opacity(0.28).padding(.leading, 44)
                        NavigationLink { IPadLayoutSettingsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                systemImage: "ipad.landscape",
                                title: "iPad 大屏布局与交互",
                                badge: settings.ipadNavigationStyle.displayName
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("排版规则与净化")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsSyncAndBackupHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel("推荐方案")
                VStack(spacing: 0) {
                    NavigationLink { GuanyeCloudSpaceView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsICloud,
                            title: "观页云空间",
                            badge: ThemeStoreClient.shared.hubUser != nil ? "已登录" : "跨端同步",
                            accentBadge: true
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)

                sectionLabel("其他同步与本地备份")
                VStack(spacing: 0) {
                    NavigationLink { CloudKitSyncSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsICloud,
                            title: "iCloud 跨设备同步",
                            badge: CloudKitSyncService.shared.isEnabled ? "已开启" : "未开启",
                            accentBadge: CloudKitSyncService.shared.isEnabled
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { WebDAVSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsWebDAV,
                            title: "WebDAV 云备份",
                            badge: "配置"
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { LocalBackupTimeMachineView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsTimeMachine,
                            title: "本地备份与时光机",
                            badge: ".guanyebackup"
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("云同步与备份")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsTransferAndStorageHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var cacheBytes: Int64 = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionLabel("导书与离线")
                VStack(spacing: 0) {
                    NavigationLink { WiFiTransferView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsWiFi,
                            title: "局域网 Wi-Fi 传书",
                            badge: "开启",
                            accentBadge: true
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { OfflineDownloadCenterView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsDownloads,
                            title: "离线下载中心",
                            badge: "队列"
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)

                sectionLabel("本地缓存")
                VStack(spacing: 0) {
                    Menu {
                        ForEach(0...ReaderSettingsStore.maxChapterPreloadCount, id: \.self) { count in
                            Button {
                                settings.chapterPreloadCount = count
                            } label: {
                                let label = count == 0 ? "关闭（不自动预缓存）" : "缓存 \(count) 章"
                                if settings.chapterPreloadCount == count {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsChapterCache,
                            title: "章节预加载缓存",
                            badge: settings.chapterPreloadBadgeText,
                            accentBadge: settings.chapterPreloadCount > 0,
                            trailingIcon: "chevron.up.chevron.down",
                            insideMenu: true
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { CacheStorageView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsStorage,
                            title: "缓存与存储空间",
                            badge: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file)
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("传书、下载与缓存")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cacheBytes = await Task.detached(priority: .utility) {
                CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
            }.value
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}
