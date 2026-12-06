import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookSourceManagerView: View {
    private enum HealthState: Equatable {
        case checking
        case healthy(ms: Int, count: Int)
        case empty(ms: Int)
        case failed(reason: String)
    }

    private enum HealthFilter: String, CaseIterable {
        case all = "全部"
        case healthy = "可用"
        case failed = "失效"
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \BookSourceRecord.updatedAt, order: .reverse)
    private var sources: [BookSourceRecord]

    @State private var searchText = ""
    @State private var selectedGroup = "全部"
    @State private var healthFilter: HealthFilter = .all
    @State private var showPasteSheet = false
    @State private var showURLAlert = false
    @State private var importURLString = ""
    @State private var statusBanner: String?
    @State private var isImporting = false

    // Batch health check state
    @State private var healthResults: [String: HealthState] = [:]
    @State private var isHealthChecking = false
    @State private var checkedCount = 0
    @State private var checkTotal = 0
    @State private var healthTask: Task<Void, Never>?
    @State private var sortByLatency = false
    @State private var showDeleteFailedConfirm = false

    // Remote subscriptions
    @State private var subscriptionStore = BookSourceSubscriptionStore.shared
    @State private var showAddSubscriptionAlert = false
    @State private var newSubName = ""
    @State private var newSubURL = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableGroups: [String] {
        let names = Set(sources.map { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return ["全部"] + names.sorted()
    }

    private var failedSourceURLs: Set<String> {
        Set(healthResults.compactMap { key, val in
            if case .failed = val { return key }
            return nil
        })
    }

    private var healthyCount: Int {
        healthResults.values.filter {
            if case .healthy = $0 { return true }
            return false
        }.count
    }

    private var filteredSources: [BookSourceRecord] {
        var list = sources
        if selectedGroup != "全部" {
            list = list.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) == selectedGroup }
        }
        switch healthFilter {
        case .all:
            break
        case .healthy:
            list = list.filter {
                if case .healthy = healthResults[$0.sourceURL] { return true }
                return false
            }
        case .failed:
            list = list.filter {
                if case .failed = healthResults[$0.sourceURL] { return true }
                return false
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(q) ||
                $0.groupName.localizedCaseInsensitiveContains(q) ||
                $0.sourceURL.localizedCaseInsensitiveContains(q)
            }
        }
        if sortByLatency && !healthResults.isEmpty {
            list.sort { lhs, rhs in
                latencyRank(for: lhs.sourceURL) < latencyRank(for: rhs.sourceURL)
            }
        }
        return list
    }

    private func latencyRank(for url: String) -> Int {
        switch healthResults[url] {
        case .healthy(let ms, _): return ms
        case .empty(let ms): return 50_000 + ms
        case .checking: return 100_000
        case .none: return 150_000
        case .failed: return 200_000
        }
    }

    var body: some View {
        List {
            if let statusBanner {
                Section {
                    HStack(spacing: 8) {
                        Text(statusBanner)
                            .font(.footnote)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Button {
                            self.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .studyListRow(palette)
                }
            }

            if !sources.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            if isHealthChecking {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.accent)
                                Text("书源体检中（\(checkedCount)/\(max(1, checkTotal))）...")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .monospacedDigit()
                                Spacer()
                                Button("停止") {
                                    healthTask?.cancel()
                                    isHealthChecking = false
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("批量测速与失效校验")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if !healthResults.isEmpty {
                                        Text("可用 \(healthyCount) · 失效 \(failedSourceURLs.count)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)
                                    } else {
                                        Text("并发探测搜索可用性与响应耗时")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                                Spacer()
                                Button {
                                    startBatchHealthCheck()
                                } label: {
                                    Label("一键体检", systemImage: "stethoscope")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(palette.primaryButtonBg, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !isHealthChecking && !failedSourceURLs.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(HealthFilter.allCases, id: \.self) { mode in
                                    Button {
                                        healthFilter = mode
                                    } label: {
                                        Text(mode.rawValue)
                                            .font(.caption2.weight(healthFilter == mode ? .semibold : .medium))
                                            .foregroundStyle(healthFilter == mode ? palette.primaryButtonFg : palette.inkSecondary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                healthFilter == mode ? palette.primaryButtonBg : palette.cardElevated,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }

                                Spacer()

                                Button {
                                    sortByLatency.toggle()
                                } label: {
                                    Label("按耗时", systemImage: "arrow.up.arrow.down")
                                        .font(.caption2.weight(sortByLatency ? .semibold : .medium))
                                        .foregroundStyle(sortByLatency ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(sortByLatency ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Menu {
                                    Button {
                                        disableFailedSources()
                                    } label: {
                                        Label("一键停用 \(failedSourceURLs.count) 个失效源", systemImage: "pause.circle")
                                    }
                                    Button(role: .destructive) {
                                        showDeleteFailedConfirm = true
                                    } label: {
                                        Label("彻底清理 \(failedSourceURLs.count) 个失效源", systemImage: "trash")
                                    }
                                } label: {
                                    Text("处理失效(\(failedSourceURLs.count))")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                            }
                        }

                        if availableGroups.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(availableGroups, id: \.self) { group in
                                        let active = selectedGroup == group
                                        Button {
                                            selectedGroup = group
                                        } label: {
                                            Text(group)
                                                .font(.caption2.weight(active ? .semibold : .medium))
                                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(
                                                    active ? palette.primaryButtonBg : palette.cardElevated,
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .studyListRow(palette)
                }
            }

            // Remote Book Source Subscriptions
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在线书源订阅（\(subscriptionStore.subscriptions.count)）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("保存书源合集 URL，一键增量拉取更新")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Button {
                        newSubName = ""
                        newSubURL = ""
                        showAddSubscriptionAlert = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)

                    if !subscriptionStore.subscriptions.isEmpty {
                        Button {
                            Task { await refreshSubscriptions() }
                        } label: {
                            if subscriptionStore.isRefreshing {
                                ProgressView().controlSize(.small).tint(palette.accent)
                            } else {
                                Text("更新全部")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                        }
                        .disabled(subscriptionStore.isRefreshing)
                        .buttonStyle(.plain)
                    }
                }
                .studyListRow(palette)

                ForEach(subscriptionStore.subscriptions) { sub in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sub.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(sub.urlString)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                            if let last = sub.lastUpdatedAt {
                                Text("上次更新：\(last.formatted(date: .abbreviated, time: .shortened)) · 共 \(sub.lastSourceCount) 条")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            subscriptionStore.removeSubscription(sub.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .studyListRow(palette)
                }
            }

            if filteredSources.isEmpty {
                ContentUnavailableView(
                    sources.isEmpty ? "暂无自定义书源" : "当前筛选下无书源",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(sources.isEmpty
                        ? "支持导入兼容阅读 3.0（Legado）格式的 JSON 书源，可从剪贴板粘贴、本地文件或 URL 导入。"
                        : "可切换分组、体检状态或清空搜索关键词。")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("已导入（\(sources.filter(\.enabled).count)/\(sources.count) 已启用）") {
                    ForEach(filteredSources) { record in
                        NavigationLink {
                            BookSourceDetailDebugView(record: record)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(record.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        if let health = healthResults[record.sourceURL] {
                                            healthBadge(for: health)
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        if let parsed = record.parsedSource {
                                            if parsed.isAudioSource {
                                                Text("有声")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(palette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.accent.opacity(0.14), in: Capsule())
                                            }
                                            if parsed.hasExploreRules {
                                                Text("发现")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(palette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.accent.opacity(0.10), in: Capsule())
                                            } else {
                                                Text("仅搜索")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(palette.inkMuted)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.cardElevated, in: Capsule())
                                            }
                                        }
                                        if !record.groupName.isEmpty {
                                            Text(record.groupName)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.cardElevated, in: Capsule())
                                        }
                                        Text(record.sourceURL)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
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
                                .tint(palette.accent)
                            }
                        }
                        .studyListRow(palette)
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
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("书源 3.0 管理")
        .hidesMainDock()
        .alert("彻底清理失效书源？", isPresented: $showDeleteFailedConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除 \(failedSourceURLs.count) 个失效源", role: .destructive) {
                deleteFailedSources()
            }
        } message: {
            Text("将永久删除本次体检失败的 \(failedSourceURLs.count) 条书源记录，无法撤销。")
        }
        .alert("添加书源订阅", isPresented: $showAddSubscriptionAlert) {
            TextField("订阅名称（如：精选书源合集）", text: $newSubName)
            TextField("书源 JSON 订阅 URL (https://...)", text: $newSubURL)
            Button("取消", role: .cancel) {}
            Button("保存并订阅") {
                if let added = subscriptionStore.addSubscription(name: newSubName, urlString: newSubURL) {
                    statusBanner = "已添加订阅「\(added.name)」，点击「更新全部」拉取最新书源"
                } else {
                    statusBanner = "订阅链接格式无效，请输入 http/https 地址"
                }
            }
        } message: {
            Text("支持任意返回阅读 3.0 JSON 数组的远程链接。")
        }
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
                        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                            guard let url = urls.first else { return }
                            do {
                                let data = try SystemFilePicker.readFileData(from: url)
                                importFromData(data)
                            } catch {
                                statusBanner = "读取文件失败：\(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Label("从 JSON 文件导入", systemImage: "folder")
                    }
                    Button {
                        importURLString = ""
                        showURLAlert = true
                    } label: {
                        Label("从网络 URL 导入", systemImage: "link")
                    }
                    if !sources.isEmpty {
                        Divider()
                        Button {
                            setAllEnabled(true)
                        } label: {
                            Label("全部启用", systemImage: "checkmark.circle")
                        }
                        Button {
                            setAllEnabled(false)
                        } label: {
                            Label("全部停用", systemImage: "slash.circle")
                        }
                    }
                } label: {
                    Label("更多操作", systemImage: "plus")
                }
                .disabled(isImporting)
            }
        }
        .onDisappear {
            healthTask?.cancel()
        }
        .sheet(isPresented: $showPasteSheet) {
            PasteBookSourceSheet { rawText in
                importFromData(Data(rawText.utf8))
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

    @ViewBuilder
    private func healthBadge(for state: HealthState) -> some View {
        switch state {
        case .checking:
            ProgressView()
                .controlSize(.mini)
        case .healthy(let ms, _):
            Text("\(ms)ms")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppSkinPalette.covers.highlight)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.accent, in: Capsule())
        case .empty(let ms):
            Text("空结果 · \(ms)ms")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.cardElevated, in: Capsule())
        case .failed:
            Text("失效")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.inkMuted.opacity(0.22), in: Capsule())
        }
    }

    // MARK: - Batch Health Check

    private func startBatchHealthCheck() {
        healthTask?.cancel()
        let targets = filteredSources
        guard !targets.isEmpty else { return }

        healthFilter = .all
        isHealthChecking = true
        checkedCount = 0
        checkTotal = targets.count
        var initial: [String: HealthState] = [:]
        for r in targets {
            initial[r.sourceURL] = .checking
        }
        healthResults = initial

        let workItems: [(url: String, parsed: LegadoBookSource?)] = targets.map { ($0.sourceURL, $0.parsedSource) }

        healthTask = Task {
            let maxConcurrency = 6
            var nextIndex = 0

            await withTaskGroup(of: (String, HealthState).self) { group in
                func enqueueNext() {
                    guard nextIndex < workItems.count else { return }
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.probeSource(url: item.url, source: item.parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, workItems.count) {
                    enqueueNext()
                }

                for await (url, state) in group {
                    if Task.isCancelled { break }
                    healthResults[url] = state
                    checkedCount += 1
                    enqueueNext()
                }
            }

            guard !Task.isCancelled else { return }
            isHealthChecking = false
            statusBanner = "体检完成：可用 \(healthyCount) 条，失效 \(failedSourceURLs.count) 条。"
        }
    }

    private nonisolated static func probeSource(url: String, source: LegadoBookSource?) async -> (String, HealthState) {
        guard let source else {
            return (url, .failed(reason: "JSON 解析失败"))
        }
        let keyword = (source.ruleSearch?.checkKeyWord?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "斗破"
        let start = ContinuousClock.now
        do {
            let items = try await LegadoProvider(source: source).search(keyword: keyword)
            let dur = start.duration(to: .now)
            let ms = max(1, Int((Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18) * 1000))
            if items.isEmpty {
                return (url, .empty(ms: ms))
            }
            return (url, .healthy(ms: ms, count: items.count))
        } catch {
            return (url, .failed(reason: error.localizedDescription))
        }
    }

    private func disableFailedSources() {
        let failed = failedSourceURLs
        guard !failed.isEmpty else { return }
        var disabled = 0
        for rec in sources where failed.contains(rec.sourceURL) && rec.enabled {
            rec.enabled = false
            disabled += 1
        }
        try? modelContext.save()
        statusBanner = "已一键停用 \(disabled) 个失效书源。"
    }

    private func deleteFailedSources() {
        let targets = sources.filter { failedSourceURLs.contains($0.sourceURL) }
        guard !targets.isEmpty else { return }
        let count = targets.count
        for rec in targets {
            healthResults.removeValue(forKey: rec.sourceURL)
            modelContext.delete(rec)
        }
        try? modelContext.save()
        healthFilter = .all
        statusBanner = "已彻底清理 \(count) 个失效书源。"
    }

    private func refreshSubscriptions() async {
        let summary = await subscriptionStore.refreshAll(into: modelContext, existingRecords: sources)
        statusBanner = "订阅更新完成（成功 \(summary.updatedSubscriptions) / 失败 \(summary.failedSubscriptions)）：新增 \(summary.insertedSources) 条，更新 \(summary.updatedSources) 条，保留本地修改 \(summary.skippedSources) 条。"
    }

    private func setAllEnabled(_ enabled: Bool) {
        for rec in filteredSources {
            rec.enabled = enabled
        }
        try? modelContext.save()
        statusBanner = enabled ? "已启用当前列表中的 \(filteredSources.count) 个书源。" : "已停用当前列表中的 \(filteredSources.count) 个书源。"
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    let onImport: (String) -> Void
    @State private var jsonText = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴单个或多个阅读 3.0 书源 JSON（支持数组 `[...]` 或单对象 `{...}`）")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal)

                TextEditor(text: $jsonText)
                    .font(.caption.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(palette.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
            }
            .padding(.top, 12)
            .studyCanvas(palette)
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
    @Environment(ThemeManager.self) private var themeManager
    @Bindable var record: BookSourceRecord

    @State private var debugKeyword = "测试"
    @State private var debugSteps: [LegadoDebugStep] = []
    @State private var isDebugging = false
    @State private var jsonError: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Form {
            Section("基本信息") {
                LabeledContent("名称", value: record.name)
                LabeledContent("地址", value: record.sourceURL)
                Toggle("启用该书源", isOn: $record.enabled)
                    .tint(palette.accent)
                    .onChange(of: record.enabled) { _, _ in try? modelContext.save() }

                if let parsed = record.parsedSource,
                   (!parsed.parsedLoginUI.isEmpty || (parsed.loginUrl?.isEmpty == false)) {
                    NavigationLink {
                        BookSourceLoginView(source: parsed)
                    } label: {
                        Label("登录与书源设置（loginUi）", systemImage: "person.badge.key")
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .listRowBackground(palette.cardSurface)

            Section("单源调试器（搜索 → 目录 → 正文）") {
                HStack {
                    TextField("输入调试关键词", text: $debugKeyword)
                        .textInputAutocapitalization(.never)
                    Button("运行调试") {
                        Task { await runDebug() }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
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
                            .tint(palette.accent)
                        Text("正在执行规则流水线...")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }

                ForEach(debugSteps) { step in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(step.success ? palette.accent : palette.inkMuted)
                            Text(step.stage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("\(step.durationMs) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Text(step.summary)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkMuted)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .listRowBackground(palette.cardSurface)

            Section("原始书源配置") {
                DisclosureGroup("展开查看 / 编辑 JSON（\(record.rawJSON.count) 字符）") {
                    TextEditor(text: $record.rawJSON)
                        .font(.caption.monospaced())
                        .frame(minHeight: 240)

                    if let jsonError {
                        Text(jsonError)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    Button("校验并保存修改") {
                        saveEditedJSON()
                    }
                    .foregroundStyle(palette.accent)
                }
            }
            .listRowBackground(palette.cardSurface)
        }
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("书源详情与调试")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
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
