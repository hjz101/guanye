import SwiftUI
import UIKit

// MARK: - Shared Live Status Snapshot Helper

@MainActor
private final class MarginStatusClockBridge: ObservableObject {
    @Published var snapshot: ReaderStatusTicker.Snapshot = ReaderStatusTicker.shared.snapshot
    private var isRegistered = false
    private var currentNeedsSeconds = false

    func start(needsSeconds: Bool = false) {
        if isRegistered && currentNeedsSeconds == needsSeconds { return }
        isRegistered = true
        currentNeedsSeconds = needsSeconds
        snapshot = ReaderStatusTicker.shared.snapshot
        ReaderStatusTicker.shared.register(owner: self, needsSeconds: needsSeconds) { [weak self] in
            self?.snapshot = ReaderStatusTicker.shared.snapshot
        }
    }

    func stop() {
        guard isRegistered else { return }
        isRegistered = false
        currentNeedsSeconds = false
        ReaderStatusTicker.shared.unregisterByID(ObjectIdentifier(self))
    }

    deinit {
        let id = ObjectIdentifier(self)
        Task { @MainActor in
            ReaderStatusTicker.shared.unregisterByID(id)
        }
    }
}

// MARK: - Shared SwiftUI Widget Content Renderer

private struct MarginBatteryMiniView: View {
    let level: Float
    let isCharging: Bool
    let color: Color
    var numberText: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                        .strokeBorder(color.opacity(0.85), lineWidth: 1)
                        .frame(width: 20, height: 10)
                    RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                        .fill(color)
                        .frame(width: max(2, 16 * CGFloat(min(max(level, 0.05), 1.0))), height: 6)
                        .padding(.leading, 2)
                }
                RoundedRectangle(cornerRadius: 0.8)
                    .fill(color.opacity(0.75))
                    .frame(width: 1.6, height: 4)
            }
            .overlay {
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 6, weight: .bold))
                        .foregroundStyle(color)
                }
            }
            if let numberText {
                Text(numberText)
                    .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                    .foregroundStyle(color)
            }
        }
    }
}

@MainActor
private enum MarginWidgetSwiftUIRenderer {
    static func displayText(
        for widget: ReaderFreeMarginWidget,
        context: ReaderMarginDisplayContext,
        snapshot: ReaderStatusTicker.Snapshot
    ) -> String {
        context.formattedText(
            for: widget,
            timeText: snapshot.timeText,
            timeWithSecondsText: snapshot.timeWithSecondsText,
            dateText: snapshot.dateText,
            weekdayText: snapshot.weekdayText,
            batteryPercentText: snapshot.batteryPercentText,
            customDateString: { ReaderStatusTicker.formattedCustomDate(pattern: $0) }
        )
    }

    static func estimatedNaturalSize(
        for widget: ReaderFreeMarginWidget,
        headerFooter: ReaderHeaderFooterConfig,
        context: ReaderMarginDisplayContext,
        snapshot: ReaderStatusTicker.Snapshot,
        metrics: ReaderMarginLayoutEngine.CanvasMetrics
    ) -> CGSize {
        let fontSize = CGFloat(min(max(widget.fontSize ?? headerFooter.fontSize, 8), 22))
        let capsulePadW: CGFloat = headerFooter.chromeStyle == .glassCapsule ? 16 : 0
        let capsulePadH: CGFloat = headerFooter.chromeStyle == .glassCapsule ? 5 : 0
        if widget.kind.isBarKind {
            let h: CGFloat = widget.kind == .batteryBar ? 4 : max(1.0, headerFooter.resolvedProgressBarHeight)
            return CGSize(width: metrics.usableWidth, height: h)
        }
        if widget.kind == .battery {
            return CGSize(width: 24 + capsulePadW, height: max(12, fontSize) + capsulePadH)
        }
        let text = displayText(for: widget, context: context, snapshot: snapshot)
        let font = UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        let textW = (text as NSString).size(withAttributes: [.font: font]).width
        let extraIconW: CGFloat = (widget.kind == .timeAndBattery || widget.kind == .batteryIconWithNumber) ? 28 : 0
        return CGSize(width: ceil(textW + extraIconW + 6) + capsulePadW, height: ceil(font.lineHeight) + capsulePadH)
    }

