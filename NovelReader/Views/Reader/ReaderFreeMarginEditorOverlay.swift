import SwiftUI
import UIKit

// MARK: - Shared Live Status Snapshot Helper

@MainActor
private final class MarginStatusClockBridge: ObservableObject {
    @Published var snapshot: ReaderStatusTicker.Snapshot = ReaderStatusTicker.shared.snapshot
    private var isRegistered = false

    func start() {
        guard !isRegistered else { return }
        isRegistered = true
        snapshot = ReaderStatusTicker.shared.snapshot
        ReaderStatusTicker.shared.register(owner: self) { [weak self] in
            self?.snapshot = ReaderStatusTicker.shared.snapshot
        }
    }

    func stop() {
        guard isRegistered else { return }
        isRegistered = false
        ReaderStatusTicker.shared.unregisterByID(ObjectIdentifier(self))
    }

    deinit {
        let id = ObjectIdentifier(self)
        Task { @MainActor in
            ReaderStatusTicker.shared.unregisterByID(id)
        }
    }
}

// MARK: - Non-Interactive Overlay for Vertical Continuous Scroll Reader

struct ReaderMarginStatusOverlay: View {
    let headerFooter: ReaderHeaderFooterConfig
    let bookTitle: String
    let chapterTitle: String
    let progressText: String
    let pageNumberText: String
    let progressFraction: Double
    let textColor: Color
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let showTimeAndBattery: Bool

    @StateObject private var clock = MarginStatusClockBridge()

    private var activeWidgets: [ReaderFreeMarginWidget] {
        if headerFooter.layoutMode == .freeCanvas {
            return headerFooter.freeWidgets
        }
        return headerFooter.seededFreeWidgetsFromClassic()
    }

