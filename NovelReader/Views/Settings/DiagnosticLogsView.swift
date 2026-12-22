import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DiagnosticLogDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct DiagnosticJSONDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var text: String

    init(text: String = "{}") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = "{}"
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Diagnostics & Runtime Logs — redesigned per Scheme 6E:
/// Native segmented dual tabs ("健康体检" | "实时日志"), circular Health Score ring hero + 2×2 Bento metrics,
/// clean log recording controls, and dedicated unobstructed live log stream with floating Liquid Glass dock.
struct DiagnosticLogsView: View {
    private enum SectionTab: String, CaseIterable, Identifiable {
        case health = "健康体检"
        case logs = "实时日志"

        var id: String { rawValue }
    }

    enum LevelFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case problems = "错误/警告"
        case error = "仅错误"
        case warn = "仅警告"
        case info = "信息"
        case debug = "调试"

        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]
    @Query private var sources: [BookSourceRecord]

    @State private var activeTab: SectionTab = .health

    @State private var detailedEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
    @State private var autoRefreshEnabled = true
    @State private var entries: [AppDiagnosticLog.Entry] = []
    @State private var logBytes: Int64 = 0

    @State private var snapshot: SystemDiagnosticSnapshot?
    @State private var healthChecks: [DiagnosticHealthCheckItem] = []
    @State private var isRunningSelfCheck = false
    @State private var showStorageBreakdown = false
    @State private var expandedCheckIDs: Set<String> = []

    @State private var crashReportText: String? = AppDiagnosticLog.shared.readLastCrashReport()
    @State private var abnormalExitNote: String? = AppDiagnosticLog.shared.abnormalExitNote
    @State private var showCrashSheet = false

    @State private var selectedLevel: LevelFilter = .all
    @State private var selectedCategory: AppDiagnosticLog.Category? = nil
    @State private var searchText = ""
    @State private var displayLimit = 150
    @State private var selectedEntry: AppDiagnosticLog.Entry?
    @State private var isWideSplitLayout = false

    @State private var statusBanner: String?
    @State private var showClearConfirm = false
    @State private var showMarkerAlert = false
    @State private var markerNote = ""

    @State private var showTextExporter = false
    @State private var textExportDoc = DiagnosticLogDocument()
    @State private var textExportFilename = "NovelReader-Diagnostics"
    @State private var showJSONExporter = false
    @State private var jsonExportDoc = DiagnosticJSONDocument()

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var levelCounts: AppDiagnosticLog.LevelCounts {
        AppDiagnosticLog.summarizeCounts(entries)
    }

    private var healthScore: Int {
        var score = 100
        if crashReportText != nil { score -= 18 }
        else if abnormalExitNote != nil { score -= 8 }
        if let snapshot {
            if snapshot.memoryFootprintMB > 600 { score -= 12 }
            if snapshot.freeDiskBytes < 500 * 1024 * 1024 { score -= 15 }
        }
        for item in healthChecks {
            switch item.status {
            case .error: score -= 12
            case .warning: score -= 5
            case .ok: break
            }
        }
        if levelCounts.error > 50 { score -= 6 }
        else if levelCounts.error > 0 { score -= 2 }
        return max(30, min(100, score))
    }

    private var healthStatusLabel: String {
        if healthScore >= 90 { return "运行正常" }
        if healthScore >= 75 { return "轻度告警" }
        return "建议自检"
    }

    private var healthRingColor: Color {
        if healthScore >= 90 { return palette.accent }
        if healthScore >= 75 { return .orange }
        return .red
    }

    private var filteredEntries: [AppDiagnosticLog.Entry] {
        var result = Array(entries.reversed())
        switch selectedLevel {
        case .all:
            break
        case .problems:
            result = result.filter { $0.level == .error || $0.level == .warn }
        case .error:
            result = result.filter { $0.level == .error }
        case .warn:
            result = result.filter { $0.level == .warn }
        case .info:
            result = result.filter { $0.level == .info }
        case .debug:
            result = result.filter { $0.level == .debug }
        }
        if let selectedCategory {
            result = result.filter { $0.category == selectedCategory }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            result = result.filter {
                $0.message.localizedCaseInsensitiveContains(q)
                    || $0.category.rawValue.localizedCaseInsensitiveContains(q)
                    || $0.level.rawValue.localizedCaseInsensitiveContains(q)
                    || $0.timestampString.localizedCaseInsensitiveContains(q)
            }
        }
        return result
    }

    private func count(for category: AppDiagnosticLog.Category) -> Int {
        entries.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    var body: some View {
        AnyView(
            GeometryReader { geo in
                let isWide = AdaptiveLayoutMetrics.isWideSplitEligible(width: geo.size.width)
                VStack(spacing: 0) {
                    // Top segmented switcher pinned cleanly under nav bar
                    segmentedTabBar
                        .adaptiveHUDWidth(maxWidth: 460)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 10)

                    if activeTab == .health {
                        if isWide {
                            wideHealthOverviewScrollView
                        } else {
                            healthOverviewScrollView
                        }
                    } else {
                        if isWide {
                            wideLogsSplitWorkspace(totalWidth: geo.size.width)
                        } else {
                            liveLogsScrollView
                        }
                    }
                }
                .onAppear { isWideSplitLayout = isWide }
                .onChange(of: isWide) { _, newValue in isWideSplitLayout = newValue }
            }
        )
        .studyCanvas(palette)
        .navigationTitle("诊断与运行日志")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .safeAreaInset(edge: .bottom) {
            if activeTab == .logs {
                floatingLogsToolbar
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    reloadLogs()
                    Task { await refreshSnapshotOnly() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .accessibilityLabel("刷新诊断与日志")
            }
        }
        .confirmationDialog("清空本地诊断日志？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部日志", role: .destructive) {
                AppDiagnosticLog.shared.clearLogs()
                reloadLogs()
                statusBanner = "已清空本地诊断日志"
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后将删除 Caches/Logs 下的历史滚动日志，不会影响书籍、笔记与书源。")
        }
        .alert("写入诊断时间点标记", isPresented: $showMarkerAlert) {
            TextField("可选备注（如：准备复现翻页卡顿）", text: $markerNote)
            Button("写入") {
                AppDiagnosticLog.shared.writeManualMarker(note: markerNote)
                markerNote = ""
                reloadLogs()
                statusBanner = "已写入时间戳诊断标记"
            }
            Button("取消", role: .cancel) {
                markerNote = ""
            }
        } message: {
            Text("在复现问题前打一个标记，方便在导出日志中快速定位问题区间。")
        }
        .sheet(item: Binding(
            get: { isWideSplitLayout ? nil : selectedEntry },
            set: { selectedEntry = $0 }
        )) { entry in
            entryDetailSheet(entry)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCrashSheet) {
            crashDetailSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fileExporter(
            isPresented: $showTextExporter,
            document: textExportDoc,
            contentType: .plainText,
            defaultFilename: textExportFilename
        ) { result in
            switch result {
            case .success:
                statusBanner = "已导出诊断文本文件"
            case .failure(let error):
                statusBanner = "导出失败：\(error.localizedDescription)"
            }
        }
        .fileExporter(
            isPresented: $showJSONExporter,
            document: jsonExportDoc,
            contentType: .json,
            defaultFilename: "NovelReader-Diagnostics"
        ) { result in
            switch result {
            case .success:
                statusBanner = "已导出结构化 JSON 诊断包"
            case .failure(let error):
                statusBanner = "JSON 导出失败：\(error.localizedDescription)"
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDiagnosticLog.didUpdateNotification)) { _ in
            guard autoRefreshEnabled else { return }
            reloadLogs()
        }
        .onAppear {
            detailedEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
            reloadLogs()
            Task { await refreshSnapshotOnly() }
        }
    }

    // MARK: - Top Segmented Bar

    private var segmentedTabBar: some View {
        HStack(spacing: 6) {
            ForEach(SectionTab.allCases) { tab in
                let selected = (activeTab == tab)
                Button {
                    withAnimation(AppMotion.snappy) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                        if tab == .logs && entries.count > 0 {
                            Text("\(entries.count)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    selected ? Color.white.opacity(0.24) : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                    }
                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        selected ? palette.primaryButtonBg : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Tab 1: Health Overview (6E)

    private var wideHealthOverviewScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let statusBanner {
                    statusBannerView(statusBanner)
                }

                if crashReportText != nil || abnormalExitNote != nil {
                    crashAlertCard
                }

                HStack(alignment: .top, spacing: 14) {
                    healthScoreHeroCard
                        .frame(maxWidth: .infinity)
                    bentoMetricsGrid
                        .frame(maxWidth: .infinity)
                }

                HStack(alignment: .top, spacing: 14) {
                    storageAndChecksCard
                        .frame(maxWidth: .infinity)
                    logRecordingSettingsCard
                        .frame(maxWidth: .infinity)
                }
            }
            .adaptiveCenteredContent(maxWidth: 980)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private var healthOverviewScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let statusBanner {
                    statusBannerView(statusBanner)
                }

                if crashReportText != nil || abnormalExitNote != nil {
                    crashAlertCard
                }

                healthScoreHeroCard
                bentoMetricsGrid
                storageAndChecksCard
                logRecordingSettingsCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func statusBannerView(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Button {
                withAnimation(AppMotion.snappy) { statusBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14, showOrnament: false)
    }

    private var crashAlertCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(palette.destructiveInk)
                Text(crashReportText != nil ? "捕获到未处理异常记录" : "检测到上次会话异常中断")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
            }

            Text(crashReportText != nil
                 ? "应用上次运行捕获到了 Objective-C 异常堆栈，建议查看或导出诊断报告。"
                 : (abnormalExitNote ?? ""))
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                if crashReportText != nil {
                    Button {
                        showCrashSheet = true
                    } label: {
                        Label("查看堆栈", systemImage: "ladybug")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.destructiveInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    AppDiagnosticLog.shared.clearCrashAndAbnormalExitMarkers()
                    crashReportText = nil
                    abnormalExitNote = nil
                    statusBanner = "已清除异常退出提醒"
                } label: {
                    Text("已知晓并清除")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            palette.destructiveInk.opacity(palette.isDarkAppearance ? 0.14 : 0.06),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var healthScoreHeroCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(palette.cardElevated, lineWidth: 12)

                Circle()
                    .trim(from: 0, to: CGFloat(healthScore) / 100.0)
                    .stroke(
                        AngularGradient(
                            colors: [healthRingColor.opacity(0.45), healthRingColor],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(AppMotion.fluid, value: healthScore)

                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(healthScore)")
                            .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.inkPrimary)
                        Text("分")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    HStack(spacing: 4) {
                        Circle()
                            .fill(healthScore >= 90 ? Color.green : healthRingColor)
                            .frame(width: 6, height: 6)
                        Text(healthStatusLabel)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
            }
            .frame(width: 126, height: 126)

            if let snapshot {
                Text("\(snapshot.deviceModel) · \(snapshot.networkSummary) · 温度\(snapshot.thermalStateLabel)")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Button {
                Task { await runFullSelfCheck() }
            } label: {
                HStack(spacing: 6) {
                    if isRunningSelfCheck {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(palette.primaryButtonFg)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(isRunningSelfCheck ? "正在全面自检…" : "一键自检")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isRunningSelfCheck)
        }
        .padding(18)
        .studyCard(palette, cornerRadius: 22, showOrnament: false)
    }

    private var bentoMetricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            metricBentoTile(
                icon: "memorychip",
                title: "实时内存",
                value: snapshot.map { String(format: "%.1f MB", $0.memoryFootprintMB) } ?? "--",
                tint: (snapshot?.memoryFootprintMB ?? 0) > 600 ? .orange : palette.inkPrimary
            )
            metricBentoTile(
                icon: "internaldrive",
                title: "设备剩余",
                value: snapshot.map { formatBytes($0.freeDiskBytes) } ?? "--",
                tint: (snapshot?.freeDiskBytes ?? Int64.max) < 500 * 1024 * 1024 ? .orange : palette.inkPrimary
            )
            metricBentoTile(
                icon: "cylinder.split.1x2",
                title: "主数据库",
                value: snapshot.map { formatBytes($0.swiftDataStoreBytes) } ?? "--",
                tint: palette.inkPrimary
            )
            Button {
                selectedLevel = .problems
                withAnimation(AppMotion.snappy) { activeTab = .logs }
            } label: {
                metricBentoTile(
                    icon: "exclamationmark.triangle",
                    title: "错误 / 警告",
                    value: "\(levelCounts.error) / \(levelCounts.warn)",
                    tint: levelCounts.error > 0 ? .red : (levelCounts.warn > 0 ? .orange : palette.inkPrimary)
                )
            }
            .buttonStyle(StudyCardPressStyle())
        }
    }

    private func metricBentoTile(icon: String, title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Text(value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.accent.opacity(0.85))
                .frame(width: 32, height: 32)
                .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    @ViewBuilder
    private var storageAndChecksCard: some View {
        if snapshot != nil || !healthChecks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let snapshot {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            showStorageBreakdown.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "internaldrive")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("各模块存储占用明细")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Image(systemName: showStorageBreakdown ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .buttonStyle(.plain)

                    if showStorageBreakdown {
                        VStack(spacing: 6) {
                            storageRow("SwiftData 数据库", bytes: snapshot.swiftDataStoreBytes)
                            storageRow("本地藏书原文件", bytes: snapshot.localBooksBytes)
                            storageRow("封面图片缓存", bytes: snapshot.coverCacheBytes)
                            storageRow("在线有声缓存", bytes: snapshot.audioCacheBytes)
                            storageRow("滚动诊断日志", bytes: snapshot.logBytes)
                        }
                        .padding(10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                if !healthChecks.isEmpty {
                    if snapshot != nil { Divider().opacity(0.25) }
                    VStack(spacing: 8) {
                        ForEach(healthChecks) { item in
                            healthCheckRow(item)
                        }
                    }
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18, showOrnament: false)
        }
    }

    private var logRecordingSettingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("日志录制设置")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("已存 \(formatBytes(logBytes)) · \(entries.count) 条")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            Toggle(isOn: $detailedEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("持续保存详细日志")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("记录书源请求、音频流、翻页、CSS 解析与同步明细")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)
            .onChange(of: detailedEnabled) { _, newValue in
                AppDiagnosticLog.shared.isDetailedLoggingEnabled = newValue
                reloadLogs()
            }

            Divider().opacity(0.22)

            Toggle(isOn: $autoRefreshEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时自动刷新日志")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("新日志写入时自动更新列表（自动脱敏 · 上限约 6 MB）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            Divider().opacity(0.22)

            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = buildFullTextExport()
                    statusBanner = "已复制完整诊断报告（含环境信息与 \(entries.count) 条日志）"
                } label: {
                    Label("复制诊断报告", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                exportMenu {
                    Label("导出报告", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(palette.cardElevated, in: Capsule())
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Tab 2: Live Logs Stream (6E)

    private func wideLogsSplitWorkspace(totalWidth: CGFloat) -> some View {
        let visible = Array(filteredEntries.prefix(displayLimit))
        let leftWidth = min(max(totalWidth * 0.48, 380), 520)
        let activeEntry: AppDiagnosticLog.Entry? = {
            if let selectedEntry, visible.contains(where: { $0.id == selectedEntry.id }) {
                return selectedEntry
            }
            return selectedEntry ?? visible.first
        }()

        return HStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let statusBanner {
                        statusBannerView(statusBanner)
                    }

                    filterCard

                    HStack {
                        Text("最近日志（最新在前 · 显示 \(visible.count) / \(filteredEntries.count) 条）")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                    }
                    .padding(.horizontal, 4)

                    if visible.isEmpty {
                        emptyLogsPlaceholderCard
                    } else {
                        ForEach(visible) { entry in
                            let isSelected = activeEntry?.id == entry.id
                            Button {
                                selectedEntry = entry
                            } label: {
                                logEntryCard(entry, highlighted: isSelected)
                            }
                            .buttonStyle(.plain)
                            .ipadHoverHighlight()
                        }

                        if filteredEntries.count > displayLimit {
                            Button {
                                displayLimit += 200
                            } label: {
                                Text("加载更多（剩余 \(filteredEntries.count - displayLimit) 条）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .studyCard(palette, cornerRadius: 14, showOrnament: false)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 86)
            }
            .frame(width: leftWidth)

            Divider().opacity(0.22)

            Group {
                if let entry = activeEntry {
                    ScrollView {
                        entryDetailContent(entry, dismissOnAction: false)
                            .padding(20)
                            .padding(.bottom, 72)
                    }
                } else {
                    ContentUnavailableView(
                        "选择一条日志查看详情",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("点击左侧任意日志条目，即可在右侧查看完整时间戳、上下文与可复制原文。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyLogsPlaceholderCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(palette.inkMuted)
            Text(entries.isEmpty ? "暂无持久诊断日志" : "当前筛选条件下无匹配日志")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
            if selectedLevel != .all || selectedCategory != nil || !searchText.isEmpty {
                Button("重置筛选条件") {
                    selectedLevel = .all
                    selectedCategory = nil
                    searchText = ""
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var liveLogsScrollView: some View {
        let visible = Array(filteredEntries.prefix(displayLimit))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let statusBanner {
                    statusBannerView(statusBanner)
                }

                filterCard

                HStack {
                    Text("最近日志（最新在前 · 显示 \(visible.count) / \(filteredEntries.count) 条）")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                }
                .padding(.horizontal, 4)

                if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(palette.inkMuted)
                        Text(entries.isEmpty ? "暂无持久诊断日志" : "当前筛选条件下无匹配日志")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        if selectedLevel != .all || selectedCategory != nil || !searchText.isEmpty {
                            Button("重置筛选条件") {
                                selectedLevel = .all
                                selectedCategory = nil
                                searchText = ""
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .studyCard(palette, cornerRadius: 18, showOrnament: false)
                } else {
                    ForEach(visible) { entry in
                        Button {
                            selectedEntry = entry
                        } label: {
                            logEntryCard(entry)
                        }
                        .buttonStyle(.plain)
                    }

                    if filteredEntries.count > displayLimit {
                        Button {
                            displayLimit += 200
                        } label: {
                            Text("加载更多（剩余 \(filteredEntries.count - displayLimit) 条）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .studyCard(palette, cornerRadius: 14, showOrnament: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 86)
        }
    }

    private var filterCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LevelFilter.allCases) { kind in
                        let selected = (selectedLevel == kind)
                        let countSuffix = levelFilterCountBadge(kind)
                        Button {
                            selectedLevel = kind
                            displayLimit = 150
                        } label: {
                            Text(countSuffix.isEmpty ? kind.rawValue : "\(kind.rawValue) \(countSuffix)")
                                .font(.caption.monospacedDigit().weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? palette.primaryButtonBg : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(title: "全部模块", category: nil, count: entries.count)
                    ForEach(AppDiagnosticLog.Category.allCases, id: \.self) { cat in
                        categoryChip(title: cat.rawValue, category: cat, count: count(for: cat))
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                TextField("搜索关键词（域名、状态码、CSS、书源、报错…）", text: $searchText)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private func logEntryCard(_ entry: AppDiagnosticLog.Entry, highlighted: Bool = false) -> some View {
        let badgeColor = levelColor(entry.level)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(entry.level.shortLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(badgeColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(entry.category.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(palette.cardElevated, in: Capsule())

                Spacer()

                Text(entry.displayTime)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            Text(entry.message)
                .font(.caption.monospaced())
                .foregroundStyle(entry.level == .error ? palette.inkPrimary : palette.inkSecondary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            entry.level == .error ? Color.red.opacity(palette.isDarkAppearance ? 0.12 : 0.05) : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .studyCard(palette, cornerRadius: 14, showOrnament: false)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(highlighted ? palette.accent : Color.clear, lineWidth: highlighted ? 1.5 : 0)
        )
    }

    // MARK: - Floating Liquid Glass Logs Toolbar

    private var floatingLogsToolbar: some View {
        HStack(spacing: 0) {
            dockActionButton(icon: "doc.on.doc", label: "复制") {
                UIPasteboard.general.string = buildFullTextExport()
                statusBanner = "已复制完整诊断报告（含环境信息与 \(entries.count) 条日志）"
            }

            exportMenu {
                VStack(spacing: 3) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                    Text("导出")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
            }

            dockActionButton(icon: "bookmark", label: "打标") {
                showMarkerAlert = true
            }

            dockActionButton(icon: "trash", label: "清空", tint: .red) {
                showClearConfirm = true
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .adaptiveHUDWidth(maxWidth: 520)
        .padding(.horizontal, 28)
        .padding(.bottom, 8)
    }

    private func dockActionButton(icon: String, label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tint ?? palette.inkPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func exportMenu<LabelView: View>(@ViewBuilder label: () -> LabelView) -> some View {
        Menu {
            Button {
                textExportFilename = "NovelReader-Diagnostics-Full"
                textExportDoc = DiagnosticLogDocument(text: buildFullTextExport())
                showTextExporter = true
            } label: {
                Label("导出完整诊断报告 (.txt)", systemImage: "doc.text")
            }
            Button {
                textExportFilename = "NovelReader-Diagnostics-Filtered"
                textExportDoc = DiagnosticLogDocument(text: buildFilteredTextExport())
                showTextExporter = true
            } label: {
                Label("仅导出当前筛选 (\(filteredEntries.count) 条 .txt)", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button {
                jsonExportDoc = DiagnosticJSONDocument(text: buildJSONExport())
                showJSONExporter = true
            } label: {
                Label("导出结构化诊断包 (.json)", systemImage: "curlybraces")
            }
        } label: {
            label()
        }
    }

    // MARK: - Subviews & Helpers

    private func storageRow(_ label: String, bytes: Int64) -> some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
            Spacer()
            Text(formatBytes(bytes))
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(palette.inkPrimary)
        }
    }

    private func healthCheckRow(_ item: DiagnosticHealthCheckItem) -> some View {
        let isExpanded = expandedCheckIDs.contains(item.id)
        let color = statusColor(item.status)
        let iconName: String = switch item.status {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.circle.fill"
        case .error: "xmark.octagon.fill"
        }

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if isExpanded {
                    expandedCheckIDs.remove(item.id)
                } else {
                    expandedCheckIDs.insert(item.id)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: iconName)
                        .font(.caption)
                        .foregroundStyle(color)
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer(minLength: 6)
                    Text(item.summary)
                        .font(.caption2)
                        .foregroundStyle(item.status == .ok ? palette.inkSecondary : color)
                        .lineLimit(1)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }

                if isExpanded {
                    Text(item.detail)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let suggestion = item.suggestion {
                        Text("建议：\(suggestion)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.cardElevated.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func levelFilterCountBadge(_ kind: LevelFilter) -> String {
        switch kind {
        case .all: return ""
        case .problems:
            let n = levelCounts.error + levelCounts.warn
            return n > 0 ? "(\(n))" : ""
        case .error:
            return levelCounts.error > 0 ? "(\(levelCounts.error))" : ""
        case .warn:
            return levelCounts.warn > 0 ? "(\(levelCounts.warn))" : ""
        case .info:
            return levelCounts.info > 0 ? "(\(levelCounts.info))" : ""
        case .debug:
            return levelCounts.debug > 0 ? "(\(levelCounts.debug))" : ""
        }
    }

    private func categoryChip(title: String, category: AppDiagnosticLog.Category?, count: Int) -> some View {
        let selected = (selectedCategory == category)
        let label = (category == nil || count == 0) ? title : "\(title) \(count)"
        return Button {
            selectedCategory = category
            displayLimit = 150
        } label: {
            Text(label)
                .font(.caption2.monospacedDigit().weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    selected ? palette.accent.opacity(0.14) : palette.cardElevated.opacity(0.7),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Sheets

    private func entryDetailContent(_ entry: AppDiagnosticLog.Entry, dismissOnAction: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(entry.level.rawValue)
                    .font(.caption.weight(.bold).monospaced())
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(levelColor(entry.level), in: Capsule())

                Text(entry.category.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.cardElevated, in: Capsule())

                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("时间戳")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Text(entry.timestampString.isEmpty ? AppDiagnosticLog.formatTimestamp(entry.timestamp) : entry.timestampString)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("日志内容")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Text(entry.message)
                    .font(.footnote.monospaced())
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = entry.rawLine
                    statusBanner = "已复制该条日志"
                    if dismissOnAction { selectedEntry = nil }
                } label: {
                    Label("复制此条", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    selectedCategory = entry.category
                    if dismissOnAction { selectedEntry = nil }
                } label: {
                    Label("仅看「\(entry.category.rawValue)」", systemImage: "line.3.horizontal.decrease")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func entryDetailSheet(_ entry: AppDiagnosticLog.Entry) -> some View {
        NavigationStack {
            ScrollView {
                entryDetailContent(entry, dismissOnAction: true)
                    .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("日志详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { selectedEntry = nil }
                }
            }
        }
    }

    private var crashDetailSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(crashReportText ?? "暂无崩溃记录")
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.inkPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        if let text = crashReportText {
                            UIPasteboard.general.string = text
                            statusBanner = "已复制异常调用栈"
                            showCrashSheet = false
                        }
                    } label: {
                        Label("复制完整调用栈", systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("未捕获异常记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showCrashSheet = false }
                }
            }
        }
    }

    // MARK: - Actions & Export Builders

    private func reloadLogs() {
        entries = AppDiagnosticLog.shared.readStoredEntries()
        logBytes = AppDiagnosticLog.shared.totalLogBytes()
        crashReportText = AppDiagnosticLog.shared.readLastCrashReport()
        abnormalExitNote = AppDiagnosticLog.shared.abnormalExitNote
    }

    private func refreshSnapshotOnly() async {
        snapshot = await SystemDiagnosticsService.captureSnapshot()
    }

    private func runFullSelfCheck() async {
        guard !isRunningSelfCheck else { return }
        isRunningSelfCheck = true
        defer { isRunningSelfCheck = false }

        if CloudKitSyncService.shared.isEnabled {
            await CloudKitSyncService.shared.refreshAccountStatus()
        }

        let invalidSources = sources.filter {
            $0.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || $0.rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count

        let context = DiagnosticHealthContext(
            totalBookCount: books.count,
            totalSourceCount: sources.count,
            enabledSourceCount: sources.filter(\.enabled).count,
            invalidSourceCount: invalidSources,
            downloadTaskCount: OfflineDownloadManager.shared.tasks.count,
            webDAVConfigured: WebDAVConfigStore.shared.isCredentialsReady,
            webDAVAutoSync: WebDAVConfigStore.shared.autoSyncEnabled,
            webDAVLastStatus: WebDAVConfigStore.shared.lastAutoSyncStatus,
            iCloudEnabled: CloudKitSyncService.shared.isEnabled,
            iCloudAvailable: CloudKitSyncService.shared.isAccountAvailable,
            iCloudStatusText: CloudKitSyncService.shared.accountStatusText,
            recentErrorCount: levelCounts.error
        )

        let (captured, checks) = await SystemDiagnosticsService.runHealthChecks(context: context)
        snapshot = captured
        healthChecks = checks
        expandedCheckIDs = Set(checks.filter { $0.status != .ok }.map(\.id))
        reloadLogs()

        let issues = checks.filter { $0.status != .ok }.count
        statusBanner = issues == 0 ? "环境自检通过：全部 \(checks.count) 项指标正常" : "环境自检完成：发现 \(issues) 项需要关注"
    }

    private func webDAVSummaryText() -> String {
        WebDAVConfigStore.shared.isCredentialsReady
            ? (WebDAVConfigStore.shared.autoSyncEnabled ? "已配置/自动同步开" : "已配置/手动")
            : "未配置"
    }

    private func buildFullTextExport() -> String {
        AppDiagnosticLog.shared.buildDiagnosticExport(
            sourceCount: sources.count,
            enabledSourceCount: sources.filter(\.enabled).count,
            bookCount: books.count,
            downloadTaskCount: OfflineDownloadManager.shared.tasks.count,
            webDAVSummary: webDAVSummaryText(),
            telemetry: snapshot,
            healthChecks: healthChecks
        )
    }

    private func buildFilteredTextExport() -> String {
        AppDiagnosticLog.shared.buildDiagnosticExport(
            sourceCount: sources.count,
            enabledSourceCount: sources.filter(\.enabled).count,
            bookCount: books.count,
            downloadTaskCount: OfflineDownloadManager.shared.tasks.count,
            webDAVSummary: webDAVSummaryText(),
            telemetry: snapshot,
            healthChecks: healthChecks,
            customLines: filteredEntries.reversed().map(\.rawLine)
        )
    }

    private func buildJSONExport() -> String {
        AppDiagnosticLog.shared.buildJSONExport(
            sourceCount: sources.count,
            enabledSourceCount: sources.filter(\.enabled).count,
            bookCount: books.count,
            downloadTaskCount: OfflineDownloadManager.shared.tasks.count,
            webDAVSummary: webDAVSummaryText(),
            telemetry: snapshot,
            healthChecks: healthChecks,
            entries: filteredEntries.reversed()
        )
    }

    private func levelColor(_ level: AppDiagnosticLog.Level) -> Color {
        switch level {
        case .error: return .red
        case .warn: return .orange
        case .info: return palette.accent
        case .debug: return palette.inkMuted
        }
    }

    private func statusColor(_ status: DiagnosticHealthCheckItem.Status) -> Color {
        switch status {
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