    @ViewBuilder
    static func contentView(
        widget: ReaderFreeMarginWidget,
        headerFooter: ReaderHeaderFooterConfig,
        context: ReaderMarginDisplayContext,
        snapshot: ReaderStatusTicker.Snapshot,
        placed: ReaderMarginLayoutEngine.PlacedGeometry,
        textColor: Color,
        accentColor: Color? = nil
    ) -> some View {
        let opacity = min(max(widget.opacity ?? headerFooter.opacity, 0.15), 1.0)
        let fontSize = CGFloat(min(max(widget.fontSize ?? headerFooter.fontSize, 8), 22))
        let ink = textColor.opacity(opacity)

        if widget.kind.isBarKind {
            let isProgress = (widget.kind == .progressBar)
            let ratio: CGFloat = widget.kind == .batteryBar
                ? CGFloat(min(max(snapshot.batteryLevel, 0.04), 1.0))
                : CGFloat(min(max(context.chapterProgressFraction, 0.04), 1.0))
            let barHeight = isProgress ? max(1.0, headerFooter.resolvedProgressBarHeight) : max(3, placed.unrotatedSize.height)
            let radius = isProgress ? headerFooter.resolvedProgressBarCornerRadius : barHeight * 0.5
            let trackColor: Color = {
                if isProgress, let hex = headerFooter.progressBarTrackColorHex, let ui = UIColor(hexString: hex) {
                    return Color(uiColor: ui)
                }
                return textColor.opacity(0.14)
            }()
            let fillColor: Color = {
                if isProgress, let hex = headerFooter.progressBarFillColorHex, let ui = UIColor(hexString: hex) {
                    return Color(uiColor: ui)
                }
                if isProgress, let accentColor {
                    return accentColor.opacity(headerFooter.progressBarStyle == .glowCapsule ? 0.90 : 0.82)
                }
                return textColor.opacity(min(1.0, 0.48 * opacity / 0.55))
            }()
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(trackColor)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(5, placed.unrotatedSize.width * ratio))
                    .shadow(
                        color: (isProgress && headerFooter.progressBarStyle == .glowCapsule) ? fillColor.opacity(0.55) : .clear,
                        radius: 4,
                        x: 0,
                        y: 0
                    )
            }
            .frame(width: placed.unrotatedSize.width, height: barHeight)
        } else {
            let align: Alignment = switch widget.anchor {
            case .leading: .leading
            case .center: .center
            case .trailing: .trailing
            }
            let inner = HStack(spacing: 5) {
                if widget.kind == .battery {
                    MarginBatteryMiniView(level: snapshot.batteryLevel, isCharging: snapshot.isCharging, color: ink)
                } else if widget.kind == .batteryIconWithNumber {
                    MarginBatteryMiniView(
                        level: snapshot.batteryLevel,
                        isCharging: snapshot.isCharging,
                        color: ink,
                        numberText: snapshot.batteryPercentText
                    )
                } else {
                    Text(displayText(for: widget, context: context, snapshot: snapshot))
                        .font(.system(size: fontSize, weight: .regular).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    if widget.kind == .timeAndBattery {
                        MarginBatteryMiniView(level: snapshot.batteryLevel, isCharging: snapshot.isCharging, color: ink)
                    }
                }
            }
            .frame(maxWidth: placed.unrotatedSize.width, alignment: align)

            if headerFooter.chromeStyle == .glassCapsule {
                inner
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(textColor.opacity(0.065), in: Capsule())
            } else {
                inner
            }
        }
    }
}

// MARK: - Non-Interactive Overlay for Vertical Continuous Scroll Reader

struct ReaderMarginStatusOverlay: View {
    let headerFooter: ReaderHeaderFooterConfig
    let displayContext: ReaderMarginDisplayContext
    let textColor: Color
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let showTimeAndBattery: Bool

    @StateObject private var clock = MarginStatusClockBridge()
    @State private var measuredSafeAreaInsets: EdgeInsets = .init()

    private var activeWidgets: [ReaderFreeMarginWidget] {
        if headerFooter.layoutMode == .freeCanvas {
            return headerFooter.activeFreeWidgets(isChapterFirstPage: displayContext.pageIndex == 0)
        }
        return headerFooter.seededFreeWidgetsFromClassic()
    }

    private var needsSecondUpdates: Bool {
        activeWidgets.contains(where: { $0.kind.needsSecondTicker })
    }

