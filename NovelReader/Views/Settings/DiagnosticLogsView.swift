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

struct DiagnosticLogsView: View {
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
        List {
            if let statusBanner {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            self.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .studyListRow(palette)
                }
            }

            if crashReportText != nil || abnormalExitNote != nil {
                crashAlertSection
            }

            telemetryAndSelfCheckSection
            logControlsSection
            filterSection
            logEntriesSection
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("诊断与运行日志")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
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
        .sheet(item: $selectedEntry) { entry in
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

    // MARK: - Crash / Abnormal Exit Section

    private var crashAlertSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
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
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.red.opacity(0.85), in: Capsule())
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
            .studyListRow(palette, highlighted: true)
        }
    }

    // MARK: - System Telemetry & One-Tap Self-Check

    private var telemetryAndSelfCheckSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("运行状态与环境自检")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if let snapshot {
                            Text("\(snapshot.deviceModel) · \(snapshot.networkSummary) · 温度\(snapshot.thermalStateLabel)")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        } else {
                            Text("正在采样内存、存储与网络环境…")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        Task { await runFullSelfCheck() }
                    } label: {
                        HStack(spacing: 5) {
                            if isRunningSelfCheck {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(palette.primaryButtonFg)
                            } else {
                                Image(systemName: "stethoscope")
                                    .font(.caption.weight(.semibold))
                            }
                            Text(isRunningSelfCheck ? "检测中" : "一键自检")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningSelfCheck)
                }

                // 4-metric telemetry strip
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    telemetryMetricTile(
                        title: "实时内存",
                        value: snapshot.map { String(format: "%.1f MB", $0.memoryFootprintMB) } ?? "--",
                        tint: (snapshot?.memoryFootprintMB ?? 0) > 600 ? .orange : palette.inkPrimary
                    )
                    telemetryMetricTile(
                        title: "设备剩余空间",
                        value: snapshot.map { formatBytes($0.freeDiskBytes) } ?? "--",
                        tint: (snapshot?.freeDiskBytes ?? Int64.max) < 500 * 1024 * 1024 ? .orange : palette.inkPrimary
                    )
                    telemetryMetricTile(
                        title: "主数据库",
                        value: snapshot.map { formatBytes($0.swiftDataStoreBytes) } ?? "--",
                        tint: palette.inkPrimary
                    )
                    telemetryMetricTile(
                        title: "错误 / 警告",
                        value: "\(levelCounts.error) / \(levelCounts.warn)",
                        tint: levelCounts.error > 0 ? .red : (levelCounts.warn > 0 ? .orange : palette.inkPrimary)
                    )
                }

                if let snapshot {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showStorageBreakdown.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "internaldrive")
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                            Text("查看各模块存储占用明细")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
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
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                if !healthChecks.isEmpty {
                    Divider().opacity(0.3)
                    VStack(spacing: 8) {
                        ForEach(healthChecks) { item in
                            healthCheckRow(item)
                        }
                    }
                }
            }
            .studyListRow(palette)
        }
    }

    private func telemetryMetricTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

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

    // MARK: - Log Controls & Export

    private var logControlsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $detailedEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("持续保存详细日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("记录书源请求、音频流、翻页、CSS 解析与同步明细，重启后保持有效")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)
                .onChange(of: detailedEnabled) { _, newValue in
                    AppDiagnosticLog.shared.isDetailedLoggingEnabled = newValue
                    reloadLogs()
                }

                Toggle(isOn: $autoRefreshEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("实时自动刷新日志")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("新日志写入时自动更新列表")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .tint(palette.accent)

                Divider().opacity(0.3)

                HStack(spacing: 8) {
                    Text("已存 \(formatBytes(logBytes)) · \(entries.count) 条")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Text("自动脱敏 · 上限约 6 MB 滚动保留")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                HStack(spacing: 8) {
                    Button {
                        let text = buildFullTextExport()
                        UIPasteboard.general.string = text
                        statusBanner = "已复制完整诊断报告（含环境信息与 \(entries.count) 条日志）"
                    } label: {
                        Label("复制报告", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)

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
                        Label("导出", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }

                    Button {
                        showMarkerAlert = true
                    } label: {
                        Label("打标", systemImage: "bookmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showClearConfirm = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空日志")
                }
            }
            .studyListRow(palette)
        }
    }

    // MARK: - Dual Filter & Search Section

    private var filterSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                // Level filter pills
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

                // Category filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "全部模块", category: nil, count: entries.count)
                        ForEach(AppDiagnosticLog.Category.allCases, id: \.self) { cat in
                            categoryChip(title: cat.rawValue, category: cat, count: count(for: cat))
                        }
                    }
                }

                // Search bar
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
                .padding(.vertical, 7)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .studyListRow(palette)
        }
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

    // MARK: - Structured Log Entries

    private var logEntriesSection: some View {
        let visible = Array(filteredEntries.prefix(displayLimit))
        return Section {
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
                .padding(.vertical, 24)
                .studyListRow(palette)
            } else {
                ForEach(visible) { entry in
                    Button {
                        selectedEntry = entry
                    } label: {
                        logEntryRow(entry)
                    }
                    .buttonStyle(.plain)
                    .studyListRow(palette, highlighted: entry.level == .error)
                }

                if filteredEntries.count > displayLimit {
                    Button {
                        displayLimit += 200
                    } label: {
                        HStack {
                            Spacer()
                            Text("加载更多（剩余 \(filteredEntries.count - displayLimit) 条）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .studyListRow(palette)
                }
            }
        } header: {
            HStack {
                Text("最近日志（最新在前 · 显示 \(visible.count) / \(filteredEntries.count) 条）")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                Spacer()
            }
        }
    }

    private func logEntryRow(_ entry: AppDiagnosticLog.Entry) -> some View {
        let badgeColor = levelColor(entry.level)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(entry.level.shortLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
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
        .padding(.vertical, 2)
    }

    // MARK: - Sheets

    private func entryDetailSheet(_ entry: AppDiagnosticLog.Entry) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text(entry.level.rawValue)
                            .font(.caption.weight(.bold).monospaced())
                            .foregroundStyle(.white)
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
                            selectedEntry = nil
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
                            selectedEntry = nil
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

    // MARK: - Helpers & Actions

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
