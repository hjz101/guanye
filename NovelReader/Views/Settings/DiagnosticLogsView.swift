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

struct DiagnosticLogsView: View {
    enum FilterKind: String, CaseIterable {
        case all = "全部"
        case errors = "错误/警告"
        case legado = "书源"
        case audio = "听书"
        case syncAndDownload = "下载/同步"
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]
    @Query private var sources: [BookSourceRecord]

    @State private var detailedEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
    @State private var lines: [String] = []
    @State private var logBytes: Int64 = 0
    @State private var selectedFilter: FilterKind = .all
    @State private var searchText = ""
    @State private var statusBanner: String?
    @State private var showExporter = false
    @State private var exportDoc = DiagnosticLogDocument()

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var filteredLines: [String] {
        var result = lines.reversed().map { $0 }
        switch selectedFilter {
        case .all:
            break
        case .errors:
            result = result.filter { $0.contains("[ERROR]") || $0.contains("[WARN]") }
        case .legado:
            result = result.filter { $0.contains("[\(AppDiagnosticLog.Category.legado.rawValue)]") }
        case .audio:
            result = result.filter { $0.contains("[\(AppDiagnosticLog.Category.audio.rawValue)]") }
        case .syncAndDownload:
            result = result.filter {
                $0.contains("[\(AppDiagnosticLog.Category.download.rawValue)]")
                    || $0.contains("[\(AppDiagnosticLog.Category.sync.rawValue)]")
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            result = result.filter { $0.localizedCaseInsensitiveContains(q) }
        }
        return result
    }

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    HStack(spacing: 8) {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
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

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $detailedEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("持续保存详细日志")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("开启后持续记录书源请求、音频流解析、下载队列与同步明细，重启后保持有效")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: detailedEnabled) { _, newValue in
                        AppDiagnosticLog.shared.isDetailedLoggingEnabled = newValue
                        reloadLogs()
                    }

                    Divider().opacity(0.32)

                    HStack(spacing: 8) {
                        Text("已存 \(ByteCountFormatter.string(fromByteCount: logBytes, countStyle: .file)) · \(lines.count) 行")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("自动脱敏 · 上限约 6 MB 滚动保留")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }

                    HStack(spacing: 8) {
                        Button {
                            let text = buildExportText()
                            UIPasteboard.general.string = text
                            statusBanner = "已复制环境信息与最近 \(lines.count) 行诊断日志"
                        } label: {
                            Label("复制日志", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(palette.primaryButtonBg, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            exportDoc = DiagnosticLogDocument(text: buildExportText())
                            showExporter = true
                        } label: {
                            Label("导出文件", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            AppDiagnosticLog.shared.clearLogs()
                            reloadLogs()
                            statusBanner = "已清空本地诊断日志"
                        } label: {
                            Label("清空", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .studyListRow(palette)
            }

            Section {
                VStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(FilterKind.allCases, id: \.self) { kind in
                                let selected = (selectedFilter == kind)
                                Button {
                                    selectedFilter = kind
                                } label: {
                                    Text(kind.rawValue)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 12)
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

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                        TextField("过滤关键词（如主机、状态码、错误）", text: $searchText)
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

            Section {
                if filteredLines.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(palette.inkMuted)
                        Text(lines.isEmpty ? "暂无持久诊断日志" : "当前筛选下无匹配日志")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .studyListRow(palette)
                } else {
                    ForEach(Array(filteredLines.prefix(300).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .foregroundStyle(line.contains("[ERROR]") ? palette.accent : palette.inkSecondary)
                            .textSelection(.enabled)
                            .studyListRow(palette, highlighted: line.contains("[ERROR]"))
                    }
                }
            } header: {
                Text("最近日志（最新在前 · 显示 \(min(filteredLines.count, 300)) / \(filteredLines.count) 条）")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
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
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .accessibilityLabel("刷新日志")
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDoc,
            contentType: .plainText,
            defaultFilename: "NovelReader-Diagnostics"
        ) { result in
            switch result {
            case .success:
                statusBanner = "已导出诊断日志文件"
            case .failure(let error):
                statusBanner = "导出失败：\(error.localizedDescription)"
            }
        }
        .onAppear {
            detailedEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
            reloadLogs()
        }
    }

    private func reloadLogs() {
        lines = AppDiagnosticLog.shared.readStoredLines()
        logBytes = AppDiagnosticLog.shared.totalLogBytes()
    }

    private func buildExportText() -> String {
        let enabledCount = sources.filter(\.enabled).count
        let webDAVStatus = WebDAVConfigStore.shared.isCredentialsReady
            ? (WebDAVConfigStore.shared.autoSyncEnabled ? "已配置/自动同步开" : "已配置/手动")
            : "未配置"
        return AppDiagnosticLog.shared.buildDiagnosticExport(
            sourceCount: sources.count,
            enabledSourceCount: enabledCount,
            bookCount: books.count,
            downloadTaskCount: OfflineDownloadManager.shared.tasks.count,
            webDAVSummary: webDAVStatus
        )
    }
}
