import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookSourceManagerView: View {
    enum HealthState: Equatable {
        case checking
        case healthy(ms: Int, count: Int)
        case empty(ms: Int)
        case failed(reason: String)
    }

    enum HealthFilter: String, CaseIterable {
        case all = "全部"
        case healthy = "可用"
        case failed = "失效"
    }

    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \BookSourceRecord.updatedAt, order: .reverse)
    var sources: [BookSourceRecord]

    @State private var searchText = ""
    @State private var selectedGroup = "全部"
    @State private var selectedMediaCategory: BookMediaCategory? = nil
    @State var healthFilter: HealthFilter = .all
    @State private var cachedFilteredSources: [BookSourceRecord] = []
    @State private var hasHydratedFilteredSources = false
    @State private var showPasteSheet = false
    @State private var showAIGenerateSheet = false
    @State private var showURLAlert = false
    @State private var importURLString = ""
    @State var statusBanner: String?
    @State var isImporting = false
    @State var showJSONExport = false
    @State var exportDocument = BookSourceJSONDocument()

    // Batch health check state
    @State var healthResults: [String: HealthState] = [:]
    @State var isHealthChecking = false
    @State var checkedCount = 0
    @State var checkTotal = 0
    @State var healthTask: Task<Void, Never>?
    @State private var sortByLatency = false
    @State private var showDeleteFailedConfirm = false
    @State private var showHealthCenter = false
    @State private var debuggingSource: BookSourceRecord? = nil
    @State private var selectedSourceURL: String? = nil

    // Remote subscriptions
    @State var subscriptionStore = BookSourceSubscriptionStore.shared
    @State private var showAddSubscriptionAlert = false
    @State private var newSubName = ""
    @State private var newSubURL = ""
    @State private var pendingDeleteSubscription: BookSourceSubscription?

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableGroups: [String] {
        let names = Set(sources.map { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return ["全部"] + names.sorted()
    }

    var failedSourceURLs: Set<String> {
        Set(healthResults.compactMap { key, val in
            if case .failed = val { return key }
            return nil
        })
    }

    var healthyCount: Int {
        healthResults.values.filter {
            if case .healthy = $0 { return true }
            return false
        }.count
    }

    private var filterCacheKey: String {
        let firstURL = sources.first?.sourceURL ?? ""
        let firstStamp = sources.first?.updatedAt.timeIntervalSince1970 ?? 0
        return "\(sources.count)|\(firstURL)|\(firstStamp)|\(selectedMediaCategory?.rawValue ?? "")|\(selectedGroup)|\(healthFilter)|\(searchText)|\(sortByLatency)|\(healthResults.count)"
    }

    var filteredSources: [BookSourceRecord] {
        hasHydratedFilteredSources ? cachedFilteredSources : computeFilteredSources()
    }

    private func recomputeFilteredSources() {
        cachedFilteredSources = computeFilteredSources()
        hasHydratedFilteredSources = true
    }

    private func computeFilteredSources() -> [BookSourceRecord] {
        var list = sources
        if let mediaFilter = selectedMediaCategory {
            list = list.filter { record in
                guard let parsed = record.parsedSource else { return mediaFilter == .novel }
                return SourceSearchMediaFilter.matches(
                    parsed,
                    category: mediaFilter,
                    cachedKinds: DiscoverExploreCache.shared.kindsBySource[parsed.bookSourceUrl] ?? []
                )
            }
        }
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

    private var resolvedSelectedSource: BookSourceRecord? {
        if let selectedSourceURL {
            if let match = filteredSources.first(where: { $0.sourceURL == selectedSourceURL }) {
                return match
            }
            if let match = sources.first(where: { $0.sourceURL == selectedSourceURL }) {
                return match
            }
        }
        return filteredSources.first
    }

    var body: some View {
        AnyView(
            GeometryReader { geo in
                if AdaptiveLayoutMetrics.isWideSplitEligible(width: geo.size.width) {
                    let leftWidth = min(max(geo.size.width * 0.42, 340), 420)
                    HStack(spacing: 0) {
                        sourceListView(isWideSplit: true)
                            .frame(width: leftWidth)

                        Divider().opacity(0.22)

                        Group {
                            if let record = resolvedSelectedSource {
                                BookSourceDetailDebugView(record: record, embeddedInSplitPane: true)
                                    .id(record.sourceURL)
                            } else {
                                ContentUnavailableView(
                                    "选择书源查看规则与调试",
                                    systemImage: "doc.text.magnifyingglass",
                                    description: Text("点击左侧任意书源，可在右侧直接编辑 JSON 规则并运行全链路调试。")
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .studyCanvas(palette)
                } else {
                    sourceListView(isWideSplit: false)
                }
            }
        )
        .navigationTitle("书源 3.0 管理")
        .task(id: filterCacheKey) {
            recomputeFilteredSources()
        }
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
        .confirmationDialog(
            "删除订阅「\(pendingDeleteSubscription?.name ?? "")」",
            isPresented: Binding(
                get: { pendingDeleteSubscription != nil },
                set: { if !$0 { pendingDeleteSubscription = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let sub = pendingDeleteSubscription {
                let count = trackedSourceCount(for: sub)
                Button("仅删除订阅（保留 \(count) 个书源）") {
                    withAnimation(AppMotion.snappy) {
                        subscriptionStore.removeSubscription(sub.id)
                        statusBanner = "已删除订阅「\(sub.name)」，保留已导入书源"
                    }
                    pendingDeleteSubscription = nil
                }
                Button("删除订阅及 \(count) 个已拉取书源", role: .destructive) {
                    withAnimation(AppMotion.snappy) {
                        let removed = subscriptionStore.removeSubscription(sub.id, deleteTrackedSourcesIn: modelContext)
                        statusBanner = "已删除订阅「\(sub.name)」及 \(removed) 个书源"
                    }
                    pendingDeleteSubscription = nil
                }
                Button("取消", role: .cancel) {
                    pendingDeleteSubscription = nil
                }
            }
        } message: {
            Text("可选择仅取消订阅链接，或一并清理该订阅拉取的书源。")
        }
        .searchable(text: $searchText, prompt: "搜索书源名称或分组")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { prepareJSONExport(filteredSources) } label: {
                        Label("导出当前筛选 JSON", systemImage: "square.and.arrow.up")
                    }
                    .disabled(filteredSources.isEmpty)
                    Divider()
                    Button {
                        showPasteSheet = true
                    } label: {
                        Label("粘贴 JSON 导入", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                            guard let url = urls.first else { return }
                            do {
                                let rawData = try SystemFilePicker.readFileData(from: url)
                                let data = AppFileImport.normalizedJSONData(from: rawData)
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
                    Button {
                        showAIGenerateSheet = true
                    } label: {
                        Label("AI 从网址生成书源", systemImage: "wand.and.stars")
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
        .task {
            await autoRefreshStaleSubscriptionsIfNeeded()
        }
        .onDisappear {
            healthTask?.cancel()
        }
        .fileExporter(isPresented: $showJSONExport, document: exportDocument,
                      contentType: .json, defaultFilename: "Legado书源") { result in
            switch result {
            case .success: statusBanner = "书源 JSON 已导出"
            case .failure(let error): statusBanner = "导出失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showHealthCenter) {
            BookSourceHealthCenterSheet(sources: sources)
        }
        .sheet(item: $debuggingSource) { record in
            BookSourceRuleDebuggerSheet(record: record)
        }
        .sheet(isPresented: $showPasteSheet) {
            PasteBookSourceSheet { rawText in
                importFromData(Data(rawText.utf8))
            }
        }
        .sheet(isPresented: $showAIGenerateSheet) {
            BookSourceAIDiagnosticSheet(mode: .generate { prettyJSON in
                importFromData(Data(prettyJSON.utf8))
            })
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

    private func trackedSourceCount(for sub: BookSourceSubscription) -> Int {
        let exclusive = subscriptionStore.exclusiveTrackedSourceURLs(for: sub.id)
        guard !exclusive.isEmpty else { return 0 }
        return sources.reduce(into: 0) { count, record in
            if exclusive.contains(record.sourceURL) { count += 1 }
        }
    }

    private func requestDeleteSubscription(_ sub: BookSourceSubscription) {
        if trackedSourceCount(for: sub) > 0 {
            pendingDeleteSubscription = sub
        } else {
            withAnimation(AppMotion.snappy) {
                subscriptionStore.removeSubscription(sub.id)
                statusBanner = "已删除订阅「\(sub.name)」"
            }
        }
    }

    private func sourceListView(isWideSplit: Bool) -> some View {
        let activeURL = resolvedSelectedSource?.sourceURL
        return List {
            if let statusBanner {
                Section {
                    HStack(spacing: 8) {
                        Text(statusBanner)
                            .font(.footnote)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.snappy) {
                                self.statusBanner = nil
                            }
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
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    if !healthResults.isEmpty {
                                        Text("可用 \(healthyCount) · 失效 \(failedSourceURLs.count)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    } else {
                                        Text("并发探测搜索可用性与响应耗时")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                Spacer(minLength: 8)
                                HStack(spacing: 6) {
                                    Button {
                                        showHealthCenter = true
                                    } label: {
                                        Text("体检中心")
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        startBatchHealthCheck()
                                    } label: {
                                        Label("一键体检", systemImage: "stethoscope")
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .foregroundStyle(palette.primaryButtonFg)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(palette.primaryButtonBg, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        if !isHealthChecking && !failedSourceURLs.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(HealthFilter.allCases, id: \.self) { mode in
                                    Button {
                                        withAnimation(AppMotion.snappy) {
                                            healthFilter = mode
                                        }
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
                                    withAnimation(AppMotion.snappy) {
                                        sortByLatency.toggle()
                                    }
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

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                let allActive = selectedMediaCategory == nil
                                Button {
                                    withAnimation(AppMotion.snappy) {
                                        selectedMediaCategory = nil
                                    }
                                } label: {
                                    Text("全部类型")
                                        .font(.caption2.weight(allActive ? .semibold : .medium))
                                        .foregroundStyle(allActive ? palette.primaryButtonFg : palette.inkPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            allActive ? palette.primaryButtonBg : palette.cardElevated,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)

                                ForEach(SourceSearchMediaFilter.orderedCategories) { category in
                                    let active = selectedMediaCategory == category
                                    Button {
                                        withAnimation(AppMotion.snappy) {
                                            selectedMediaCategory = active ? nil : category
                                        }
                                    } label: {
                                        Label(category.label, systemImage: category.systemImage)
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

                        if availableGroups.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(availableGroups, id: \.self) { group in
                                        let active = selectedGroup == group
                                        Button {
                                            withAnimation(AppMotion.snappy) {
                                                selectedGroup = group
                                            }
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

                if !subscriptionStore.subscriptions.isEmpty {
                    Toggle("进入时自动拉取超 24 小时订阅", isOn: $subscriptionStore.autoRefreshEnabled)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .tint(palette.accent)
                        .studyListRow(palette)
                }

                ForEach(subscriptionStore.subscriptions) { sub in
                    HStack(spacing: 6) {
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
                            if let err = sub.lastErrorMessage, !err.isEmpty {
                                Text("上次失败：\(err)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(palette.destructiveInk)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        Button {
                            Task { await refreshSingleSubscription(sub) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline)
                                .foregroundStyle(palette.accent)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(subscriptionStore.isRefreshing)
                        .accessibilityLabel("拉取更新订阅 \(sub.name)")

                        Button(role: .destructive) {
                            requestDeleteSubscription(sub)
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                                .foregroundStyle(palette.destructiveInk)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("删除订阅 \(sub.name)")
                    }
                    .studyListRow(palette)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            requestDeleteSubscription(sub)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            requestDeleteSubscription(sub)
                        } label: {
                            Label("删除订阅", systemImage: "trash")
                        }
                    }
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
                        let isSelected = isWideSplit && activeURL == record.sourceURL
                        Group {
                            if isWideSplit {
                                Button {
                                    selectedSourceURL = record.sourceURL
                                } label: {
                                    sourceRowContent(record)
                                }
                                .buttonStyle(.plain)
                                .ipadHoverHighlight()
                            } else {
                                NavigationLink {
                                    BookSourceDetailDebugView(record: record)
                                } label: {
                                    sourceRowContent(record)
                                }
                            }
                        }
                        .studyListRow(palette, highlighted: isSelected)
                        .contextMenu {
                            Button { debuggingSource = record } label: {
                                Label("分步规则调试", systemImage: "ladybug")
                            }
                            Button { prepareJSONExport([record]) } label: {
                                Label("导出此书源 JSON", systemImage: "square.and.arrow.up")
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                if selectedSourceURL == record.sourceURL {
                                    selectedSourceURL = nil
                                }
                                LegadoRuntimeStore.shared.purgeAllData(forSourceKey: record.sourceURL)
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
        .animation(AppMotion.snappy, value: isHealthChecking)
        .animation(AppMotion.gentle, value: statusBanner)
        .studyCanvas(palette)
    }

    private func sourceRowContent(_ record: BookSourceRecord) -> some View {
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
        .contentShape(Rectangle())
    }
}