    var body: some View {
        ZStack {
            GeometryReader { safeGeo in
                Color.clear
                    .onAppear { measuredSafeAreaInsets = safeGeo.safeAreaInsets }
                    .onChange(of: safeGeo.safeAreaInsets) { _, newVal in measuredSafeAreaInsets = newVal }
            }

            GeometryReader { fullGeo in
                let safeInsets = UIEdgeInsets(
                    top: measuredSafeAreaInsets.top,
                    left: measuredSafeAreaInsets.leading,
                    bottom: measuredSafeAreaInsets.bottom,
                    right: measuredSafeAreaInsets.trailing
                )
                let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                    boundsSize: fullGeo.size,
                    safeInsets: safeInsets,
                    leftMargin: leftMargin,
                    rightMargin: rightMargin,
                    headerHeight: CGFloat(headerFooter.headerHeight),
                    footerHeight: CGFloat(headerFooter.footerHeight)
                )
                let liveContext = ReaderMarginDisplayContext(
                    bookTitle: displayContext.bookTitle,
                    chapterTitle: displayContext.chapterTitle,
                    pageIndex: displayContext.pageIndex,
                    pageCount: displayContext.pageCount,
                    chapterIndex: displayContext.chapterIndex,
                    totalChapters: displayContext.totalChapters,
                    chapterProgressText: displayContext.chapterProgressText,
                    sessionReadingMinutes: clock.snapshot.sessionReadingMinutes,
                    remainingChapterMinutes: displayContext.remainingChapterMinutes,
                    chapterProgressFractionOverride: displayContext.chapterProgressFractionOverride
                )

                ZStack(alignment: .topLeading) {
                    ForEach(activeWidgets) { widget in
                        if shouldDisplay(widget.kind) {
                            let natural = MarginWidgetSwiftUIRenderer.estimatedNaturalSize(
                                for: widget,
                                headerFooter: headerFooter,
                                context: liveContext,
                                snapshot: clock.snapshot,
                                metrics: metrics
                            )
                            let effectiveWidget: ReaderFreeMarginWidget = {
                                var copy = widget
                                if widget.kind == .progressBar {
                                    let customRatio = min(max(headerFooter.progressBarWidthRatio, 0.2), 1.0)
                                    if abs(customRatio - 1.0) > 0.01 {
                                        copy.widthRatio = customRatio
                                    }
                                }
                                return copy
                            }()
                            let placed = ReaderMarginLayoutEngine.placement(
                                for: effectiveWidget,
                                naturalSize: natural,
                                in: metrics
                            )
                            MarginWidgetSwiftUIRenderer.contentView(
                                widget: effectiveWidget,
                                headerFooter: headerFooter,
                                context: liveContext,
                                snapshot: clock.snapshot,
                                placed: placed,
                                textColor: textColor,
                                accentColor: Color.accentColor
                            )
                            .rotationEffect(.degrees(widget.rotationDegrees))
                            .position(placed.center)
                        }
                    }
                }
                .frame(width: fullGeo.size.width, height: fullGeo.size.height, alignment: .topLeading)
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .onAppear { clock.start(needsSeconds: needsSecondUpdates) }
        .onChange(of: needsSecondUpdates) { _, needs in clock.start(needsSeconds: needs) }
        .onDisappear { clock.stop() }
    }

    private func shouldDisplay(_ kind: ReaderFreeWidgetKind) -> Bool {
        switch kind {
        case .time, .timeWithSeconds, .battery, .batteryPercent, .batteryIconWithNumber, .batteryBar, .timeAndBattery:
            return showTimeAndBattery || headerFooter.layoutMode == .freeCanvas
        default:
            return true
        }
    }
}

// MARK: - QiYue-Style Fullscreen Drag-and-Snap Editor Overlay (Zero Top/Bottom Obstruction)

struct ReaderFreeMarginEditorOverlay: View {
    private enum EditorPageScope: String, CaseIterable, Identifiable {
        case firstPage = "首页"
        case bodyPage = "正文"

        var id: String { rawValue }
    }

    let initialConfig: ReaderHeaderFooterConfig
    let displayContext: ReaderMarginDisplayContext
    let textColor: Color
    let palette: AppSkinPalette
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let onCommit: (ReaderHeaderFooterConfig) -> Void
    let onCancel: () -> Void

    @State private var draft: ReaderHeaderFooterConfig
    @State private var scope: EditorPageScope = .bodyPage
    @State private var selectedWidgetID: UUID?
    @State private var editingWidgetID: UUID?
    @State private var showAddComponentSheet = false
    @State private var showHeightSheet = false

    @State private var draggingWidgetID: UUID?
    @State private var dragStartRatio: (x: Double, y: Double)?
    @State private var headerDragStartHeight: Double?
    @State private var footerDragStartHeight: Double?
    @State private var measuredSafeAreaInsets: EdgeInsets = .init()
    @State private var verticalGuideX: CGFloat?
    @State private var horizontalGuideY: CGFloat?
    @State private var lastSnapSignature: String = ""
    @StateObject private var clock = MarginStatusClockBridge()

    init(
        initialConfig: ReaderHeaderFooterConfig,
        displayContext: ReaderMarginDisplayContext,
        textColor: Color,
        palette: AppSkinPalette,
        leftMargin: CGFloat,
        rightMargin: CGFloat,
        onCommit: @escaping (ReaderHeaderFooterConfig) -> Void,
        onCancel: @escaping () -> Void
    ) {
        var prepared = initialConfig
        if prepared.layoutMode == .classicGrid || prepared.freeWidgets.isEmpty {
            prepared.freeWidgets = prepared.seededFreeWidgetsFromClassic()
            prepared.layoutMode = .freeCanvas
        }
        if prepared.firstPageWidgets.isEmpty {
            prepared.firstPageWidgets = prepared.seededFirstPageWidgetsFromClassic()
        }
        self.initialConfig = initialConfig
        self.displayContext = displayContext
        self.textColor = textColor
        self.palette = palette
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draft = State(initialValue: prepared)
    }

    private var activeWidgets: [ReaderFreeMarginWidget] {
        scope == .firstPage ? draft.firstPageWidgets : draft.freeWidgets
    }

    private func setActiveWidgets(_ newWidgets: [ReaderFreeMarginWidget]) {
        if scope == .firstPage {
            draft.useSeparateFirstPageLayout = true
            draft.firstPageWidgets = newWidgets
        } else {
            draft.freeWidgets = newWidgets
        }
    }

    private var needsSecondUpdates: Bool {
        activeWidgets.contains(where: { $0.kind.needsSecondTicker })
    }

