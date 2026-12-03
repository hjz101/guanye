import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookSourceManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Query(sort: \BookSourceRecord.updatedAt, order: .reverse)
    private var sources: [BookSourceRecord]

    @State private var searchText = ""
    @State private var showPasteSheet = false
    @State private var showURLAlert = false
    @State private var showFileImporter = false
    @State private var importURLString = ""
    @State private var statusBanner: String?
    @State private var isImporting = false

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    private var filteredSources: [BookSourceRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sources }
        return sources.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.groupName.localizedCaseInsensitiveContains(q) ||
            $0.sourceURL.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if filteredSources.isEmpty {
                ContentUnavailableView(
                    "暂无自定义书源",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("支持导入兼容阅读 3.0（Legado）格式的 JSON 书源，可从剪贴板粘贴、本地文件或 URL 导入。")
                )
            } else {
                Section("已导入（\(sources.filter(\.enabled).count)/\(sources.count) 已启用）") {
                    ForEach(filteredSources) { record in
                        NavigationLink {
                            BookSourceDetailDebugView(record: record)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if !record.groupName.isEmpty {
                                            Text(record.groupName)
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(.quaternary, in: Capsule())
                                        }
                                        Text(record.sourceURL)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { record.enabled },
                                    set: { newVal in
                                        record.enabled = newVal
                                        try? modelContext.save()
                                    }
                                ))
                                .labelsHidden()
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                modelContext.delete(record)
                                try? modelContext.save()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("书源 3.0 管理")
        .searchable(text: $searchText, prompt: "搜索书源名称或分组")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showPasteSheet = true
                    } label: {
                        Label("粘贴 JSON 导入", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从 JSON 文件导入", systemImage: "folder")
                    }
                    Button {
                        importURLString = ""
                        showURLAlert = true
                    } label: {
                        Label("从网络 URL 导入", systemImage: "link")
                    }
                } label: {
                    Label("导入书源", systemImage: "plus")
                }
                .disabled(isImporting)
            }
        }
        .sheet(isPresented: $showPasteSheet) {
            PasteBookSourceSheet { rawText in
                importFromData(Data(rawText.utf8))
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .failure(let error):
                statusBanner = "导入失败：\(error.localizedDescription)"
            case .success(let urls):
                guard let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    importFromData(data)
                } else {
                    statusBanner = "无法读取所选文件"
                }
            }
        }
        .alert("从 URL 导入书源 JSON", isPresented: $showURLAlert) {
            TextField("https://.../bookSource.json", text: $importURLString)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("导入") {
                Task { await importFromURL(importURLString) }
            }
        }
    }

    private func importFromURL(_ urlStr: String) async {
        guard let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            statusBanner = "请输入有效的 http/https 链接"
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            importFromData(data)
        } catch {
            statusBanner = "下载书源失败：\(error.localizedDescription)"
        }
    }

    private func importFromData(_ data: Data) {
        do {
            let decoded = try LegadoBookSource.decodeSources(from: data)
            var inserted = 0
            var updated = 0

            for source in decoded {
                let rawJSON = source.toPrettyJSONString()
                if let existing = sources.first(where: { $0.sourceURL == source.bookSourceUrl }) {
                    existing.name = source.bookSourceName
                    existing.groupName = source.bookSourceGroup ?? ""
                    existing.enabled = source.enabled
                    existing.rawJSON = rawJSON
                    existing.updatedAt = .now
                    updated += 1
                } else {
                    let record = BookSourceRecord(
                        sourceURL: source.bookSourceUrl,
                        name: source.bookSourceName,
                        groupName: source.bookSourceGroup ?? "",
                        enabled: source.enabled,
                        rawJSON: rawJSON
                    )
                    modelContext.insert(record)
                    inserted += 1
                }
            }
            try modelContext.save()
            statusBanner = "导入完成：新增 \(inserted) 条，更新 \(updated) 条。"
        } catch {
            statusBanner = "解析失败：\(error.localizedDescription)"
        }
    }
}

private struct PasteBookSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onImport: (String) -> Void
    @State private var jsonText = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴单个或多个阅读 3.0 书源 JSON（支持数组 `[...]` 或单对象 `{...}`）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                TextEditor(text: $jsonText)
                    .font(.caption.monospaced())
                    .padding(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.quaternary, lineWidth: 1)
                    )
                    .padding(.horizontal)
            }
            .padding(.top, 12)
            .navigationTitle("粘贴书源 JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        onImport(jsonText)
                        dismiss()
                    }
                    .disabled(jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct BookSourceDetailDebugView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Bindable var record: BookSourceRecord

    @State private var debugKeyword = "测试"
    @State private var debugSteps: [LegadoDebugStep] = []
    @State private var isDebugging = false
    @State private var jsonError: String?

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        Form {
            Section("基本信息") {
                LabeledContent("名称", value: record.name)
                LabeledContent("地址", value: record.sourceURL)
                Toggle("启用该书源", isOn: $record.enabled)
                    .onChange(of: record.enabled) { _, _ in try? modelContext.save() }

                if let parsed = record.parsedSource,
                   (!parsed.parsedLoginUI.isEmpty || (parsed.loginUrl?.isEmpty == false)) {
                    NavigationLink {
                        BookSourceLoginView(source: parsed)
                    } label: {
                        Label("登录与书源设置（loginUi）", systemImage: "person.badge.key")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            Section("单源调试器（搜索 → 目录 → 正文）") {
                HStack {
                    TextField("输入调试关键词", text: $debugKeyword)
                        .textInputAutocapitalization(.never)
                    Button("运行调试") {
                        Task { await runDebug() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDebugging || debugKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .onAppear {
                    if let checkKey = record.parsedSource?.ruleSearch?.checkKeyWord, !checkKey.isEmpty, debugKeyword == "测试" {
                        debugKeyword = checkKey
                    }
                }

                if isDebugging {
                    HStack {
                        ProgressView()
                        Text("正在执行规则流水线...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(debugSteps) { step in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(step.success ? .green : .red)
                            Text(step.stage)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(step.durationMs) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(step.summary)
                            .font(.caption)
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("原始书源配置") {
                DisclosureGroup("展开查看 / 编辑 JSON（\(record.rawJSON.count) 字符）") {
                    TextEditor(text: $record.rawJSON)
                        .font(.caption.monospaced())
                        .frame(minHeight: 240)

                    if let jsonError {
                        Text(jsonError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button("校验并保存修改") {
                        saveEditedJSON()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("书源详情与调试")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runDebug() async {
        guard let source = record.parsedSource else {
            jsonError = "当前 JSON 无法解析，请先修正后保存。"
            return
        }
        jsonError = nil
        isDebugging = true
        defer { isDebugging = false }
        let provider = LegadoProvider(source: source)
        debugSteps = await provider.runDebugPipeline(keyword: debugKeyword)
    }

    private func saveEditedJSON() {
        guard let data = record.rawJSON.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(LegadoBookSource.self, from: data) else {
            jsonError = "JSON 格式无效或缺少 bookSourceUrl / bookSourceName"
            return
        }
        jsonError = nil
        record.name = parsed.bookSourceName
        record.groupName = parsed.bookSourceGroup ?? ""
        record.enabled = parsed.enabled
        record.rawJSON = parsed.toPrettyJSONString()
        record.updatedAt = .now
        try? modelContext.save()
    }
}