    var body: some View {
        GeometryReader { geo in
            let safeInsets = UIEdgeInsets(
                top: geo.safeAreaInsets.top,
                left: geo.safeAreaInsets.leading,
                bottom: geo.safeAreaInsets.bottom,
                right: geo.safeAreaInsets.trailing
            )
            let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                boundsSize: geo.size,
                safeInsets: safeInsets,
                leftMargin: leftMargin,
                rightMargin: rightMargin
            )

            ZStack(alignment: .topLeading) {
                ForEach(activeWidgets) { widget in
                    if shouldDisplay(widget.kind) {
                        let natural = estimatedNaturalSize(for: widget, metrics: metrics)
                        let placed = ReaderMarginLayoutEngine.placement(
                            for: widget,
                            naturalSize: natural,
                            in: metrics
                        )
                        widgetContentView(widget: widget, placed: placed)
                            .rotationEffect(.degrees(widget.rotationDegrees))
                            .position(placed.center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .onAppear { clock.start() }
        .onDisappear { clock.stop() }
    }

    private func shouldDisplay(_ kind: ReaderFreeWidgetKind) -> Bool {
        switch kind {
        case .time, .battery, .timeAndBattery:
            return showTimeAndBattery
        default:
            return true
        }
    }

    private func labelText(for kind: ReaderFreeWidgetKind) -> String {
        switch kind {
        case .bookTitle: return bookTitle.isEmpty ? chapterTitle : bookTitle
        case .chapterTitle: return chapterTitle.isEmpty ? bookTitle : chapterTitle
        case .progressPercent: return progressText
        case .pageNumber: return pageNumberText
        case .time: return clock.snapshot.timeText
        case .battery: return ""
        case .timeAndBattery: return clock.snapshot.timeText
        case .progressBar: return ""
        }
    }

    private func estimatedNaturalSize(
        for widget: ReaderFreeMarginWidget,
        metrics: ReaderMarginLayoutEngine.CanvasMetrics
    ) -> CGSize {
        let fontSize = CGFloat(min(max(widget.fontSize ?? headerFooter.fontSize, 8), 22))
        let capsulePadW: CGFloat = headerFooter.chromeStyle == .glassCapsule ? 16 : 0
        let capsulePadH: CGFloat = headerFooter.chromeStyle == .glassCapsule ? 5 : 0
        if widget.kind == .progressBar {
            let h: CGFloat = headerFooter.progressBarStyle == .chapterTicks ? 3 : 2
            return CGSize(width: metrics.usableWidth, height: h)
        }
        if widget.kind == .battery {
            return CGSize(width: 24 + capsulePadW, height: max(12, fontSize) + capsulePadH)
        }
        let text = labelText(for: widget.kind)
        let font = UIFont.systemFont(ofSize: fontSize)
        let textW = (text as NSString).size(withAttributes: [.font: font]).width
        let extraBatteryW: CGFloat = widget.kind == .timeAndBattery ? 28 : 0
        return CGSize(width: ceil(textW + extraBatteryW + 4) + capsulePadW, height: ceil(font.lineHeight) + capsulePadH)
    }

    @ViewBuilder
    private func widgetContentView(
        widget: ReaderFreeMarginWidget,
        placed: ReaderMarginLayoutEngine.PlacedGeometry
    ) -> some View {
        let opacity = min(max(widget.opacity ?? headerFooter.opacity, 0.15), 1.0)
        let fontSize = CGFloat(min(max(widget.fontSize ?? headerFooter.fontSize, 8), 22))
        let ink = textColor.opacity(opacity)

        if widget.kind == .progressBar {
            ZStack(alignment: .leading) {
                Capsule().fill(textColor.opacity(0.12))
                Capsule()
                    .fill(textColor.opacity(min(1.0, 0.42 * opacity / 0.55)))
                    .frame(width: max(4, placed.unrotatedSize.width * CGFloat(min(max(progressFraction, 0), 1))))
            }
            .frame(width: placed.unrotatedSize.width, height: placed.unrotatedSize.height)
        } else {
            let inner = HStack(spacing: 5) {
                if widget.kind != .battery {
                    Text(labelText(for: widget.kind))
                        .font(.system(size: fontSize, weight: .regular).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
                if widget.kind == .battery || widget.kind == .timeAndBattery {
                    MarginBatteryMiniView(
                        level: clock.snapshot.batteryLevel,
                        isCharging: clock.snapshot.isCharging,
                        color: ink
                    )
                }
            }
            .frame(maxWidth: placed.unrotatedSize.width, alignment: alignmentFor(widget.anchor))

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

    private func alignmentFor(_ anchor: ReaderMarginHorizontalAnchor) -> Alignment {
        switch anchor {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

private struct MarginBatteryMiniView: View {
    let level: Float
    let isCharging: Bool
    let color: Color

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                    .strokeBorder(color.opacity(0.85), lineWidth: 1)
                    .frame(width: 19, height: 9.5)
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, 15 * CGFloat(min(max(level, 0.05), 1.0))), height: 5.5)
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
    }
}

// MARK: - Live Drag-and-Snap Free Margin Editor Overlay (QiYue-style)

struct ReaderFreeMarginEditorOverlay: View {
    let initialConfig: ReaderHeaderFooterConfig
    let bookTitle: String
    let chapterTitle: String
    let progressText: String
    let pageNumberText: String
    let progressFraction: Double
    let textColor: Color
    let palette: AppSkinPalette
    let leftMargin: CGFloat
    let rightMargin: CGFloat
    let onCommit: (ReaderHeaderFooterConfig) -> Void
    let onCancel: () -> Void

    @State private var draft: ReaderHeaderFooterConfig
    @State private var selectedWidgetID: UUID?
    @State private var draggingWidgetID: UUID?
    @State private var dragStartRatio: (x: Double, y: Double)?
    @State private var verticalGuideX: CGFloat?
    @State private var horizontalGuideY: CGFloat?
    @State private var lastSnapSignature: String = ""
    @StateObject private var clock = MarginStatusClockBridge()

    init(
        initialConfig: ReaderHeaderFooterConfig,
        bookTitle: String,
        chapterTitle: String,
        progressText: String,
        pageNumberText: String,
        progressFraction: Double,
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
        self.initialConfig = initialConfig
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.progressText = progressText
        self.pageNumberText = pageNumberText
        self.progressFraction = progressFraction
        self.textColor = textColor
        self.palette = palette
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draft = State(initialValue: prepared)
        _selectedWidgetID = State(initialValue: prepared.freeWidgets.first?.id)
    }

    private var selectedIndex: Int? {
        guard let selectedWidgetID else { return nil }
        return draft.freeWidgets.firstIndex(where: { $0.id == selectedWidgetID })
    }

    var body: some View {
        GeometryReader { geo in
            let safeInsets = UIEdgeInsets(
                top: geo.safeAreaInsets.top,
                left: geo.safeAreaInsets.leading,
                bottom: geo.safeAreaInsets.bottom,
                right: geo.safeAreaInsets.trailing
            )
            let metrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                boundsSize: geo.size,
                safeInsets: safeInsets,
                leftMargin: leftMargin,
                rightMargin: rightMargin
            )

            ZStack {
                // Transparent hit backdrop to deselect active widget without blocking visibility of real reading text
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(AppMotion.snappy) {
                            selectedWidgetID = nil
                        }
                    }

                // Subtle dashed safe-margin boundary guide so user sees exact text frame clearance
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        palette.accent.opacity(0.24),
                        style: StrokeStyle(lineWidth: 0.9, dash: [5, 4])
                    )
                    .frame(width: metrics.usableWidth, height: metrics.usableHeight)
                    .position(x: metrics.centerX, y: metrics.centerY)
                    .allowsHitTesting(false)

                // Magnetic snap alignment guide lines (shown dynamically during drag)
                if let vx = verticalGuideX {
                    Path { p in
                        p.move(to: CGPoint(x: vx, y: metrics.safeRect.minY))
                        p.addLine(to: CGPoint(x: vx, y: metrics.safeRect.maxY))
                    }
                    .stroke(palette.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .allowsHitTesting(false)
                }

                if let hy = horizontalGuideY {
                    Path { p in
                        p.move(to: CGPoint(x: metrics.safeRect.minX, y: hy))
                        p.addLine(to: CGPoint(x: metrics.safeRect.maxX, y: hy))
                    }
                    .stroke(palette.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .allowsHitTesting(false)
                }

                // Draggable widgets layer
                ForEach(draft.freeWidgets) { widget in
                    draggableWidgetView(widget: widget, metrics: metrics)
                }

                // Floating Top Action Bar & Bottom Inspector Card
                VStack(spacing: 0) {
                    topControlBar
                        .padding(.top, max(12, geo.safeAreaInsets.top + 8))
                        .padding(.horizontal, 14)

                    Spacer(minLength: 0)

                    if let idx = selectedIndex, draft.freeWidgets.indices.contains(idx) {
                        widgetInspectorBar(index: idx, metrics: metrics)
                            .padding(.horizontal, 14)
                            .padding(.bottom, max(14, geo.safeAreaInsets.bottom + 8))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        emptySelectionHintPill
                            .padding(.horizontal, 14)
                            .padding(.bottom, max(14, geo.safeAreaInsets.bottom + 8))
                    }
                }
                .animation(AppMotion.snappy, value: selectedWidgetID)
            }
            .ignoresSafeArea()
            .background {
                // iPad keyboard fine-nudge shortcuts (2pt steps)
                Group {
                    Button("") { nudgeSelected(dxPt: -2, dyPt: 0, metrics: metrics) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button("") { nudgeSelected(dxPt: 2, dyPt: 0, metrics: metrics) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    Button("") { nudgeSelected(dxPt: 0, dyPt: -2, metrics: metrics) }
                        .keyboardShortcut(.upArrow, modifiers: [])
                    Button("") { nudgeSelected(dxPt: 0, dyPt: 2, metrics: metrics) }
                        .keyboardShortcut(.downArrow, modifiers: [])
                    Button("") { onCancel() }
                        .keyboardShortcut(.escape, modifiers: [])
                }
                .opacity(0.001)
                .frame(width: 0, height: 0)
            }
        }
        .onAppear {
            ReaderMarginEditorSession.isActive = true
            clock.start()
        }
        .onDisappear {
            ReaderMarginEditorSession.isActive = false
            clock.stop()
        }
    }

    // MARK: - Draggable Widget View

    private func draggableWidgetView(
        widget: ReaderFreeMarginWidget,
        metrics: ReaderMarginLayoutEngine.CanvasMetrics
    ) -> some View {
        let isSelected = (selectedWidgetID == widget.id)
        let isDragging = (draggingWidgetID == widget.id)
        let natural = estimatedNaturalSize(for: widget, metrics: metrics)
        let placed = ReaderMarginLayoutEngine.placement(
            for: widget,
            naturalSize: natural,
            in: metrics
        )

        return ZStack {
            renderedWidgetPreview(widget: widget, placed: placed)
                .rotationEffect(.degrees(widget.rotationDegrees))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minWidth: 44, minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? palette.accent.opacity(0.14) : palette.cardSurface.opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? palette.accent : palette.inkMuted.opacity(0.42),
                    style: StrokeStyle(lineWidth: isSelected ? 1.5 : 0.9, dash: isSelected ? [] : [4, 3])
                )
        )
        .scaleEffect(isDragging ? 1.04 : 1.0)
        .shadow(color: palette.shelfShadow.opacity(isDragging ? 0.25 : 0.0), radius: 8, y: 4)
        .position(placed.center)
        .zIndex(isDragging ? 20 : (isSelected ? 10 : 1))
        .onTapGesture {
            withAnimation(AppMotion.snappy) {
                selectedWidgetID = widget.id
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if draggingWidgetID != widget.id {
                        draggingWidgetID = widget.id
                        selectedWidgetID = widget.id
                        dragStartRatio = (widget.xRatio, widget.yRatio)
                    }
                    guard let start = dragStartRatio,
                          let idx = draft.freeWidgets.firstIndex(where: { $0.id == widget.id }) else { return }
                    let rawX = start.x + Double(value.translation.width / max(1, metrics.usableWidth))
                    let rawY = start.y + Double(value.translation.height / max(1, metrics.usableHeight))
                    let snapped = ReaderMarginLayoutEngine.snap(
                        rawXRatio: rawX,
                        rawYRatio: rawY,
                        widgetID: widget.id,
                        siblings: draft.freeWidgets,
                        in: metrics
                    )
                    draft.freeWidgets[idx].xRatio = snapped.xRatio
                    draft.freeWidgets[idx].yRatio = snapped.yRatio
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

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 8) {
            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消自由排版")

            VStack(alignment: .leading, spacing: 1) {
                Text("自由页眉页脚")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("拖动元素至任意位置 · \(draft.freeWidgets.count) 项")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Spacer(minLength: 4)

            Menu {
                ForEach(ReaderFreeWidgetKind.allCases) { kind in
                    Button {
                        addWidget(kind: kind)
                    } label: {
                        Label(kind.displayName, systemImage: kind.systemImage)
                    }
                }
            } label: {
                Label("添加", systemImage: "plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }

            Menu {
                Button {
                    withAnimation(AppMotion.snappy) {
                        var fresh = draft
                        fresh.freeWidgets = ReaderHeaderFooterConfig.default.seededFreeWidgetsFromClassic()
                        fresh.layoutMode = .freeCanvas
                        draft = fresh
                        selectedWidgetID = fresh.freeWidgets.first?.id
                    }
                } label: {
                    Label("恢复默认位置", systemImage: "arrow.counterclockwise")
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
                        draft.freeWidgets.removeAll()
                        selectedWidgetID = nil
                    }
                } label: {
                    Label("清空所有页眉页脚", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 34, height: 34)
            }

            Button {
                var finalDraft = draft
                finalDraft.layoutMode = .freeCanvas
                onCommit(finalDraft)
            } label: {
                Text("完成")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .adaptiveHUDWidth(maxWidth: 640)
    }

    // MARK: - Bottom Selected Widget Inspector

    private func widgetInspectorBar(index: Int, metrics: ReaderMarginLayoutEngine.CanvasMetrics) -> some View {
        let widget = draft.freeWidgets[index]
        let fontBinding = Binding<Double>(
            get: { widget.fontSize ?? draft.fontSize },
            set: { draft.freeWidgets[index].fontSize = $0 }
        )
        let opacityBinding = Binding<Double>(
            get: { widget.opacity ?? draft.opacity },
            set: { draft.freeWidgets[index].opacity = $0 }
        )
        let widthRatioBinding = Binding<Double>(
            get: { widget.widthRatio ?? 1.0 },
            set: { draft.freeWidgets[index].widthRatio = $0 }
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ReaderFreeWidgetKind.allCases) { kind in
                        Button {
                            draft.freeWidgets[index].kind = kind
                            if kind == .progressBar && draft.freeWidgets[index].widthRatio == nil {
                                draft.freeWidgets[index].widthRatio = 0.85
                            }
                        } label: {
                            Label(kind.displayName, systemImage: kind.systemImage)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: widget.kind.systemImage)
                            .font(.caption.weight(.semibold))
                        Text(widget.kind.displayName)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(palette.cardElevated, in: Capsule())
                }

                // Anchor alignment cycle
                HStack(spacing: 2) {
                    ForEach(ReaderMarginHorizontalAnchor.allCases) { anchor in
                        let active = widget.anchor == anchor
                        Button {
                            draft.freeWidgets[index].anchor = anchor
                        } label: {
                            Image(systemName: anchorIcon(anchor))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                .frame(width: 28, height: 28)
                                .background(active ? palette.accent : Color.clear, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(anchor.displayName)
                    }
                }
                .padding(2)
                .background(palette.cardElevated, in: Capsule())

                // Rotation toggle: Horizontal (0°), Left Vertical (-90°), Right Vertical (+90°)
                Button {
                    withAnimation(AppMotion.snappy) {
                        let current = Int(draft.freeWidgets[index].rotationDegrees.rounded())
                        let next: Double = switch current {
                        case 0: -90
                        case -90: 90
                        default: 0
                        }
                        draft.freeWidgets[index].rotationDegrees = next
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rotate.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(rotationShortLabel(widget.rotationDegrees))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(abs(widget.rotationDegrees) > 1 ? palette.accent : palette.inkSecondary)
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button(role: .destructive) {
                    withAnimation(AppMotion.snappy) {
                        let removedID = draft.freeWidgets[index].id
                        draft.freeWidgets.remove(at: index)
                        if selectedWidgetID == removedID {
                            selectedWidgetID = draft.freeWidgets.first?.id
                        }
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.destructiveInk)
                        .frame(width: 34, height: 34)
                        .background(palette.destructiveInk.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除该页眉页脚元素")
            }

            HStack(spacing: 14) {
                if widget.kind == .progressBar {
                    HStack(spacing: 6) {
                        Text("长度 \(Int((widthRatioBinding.wrappedValue * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 64, alignment: .leading)
                        Slider(value: widthRatioBinding, in: 0.2...1.0, step: 0.05)
                            .tint(palette.accent)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text("字号 \(String(format: "%.1f", fontBinding.wrappedValue))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 60, alignment: .leading)
                        Slider(value: fontBinding, in: 9...18, step: 0.5)
                            .tint(palette.accent)
                    }
                }

                HStack(spacing: 6) {
                    Text("透明 \(Int((opacityBinding.wrappedValue * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 60, alignment: .leading)
                    Slider(value: opacityBinding, in: 0.20...1.0, step: 0.05)
                        .tint(palette.accent)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .adaptiveHUDWidth(maxWidth: 640)
    }

    private var emptySelectionHintPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text("拖动页面上的任意页眉页脚即可自由摆放；点选元素可调字号、透明度与竖排")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .adaptiveHUDWidth(maxWidth: 640)
    }

    // MARK: - Helpers

    private func addWidget(kind: ReaderFreeWidgetKind) {
        let newWidget = ReaderFreeMarginWidget(
            kind: kind,
            xRatio: 0.5,
            yRatio: kind == .progressBar ? 0.96 : 0.14,
            anchor: .center,
            widthRatio: kind == .progressBar ? 0.85 : nil
        )
        withAnimation(AppMotion.snappy) {
            draft.freeWidgets.append(newWidget)
            selectedWidgetID = newWidget.id
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func nudgeSelected(dxPt: CGFloat, dyPt: CGFloat, metrics: ReaderMarginLayoutEngine.CanvasMetrics) {
        guard let idx = selectedIndex, draft.freeWidgets.indices.contains(idx) else { return }
        draft.freeWidgets[idx].xRatio = min(max(0, draft.freeWidgets[idx].xRatio + Double(dxPt / max(1, metrics.usableWidth))), 1)
        draft.freeWidgets[idx].yRatio = min(max(0, draft.freeWidgets[idx].yRatio + Double(dyPt / max(1, metrics.usableHeight))), 1)
    }

    private func anchorIcon(_ anchor: ReaderMarginHorizontalAnchor) -> String {
        switch anchor {
        case .leading: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .trailing: return "text.alignright"
        }
    }

    private func rotationShortLabel(_ deg: Double) -> String {
        let d = Int(deg.rounded())
        if d == -90 { return "左竖" }
        if d == 90 { return "右竖" }
        return "横排"
    }

    private func labelText(for kind: ReaderFreeWidgetKind) -> String {
        switch kind {
        case .bookTitle: return bookTitle.isEmpty ? "书名预览" : bookTitle
        case .chapterTitle: return chapterTitle.isEmpty ? "第一章 章节标题" : chapterTitle
        case .progressPercent: return progressText.isEmpty ? "28.6%" : progressText
        case .pageNumber: return pageNumberText.isEmpty ? "3 / 12" : pageNumberText
        case .time: return clock.snapshot.timeText
        case .battery: return ""
        case .timeAndBattery: return clock.snapshot.timeText
        case .progressBar: return ""
        }
    }

    private func estimatedNaturalSize(
        for widget: ReaderFreeMarginWidget,
        metrics: ReaderMarginLayoutEngine.CanvasMetrics
    ) -> CGSize {
        let fontSize = CGFloat(min(max(widget.fontSize ?? draft.fontSize, 8), 22))
        let capsulePadW: CGFloat = draft.chromeStyle == .glassCapsule ? 16 : 0
        let capsulePadH: CGFloat = draft.chromeStyle == .glassCapsule ? 5 : 0
        if widget.kind == .progressBar {
            return CGSize(width: metrics.usableWidth, height: 3)
        }
        if widget.kind == .battery {
            return CGSize(width: 24 + capsulePadW, height: max(12, fontSize) + capsulePadH)
        }
        let text = labelText(for: widget.kind)
        let font = UIFont.systemFont(ofSize: fontSize)
        let textW = (text as NSString).size(withAttributes: [.font: font]).width
        let extraBatteryW: CGFloat = widget.kind == .timeAndBattery ? 28 : 0
        return CGSize(width: ceil(textW + extraBatteryW + 4) + capsulePadW, height: ceil(font.lineHeight) + capsulePadH)
    }

    @ViewBuilder
    private func renderedWidgetPreview(
        widget: ReaderFreeMarginWidget,
        placed: ReaderMarginLayoutEngine.PlacedGeometry
    ) -> some View {
        let opacity = min(max(widget.opacity ?? draft.opacity, 0.15), 1.0)
        let fontSize = CGFloat(min(max(widget.fontSize ?? draft.fontSize, 8), 22))
        let ink = textColor.opacity(opacity)

        if widget.kind == .progressBar {
            ZStack(alignment: .leading) {
                Capsule().fill(textColor.opacity(0.18))
                Capsule()
                    .fill(textColor.opacity(min(1.0, 0.55 * opacity / 0.55)))
                    .frame(width: max(6, placed.unrotatedSize.width * CGFloat(min(max(progressFraction, 0.15), 1))))
            }
            .frame(width: placed.unrotatedSize.width, height: max(3, placed.unrotatedSize.height))
        } else {
            let inner = HStack(spacing: 5) {
                if widget.kind != .battery {
                    Text(labelText(for: widget.kind))
                        .font(.system(size: fontSize, weight: .regular).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                }
                if widget.kind == .battery || widget.kind == .timeAndBattery {
                    MarginBatteryMiniView(
                        level: clock.snapshot.batteryLevel,
                        isCharging: clock.snapshot.isCharging,
                        color: ink
                    )
                }
            }
            .frame(maxWidth: placed.unrotatedSize.width)

            if draft.chromeStyle == .glassCapsule {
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