    var body: some View {
        ZStack {
            GeometryReader { safeGeo in
                Color.clear
                    .onAppear { measuredSafeAreaInsets = safeGeo.safeAreaInsets }
                    .onChange(of: safeGeo.safeAreaInsets) { _, newVal in measuredSafeAreaInsets = newVal }
            }
            .allowsHitTesting(false)

            GeometryReader { fullGeo in
                let safeInsets = UIEdgeInsets(
                    top: measuredSafeAreaInsets.top,
                    left: measuredSafeAreaInsets.leading,
                    bottom: measuredSafeAreaInsets.bottom,
                    right: measuredSafeAreaInsets.trailing
                )
                let fullBoundsSize = fullGeo.size
                let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                    boundsSize: fullBoundsSize,
                    safeInsets: safeInsets,
                    leftMargin: leftMargin,
                    rightMargin: rightMargin,
                    headerHeight: CGFloat(draft.headerHeight),
                    footerHeight: CGFloat(draft.footerHeight)
                )
                let liveContext = ReaderMarginDisplayContext(
                    bookTitle: displayContext.bookTitle,
                    chapterTitle: displayContext.chapterTitle,
                    pageIndex: scope == .firstPage ? 0 : max(1, displayContext.pageIndex),
                    pageCount: displayContext.pageCount,
                    chapterIndex: displayContext.chapterIndex,
                    totalChapters: displayContext.totalChapters,
                    chapterProgressText: displayContext.chapterProgressText,
                    sessionReadingMinutes: clock.snapshot.sessionReadingMinutes,
                    remainingChapterMinutes: displayContext.remainingChapterMinutes,
                    chapterProgressFractionOverride: displayContext.chapterProgressFractionOverride
                )

                ZStack {
                    // Clear full-canvas tap catcher to deselect without obscuring live novel text
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(AppMotion.snappy) {
                                selectedWidgetID = nil
                            }
                        }

                    // Adjustable Header & Footer Zone Boundary Lines (draggable vertically!)
                    zoneHeightBoundaryRuler(
                        label: "页眉高度 \(Int(draft.headerHeight.rounded()))pt",
                        y: metrics.headerBandBottomY,
                        width: fullBoundsSize.width,
                        isHeader: true
                    )

                    zoneHeightBoundaryRuler(
                        label: "页脚高度 \(Int(draft.footerHeight.rounded()))pt",
                        y: metrics.footerBandTopY,
                        width: fullBoundsSize.width,
                        isHeader: false
                    )

                    // Magnetic Snap Alignment Guides
                    Group {
                        if let vx = verticalGuideX {
                            Path { p in
                                p.move(to: CGPoint(x: vx, y: metrics.fullScreenRect.minY))
                                p.addLine(to: CGPoint(x: vx, y: metrics.fullScreenRect.maxY))
                            }
                            .stroke(palette.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                        }

                        if let hy = horizontalGuideY {
                            Path { p in
                                p.move(to: CGPoint(x: metrics.fullScreenRect.minX, y: hy))
                                p.addLine(to: CGPoint(x: metrics.fullScreenRect.maxX, y: hy))
                            }
                            .stroke(palette.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.12), value: verticalGuideX != nil)
                    .animation(.easeOut(duration: 0.12), value: horizontalGuideY != nil)

                    // Center Floating Liquid Glass Controls (keeps top header & bottom footer 100% unobstructed!)
                    centerFloatingControlCluster
                        .zIndex(5)

                    // Draggable Live Header/Footer Widgets (above center cluster so dragging across center never clips)
                    ForEach(activeWidgets) { widget in
                        draggableWidgetView(
                            widget: widget,
                            context: liveContext,
                            metrics: metrics
                        )
                    }
                }
                .frame(width: fullBoundsSize.width, height: fullBoundsSize.height)
                .background {
                    // iPad hardware keyboard fine-nudge shortcuts (2pt steps) + Esc to exit
                    Group {
                        Button("") { nudgeSelected(dxPt: -2, dyPt: 0, metrics: metrics) }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Button("") { nudgeSelected(dxPt: 2, dyPt: 0, metrics: metrics) }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                        Button("") { nudgeSelected(dxPt: 0, dyPt: -2, metrics: metrics) }
                            .keyboardShortcut(.upArrow, modifiers: [])
                        Button("") { nudgeSelected(dxPt: 0, dyPt: 2, metrics: metrics) }
                            .keyboardShortcut(.downArrow, modifiers: [])
                        Button("") { commitAndExit() }
                            .keyboardShortcut(.escape, modifiers: [])
                    }
                    .opacity(0.001)
                    .frame(width: 0, height: 0)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showAddComponentSheet) {
            addComponentSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(item: Binding(
            get: { editingWidgetID.flatMap { id in activeWidgets.first(where: { $0.id == id }) } },
            set: { newVal in editingWidgetID = newVal?.id }
        )) { widget in
            editComponentSheet(widgetID: widget.id)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $showHeightSheet) {
            heightAdjustmentSheet
                .presentationDetents([.fraction(0.38), .medium])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .onAppear {
            ReaderMarginEditorSession.isActive = true
            clock.start(needsSeconds: needsSecondUpdates)
        }
        .onChange(of: needsSecondUpdates) { _, needs in
            clock.start(needsSeconds: needs)
        }
        .onDisappear {
            ReaderMarginEditorSession.isActive = false
            clock.stop()
        }
    }

    // MARK: - Center Floating Controls (QiYue 1:1 Unobstructed Layout)

    private var centerFloatingControlCluster: some View {
        VStack(spacing: 10) {
            // 1. 首页 | 正文 segmented pill
            HStack(spacing: 4) {
                ForEach(EditorPageScope.allCases) { tab in
                    let isSelected = (scope == tab)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            scope = tab
                            selectedWidgetID = nil
                            if tab == .firstPage {
                                draft.useSeparateFirstPageLayout = true
                            }
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(
                                isSelected ? palette.accent : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)

            // 2. + 添加组件 pill
            Button {
                showAddComponentSheet = true
            } label: {
                Label("添加组件", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .ipadHoverLift()

            // 3. 退出编辑 + 高度/更多 pill row
            HStack(spacing: 8) {
                Button {
                    commitAndExit()
                } label: {
                    Label("退出编辑", systemImage: "arrow.right.to.line")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .ipadHoverLift()

                Button {
                    showHeightSheet = true
                } label: {
                    Image(systemName: "arrow.up.and.down.text.horizontal")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44)
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .ipadHoverLift()
                .accessibilityLabel("调节页眉与页脚高度")

                Menu {
                    Button {
                        showHeightSheet = true
                    } label: {
                        Label("调节页眉 / 页脚高度", systemImage: "arrow.up.and.down.text.horizontal")
                    }

                    Button {
                        withAnimation(AppMotion.snappy) {
                            if scope == .firstPage {
                                draft.firstPageWidgets = ReaderHeaderFooterConfig.default.seededFirstPageWidgetsFromClassic()
                            } else {
                                draft.freeWidgets = ReaderHeaderFooterConfig.default.seededFreeWidgetsFromClassic()
                            }
                            draft.headerHeight = 28
                            draft.footerHeight = 26
                            selectedWidgetID = nil
                        }
                    } label: {
                        Label("恢复默认排版与高度", systemImage: "arrow.counterclockwise")
                    }

                    Button {
                        var classic = draft
                        classic.layoutMode = .classicGrid
                        onCommit(classic)
                    } label: {
                        Label("切回经典六宫格", systemImage: "square.grid.3x2")
                    }

                    Divider()

                    Button(role: .destructive) {
                        withAnimation(AppMotion.snappy) {
                            setActiveWidgets([])
                            selectedWidgetID = nil
                        }
                    } label: {
                        Label("清空当前\(scope.rawValue)所有组件", systemImage: "trash")
                    }

                    Button(role: .cancel) {
                        onCancel()
                    } label: {
                        Label("放弃本次修改", systemImage: "xmark")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 44, height: 44)
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .accessibilityLabel("更多排版操作")
            }
        }
    }

    // MARK: - Draggable Header / Footer Height Boundary Line

    private func zoneHeightBoundaryRuler(
        label: String,
        y: CGFloat,
        width: CGFloat,
        isHeader: Bool
    ) -> some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 12, y: 18))
                p.addLine(to: CGPoint(x: max(24, width - 12), y: 18))
            }
            .stroke(palette.accent.opacity(0.32), style: StrokeStyle(lineWidth: 0.9, dash: [5, 4]))

            HStack(spacing: 4) {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 8.5, weight: .bold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.cardSurface.opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.accent.opacity(0.35), lineWidth: 0.7))
        }
        .frame(width: width, height: 36)
        .contentShape(Rectangle())
        .position(x: width * 0.5, y: y)
        .zIndex(3)
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if isHeader {
                        if headerDragStartHeight == nil { headerDragStartHeight = draft.headerHeight }
                        let base = headerDragStartHeight ?? draft.headerHeight
                        draft.headerHeight = min(max(0, (base + Double(value.translation.height)).rounded()), 72)
                    } else {
                        if footerDragStartHeight == nil { footerDragStartHeight = draft.footerHeight }
                        let base = footerDragStartHeight ?? draft.footerHeight
                        draft.footerHeight = min(max(0, (base - Double(value.translation.height)).rounded()), 72)
                    }
                }
                .onEnded { _ in
                    headerDragStartHeight = nil
                    footerDragStartHeight = nil
                }
        )
    }

    // MARK: - Draggable Widget Box (Matching Video Rounded Translucent Boxes)

    private func draggableWidgetView(
        widget: ReaderFreeMarginWidget,
        context: ReaderMarginDisplayContext,
        metrics: ReaderMarginLayoutEngine.CanvasMetrics
    ) -> some View {
        let isSelected = (selectedWidgetID == widget.id || editingWidgetID == widget.id)
        let isDragging = (draggingWidgetID == widget.id)
        let natural = MarginWidgetSwiftUIRenderer.estimatedNaturalSize(
            for: widget,
            headerFooter: draft,
            context: context,
            snapshot: clock.snapshot,
            metrics: metrics
        )
        var effectiveWidget = widget
        if widget.kind == .progressBar {
            let customRatio = min(max(draft.progressBarWidthRatio, 0.2), 1.0)
            if abs(customRatio - 1.0) > 0.01 {
                effectiveWidget.widthRatio = customRatio
            }
        }
        let placed = ReaderMarginLayoutEngine.placement(
            for: effectiveWidget,
            naturalSize: natural,
            in: metrics
        )

        return ZStack {
            MarginWidgetSwiftUIRenderer.contentView(
                widget: effectiveWidget,
                headerFooter: draft,
                context: context,
                snapshot: clock.snapshot,
                placed: placed,
                textColor: textColor,
                accentColor: palette.accent
            )
            .rotationEffect(.degrees(widget.rotationDegrees))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(minWidth: 44, minHeight: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? palette.accent.opacity(0.16) : palette.inkPrimary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? palette.accent : palette.inkMuted.opacity(0.28),
                    style: StrokeStyle(lineWidth: isSelected ? 1.4 : 0.8, dash: isSelected ? [4, 3] : [])
                )
        )
        .scaleEffect(isDragging ? 1.05 : 1.0)
        .shadow(color: palette.shelfShadow.opacity(isDragging ? 0.25 : 0.0), radius: 8, y: 4)
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isDragging)
        .position(placed.center)
        .zIndex(isDragging ? 30 : (isSelected ? 15 : 8))
        .onTapGesture {
            selectedWidgetID = widget.id
            editingWidgetID = widget.id
        }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    if draggingWidgetID != widget.id {
                        draggingWidgetID = widget.id
                        selectedWidgetID = widget.id
                        dragStartRatio = (widget.xRatio, widget.yRatio)
                    }
                    guard let start = dragStartRatio else { return }
                    var list = activeWidgets
                    guard let idx = list.firstIndex(where: { $0.id == widget.id }) else { return }
                    let rawX = start.x + Double(value.translation.width / max(1, metrics.usableWidth))
                    let rawY = start.y + Double(value.translation.height / max(1, metrics.usableHeight))
                    let snapped = ReaderMarginLayoutEngine.snap(
                        rawXRatio: rawX,
                        rawYRatio: rawY,
                        widgetID: widget.id,
                        siblings: list,
                        in: metrics
                    )
                    list[idx].xRatio = snapped.xRatio
                    list[idx].yRatio = snapped.yRatio
                    setActiveWidgets(list)
                    verticalGuideX = snapped.verticalGuideX
                    horizontalGuideY = snapped.horizontalGuideY

                    let sig = "\(snapped.verticalGuideX.map { Int($0.rounded()) } ?? -1)|\(snapped.horizontalGuideY.map { Int($0.rounded()) } ?? -1)"
                    if snapped.didSnap && sig != lastSnapSignature {
                        lastSnapSignature = sig
                        UISelectionFeedbackGenerator().selectionChanged()
                    } else if !snapped.didSnap {
                        lastSnapSignature = ""
                    }
                }
                .onEnded { _ in
                    draggingWidgetID = nil
                    dragStartRatio = nil
                    verticalGuideX = nil
                    horizontalGuideY = nil
                    lastSnapSignature = ""
                }
        )
    }

    // MARK: - Sheet 1: Add Component Picker (6 Categories, 21 Types)

    private var addComponentSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("添加后可继续摆放")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("新组件会先出现在页面中央右侧，返回画布后可单指拖到页眉、页脚或任意位置。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }

                    ForEach(ReaderFreeWidgetCategory.allCases) { category in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(category.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)

                            MarginFlowTagLayout(spacing: 8) {
                                ForEach(ReaderFreeWidgetKind.pickerCases(in: category)) { kind in
                                    Button {
                                        addWidget(kind: kind)
                                        showAddComponentSheet = false
                                    } label: {
                                        Text(kind.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .background(palette.cardElevated, in: Capsule())
                                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .studyCanvas(palette)
            .navigationTitle("添加\(scope.rawValue)组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { showAddComponentSheet = false }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
    }

    // MARK: - Sheet 2: Edit Selected Component (Live Real-Time Preview Behind Sheet!)

    private func editComponentSheet(widgetID: UUID) -> some View {
        let currentIndex = activeWidgets.firstIndex(where: { $0.id == widgetID })
        let widget = currentIndex.map { activeWidgets[$0] }

        return NavigationStack {
            ScrollView {
                if let idx = currentIndex, let widget {
                    let fontBinding = Binding<Double>(
                        get: { activeWidgets.indices.contains(idx) ? (activeWidgets[idx].fontSize ?? draft.fontSize) : draft.fontSize },
                        set: { newVal in
                            var list = activeWidgets
                            guard list.indices.contains(idx) else { return }
                            list[idx].fontSize = newVal
                            setActiveWidgets(list)
                        }
                    )
                    let opacityBinding = Binding<Double>(
                        get: { activeWidgets.indices.contains(idx) ? (activeWidgets[idx].opacity ?? draft.opacity) : draft.opacity },
                        set: { newVal in
                            var list = activeWidgets
                            guard list.indices.contains(idx) else { return }
                            list[idx].opacity = newVal
                            setActiveWidgets(list)
                        }
                    )
                    let widthBinding = Binding<Double>(
                        get: { activeWidgets.indices.contains(idx) ? (activeWidgets[idx].widthRatio ?? (widget.kind == .batteryBar ? 0.22 : 1.0)) : 1.0 },
                        set: { newVal in
                            var list = activeWidgets
                            guard list.indices.contains(idx) else { return }
                            list[idx].widthRatio = newVal
                            setActiveWidgets(list)
                        }
                    )
                    let customTextBinding = Binding<String>(
                        get: { activeWidgets.indices.contains(idx) ? (activeWidgets[idx].customText ?? "") : "" },
                        set: { newVal in
                            var list = activeWidgets
                            guard list.indices.contains(idx) else { return }
                            list[idx].customText = newVal
                            setActiveWidgets(list)
                        }
                    )
                    let customDateBinding = Binding<String>(
                        get: { activeWidgets.indices.contains(idx) ? (activeWidgets[idx].customDateFormat ?? "MM/dd") : "MM/dd" },
                        set: { newVal in
                            var list = activeWidgets
                            guard list.indices.contains(idx) else { return }
                            list[idx].customDateFormat = newVal
                            setActiveWidgets(list)
                        }
                    )

                    VStack(alignment: .leading, spacing: 18) {
                        // Content Type Categorized Selector (updates live page behind sheet immediately!)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("内容类型")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)

                            ForEach(ReaderFreeWidgetCategory.allCases) { category in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(category.rawValue)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)

                                    MarginFlowTagLayout(spacing: 8) {
                                        ForEach(ReaderFreeWidgetKind.pickerCases(in: category)) { kind in
                                            let selected = (widget.kind == kind)
                                            Button {
                                                var list = activeWidgets
                                                guard list.indices.contains(idx) else { return }
                                                list[idx].kind = kind
                                                if kind == .progressBar && list[idx].widthRatio == nil {
                                                    list[idx].widthRatio = 0.85
                                                } else if kind == .batteryBar && list[idx].widthRatio == nil {
                                                    list[idx].widthRatio = 0.22
                                                }
                                                setActiveWidgets(list)
                                            } label: {
                                                Text(kind.displayName)
                                                    .font(.caption.weight(selected ? .semibold : .medium))
                                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 7)
                                                    .background(
                                                        selected ? palette.accent : palette.cardElevated,
                                                        in: Capsule()
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        if widget.kind == .customText {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("自定义文字内容")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                TextField("输入自定义页眉/页脚文本（如：观页书房）", text: customTextBinding)
                                    .font(.subheadline)
                                    .padding(10)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        } else if widget.kind == .customDateFormat {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("自定义日期格式（如 MM/dd、yyyy-MM-dd、MM月dd日）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                TextField("MM/dd", text: customDateBinding)
                                    .font(.subheadline.monospaced())
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(10)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                HStack(spacing: 8) {
                                    ForEach(["MM/dd", "yyyy-MM-dd", "MM月dd日", "M/d E"], id: \.self) { fmt in
                                        Button(fmt) { customDateBinding.wrappedValue = fmt }
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                            .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        Divider().opacity(0.35)

                        // Style Section
                        VStack(alignment: .leading, spacing: 14) {
                            Text("样式")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)

                            if widget.kind.isBarKind {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("宽度比例")
                                            .font(.subheadline)
                                            .foregroundStyle(palette.inkPrimary)
                                        Spacer()
                                        Text("\(Int((widthBinding.wrappedValue * 100).rounded()))%")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    Slider(value: widthBinding, in: 0.15...1.0, step: 0.05)
                                        .tint(palette.accent)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("字号")
                                            .font(.subheadline)
                                            .foregroundStyle(palette.inkPrimary)
                                        Spacer()
                                        Text("\(String(format: "%.1f", fontBinding.wrappedValue))pt")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    Slider(value: fontBinding, in: 9...20, step: 0.5)
                                        .tint(palette.accent)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("透明度")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkPrimary)
                                    Spacer()
                                    Text("\(Int((opacityBinding.wrappedValue * 100).rounded()))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(palette.inkSecondary)
                                }
                                Slider(value: opacityBinding, in: 0.20...1.0, step: 0.05)
                                    .tint(palette.accent)
                            }

                            HStack {
                                Text("对齐锚点")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Picker("对齐锚点", selection: Binding(
                                    get: { activeWidgets.indices.contains(idx) ? activeWidgets[idx].anchor : .leading },
                                    set: { val in
                                        var list = activeWidgets
                                        guard list.indices.contains(idx) else { return }
                                        list[idx].anchor = val
                                        setActiveWidgets(list)
                                    }
                                )) {
                                    ForEach(ReaderMarginHorizontalAnchor.allCases) { anchor in
                                        Text(anchor.displayName).tag(anchor)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 190)
                            }

                            HStack {
                                Text("排列方向")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Picker("排列方向", selection: Binding(
                                    get: { Int((activeWidgets.indices.contains(idx) ? activeWidgets[idx].rotationDegrees : 0).rounded()) },
                                    set: { val in
                                        var list = activeWidgets
                                        guard list.indices.contains(idx) else { return }
                                        list[idx].rotationDegrees = Double(val)
                                        setActiveWidgets(list)
                                    }
                                )) {
                                    Text("横排").tag(0)
                                    Text("左竖").tag(-90)
                                    Text("右竖").tag(90)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 190)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("编辑组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        var list = activeWidgets
                        list.removeAll { $0.id == widgetID }
                        setActiveWidgets(list)
                        editingWidgetID = nil
                        selectedWidgetID = nil
                    } label: {
                        Text("删除")
                            .foregroundStyle(palette.destructiveInk)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        editingWidgetID = nil
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }

    // MARK: - Sheet 3: Adjustable Header & Footer Heights

    private var heightAdjustmentSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("调节页眉与页脚区域高度后，正文上下留白将同步避让，也可直接拖动页面上的虚线标尺。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("页眉高度")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("\(Int(draft.headerHeight.rounded())) pt")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    Slider(value: $draft.headerHeight, in: 0...72, step: 1)
                        .tint(palette.accent)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("页脚高度")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("\(Int(draft.footerHeight.rounded())) pt")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    Slider(value: $draft.footerHeight, in: 0...72, step: 1)
                        .tint(palette.accent)
                }

                HStack {
                    Button("恢复默认 (28 / 26pt)") {
                        draft.headerHeight = 28
                        draft.footerHeight = 26
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    Spacer()
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .studyCanvas(palette)
            .navigationTitle("页眉页脚高度")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showHeightSheet = false }
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    // MARK: - Helpers

    private func addWidget(kind: ReaderFreeWidgetKind) {
        let newWidget = ReaderFreeMarginWidget(
            kind: kind,
            xRatio: 0.78,
            yRatio: 0.52,
            anchor: .center,
            widthRatio: kind == .progressBar ? 0.85 : (kind == .batteryBar ? 0.22 : nil)
        )
        var list = activeWidgets
        list.append(newWidget)
        withAnimation(AppMotion.snappy) {
            setActiveWidgets(list)
            selectedWidgetID = newWidget.id
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func nudgeSelected(dxPt: CGFloat, dyPt: CGFloat, metrics: ReaderMarginLayoutEngine.CanvasMetrics) {
        guard let id = selectedWidgetID else { return }
        var list = activeWidgets
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].xRatio = min(max(0, list[idx].xRatio + Double(dxPt / max(1, metrics.usableWidth))), 1)
        list[idx].yRatio = min(
            max(metrics.screenTopRatio, list[idx].yRatio + Double(dyPt / max(1, metrics.usableHeight))),
            metrics.screenBottomRatio
        )
        setActiveWidgets(list)
    }

    private func commitAndExit() {
        var finalDraft = draft
        finalDraft.layoutMode = .freeCanvas
        // Keep intentional "clear all widgets" empty across JSON decode/fallback hydration.
        if finalDraft.freeWidgets.isEmpty {
            finalDraft.headerLeft = .none
            finalDraft.headerCenter = .none
            finalDraft.headerRight = .none
            finalDraft.footerLeft = .none
            finalDraft.footerCenter = .none
            finalDraft.footerRight = .none
            finalDraft.progressBarStyle = .hidden
        }
        onCommit(finalDraft)
    }
}

// MARK: - Wrapping Tag Layout for Categorized Component Chips

private struct MarginFlowTagLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 360
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Fullscreen Wrapper for Theme Studio ("画布直改")

struct ThemeFreeMarginFullscreenSheet: View {
    let pack: ThemePack
    let isDark: Bool
    let palette: AppSkinPalette
    let onCommit: (ReaderHeaderFooterConfig) -> Void
    let onCancel: () -> Void

    private var paperBackground: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.backgroundHex) {
            return Color(uiColor: ui)
        }
        return isDark ? palette.canvasBottom : palette.canvasTop
    }

    private var paperTextColor: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.textHex) {
            return Color(uiColor: ui)
        }
        return palette.inkPrimary
    }

    var body: some View {
        ZStack {
            paperBackground.ignoresSafeArea()

            // Authentic full-screen Chinese reading specimen behind the drag editor
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("第一章 初入江湖")
                        .font(.bookSerif(size: 24, weight: .bold))
                        .foregroundStyle(paperTextColor)
                        .padding(.top, max(20, CGFloat(pack.headerFooter.headerHeight + 14)))

                    ForEach([
                        "风卷残云，斜阳如血。少年牵马立于古道旁，远眺着漫天黄沙中的孤城，衣袂在暮色里猎猎作响。",
                        "「江湖路远，步步惊心。」老者低声道，指尖拂过案上泛黄的残卷，「若无明灯引路，纵使身怀绝技，也难出这片迷雾。」",
                        "少年紧握剑柄，目光坚定：「既然来了，便不回头。纵有千山阻隔，总要亲眼去看一看山那边的风景。」",
                        "晚风吹动他的斗篷，落日余晖洒在斑驳的城墙上。远处的驼铃声由远及近，在空旷的戈壁上荡开层层回响，预示着一段传奇的开端。",
                        "夜色渐沉，孤城亮起零星灯火。客栈檐角的灯笼随风微晃，映出一行刚劲的墨字，静待过客推门而入。"
                    ], id: \.self) { para in
                        Text("　　\(para)")
                            .font(.bookSerif(size: 19, weight: .regular))
                            .lineSpacing(10)
                            .foregroundStyle(paperTextColor.opacity(0.92))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, max(40, CGFloat(pack.headerFooter.footerHeight + 24)))
                .adaptiveCenteredContent(maxWidth: 680)
            }
            .allowsHitTesting(false)

            ReaderFreeMarginEditorOverlay(
                initialConfig: pack.headerFooter,
                displayContext: .sample,
                textColor: paperTextColor,
                palette: palette,
                leftMargin: 24,
                rightMargin: 24,
                onCommit: onCommit,
                onCancel: onCancel
            )
        }
        .statusBarHidden(false)
    }
}
