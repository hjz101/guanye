import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - iOS-Style Widget Gallery ("+" Add / Import / Manage Widgets)

struct JournalWidgetGallerySheet: View {
    @Bindable var widgetStore: JournalWidgetStore
    let snapshot: JournalStatsSnapshot
    let recentBooks: [Book]
    let palette: AppSkinPalette

    @Environment(\.dismiss) private var dismiss

    enum FilterTab: String, CaseIterable, Identifiable {
        case all = "全部"
        case custom = "自定义与第三方"
        case builtIn = "内置组件"
        var id: String { rawValue }
    }

    @State private var selectedTab: FilterTab = .all
    @State private var selectedSizes: [String: JournalWidgetSize] = [:]
    @State private var editingWidget: JournalWidgetDefinition?
    @State private var exportURL: URL?
    @State private var showSpecSheet = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Top Filter + Quick Actions
                        HStack(spacing: 8) {
                            ForEach(FilterTab.allCases) { tab in
                                let active = (selectedTab == tab)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedTab = tab
                                    }
                                } label: {
                                    Text(tab.rawValue)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background {
                                            if active {
                                                Capsule().fill(palette.primaryButtonBg)
                                            }
                                        }
                                        .liquidGlassSurface(
                                            palette,
                                            in: Capsule(),
                                            interactive: true,
                                            tintOverride: active ? palette.primaryButtonBg.opacity(0.22) : nil
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                        }

                        // Import & Authoring Strip
                        HStack(spacing: 8) {
                            galleryQuickPill(title: "新建小组件", icon: "plus.square.on.square", accented: true) {
                                editingWidget = JournalWidgetDefinition(
                                    name: "我的手帐小组件",
                                    author: "我",
                                    summary: "自由组合的阅读数据卡片",
                                    engine: .declarative,
                                    supportedSizes: [.small, .medium, .large],
                                    defaultSize: .medium,
                                    blocks: [
                                        JournalDeclarativeBlock(kind: .metric, field: .todayMinutes, title: "今日阅读"),
                                        JournalDeclarativeBlock(kind: .progressBar, title: "每日目标"),
                                        JournalDeclarativeBlock(kind: .sparkline, title: "近七日")
                                    ]
                                )
                            }

                            Menu {
                                Button {
                                    presentWidgetFilePicker()
                                } label: {
                                    Label("导入 .json / .guanyewidget 文件", systemImage: "doc.badge.plus")
                                }
                                Button {
                                    importFromClipboard()
                                } label: {
                                    Label("从剪贴板粘贴 JSON 导入", systemImage: "doc.on.clipboard")
                                }
                            } label: {
                                galleryQuickPillLabel(title: "导入第三方", icon: "square.and.arrow.down", accented: false)
                            }

                            galleryQuickPill(title: "制作规范", icon: "doc.text", accented: false) {
                                showSpecSheet = true
                            }
                        }

                        if let statusBanner {
                            Text(statusBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        if selectedTab == .all || selectedTab == .custom {
                            sectionHeader("自定义与第三方小组件", count: widgetStore.customWidgets.count)
                            ForEach(widgetStore.customWidgets) { widget in
                                customWidgetGalleryCard(widget)
                            }
                        }

                        if selectedTab == .all || selectedTab == .builtIn {
                            sectionHeader("内置手帐模块", count: ReadingJournalModule.allCases.count)
                            ForEach(ReadingJournalModule.allCases) { module in
                                builtInGalleryRow(module)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("添加小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(item: $editingWidget) { widget in
                JournalWidgetEditorSheet(
                    initialWidget: widget,
                    widgetStore: widgetStore,
                    snapshot: snapshot,
                    recentBooks: recentBooks,
                    palette: palette
                ) { saved in
                    statusBanner = "已保存「\(saved.name)」"
                }
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let url = exportURL {
                    ShareActivitySheet(activityItems: [url]) {
                        exportURL = nil
                    }
                }
            }
            .sheet(isPresented: $showSpecSheet) {
                JournalThirdPartySpecSheet(palette: palette)
            }
            .alert("导入失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("\(count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.inkMuted)
            Spacer()
        }
        .padding(.top, 4)
    }

    private func customWidgetGalleryCard(_ widget: JournalWidgetDefinition) -> some View {
        let activeSize = selectedSizes[widget.id] ?? widget.defaultSize

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(widget.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(widget.engine.shortName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                    }
                    Text("\(widget.author) · v\(widget.version)\(widget.summary.isEmpty ? "" : " · \(widget.summary)")")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Menu {
                    Button {
                        editingWidget = widget.isBuiltInTemplate
                            ? widgetStore.makeEditableCopy(of: widget)
                            : widget
                    } label: {
                        Label(widget.isBuiltInTemplate ? "复制并自定义编辑" : "编辑内容与代码", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        exportWidget(widget)
                    } label: {
                        Label("导出分享 (.guanyewidget.json)", systemImage: "square.and.arrow.up")
                    }
                    if !widget.isBuiltInTemplate {
                        Divider()
                        Button(role: .destructive) {
                            widgetStore.deleteCustomWidget(id: widget.id)
                            statusBanner = "已删除「\(widget.name)」"
                        } label: {
                            Label("删除小组件", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
            }

            // Live Rendered Preview in Selected Size
            HStack {
                if activeSize == .small {
                    JournalWidgetCardView(
                        definition: widget,
                        size: .small,
                        snapshot: snapshot,
                        recentBooks: recentBooks,
                        palette: palette
                    )
                    .frame(width: 172)
                    Spacer(minLength: 0)
                } else {
                    JournalWidgetCardView(
                        definition: widget,
                        size: activeSize,
                        snapshot: snapshot,
                        recentBooks: recentBooks,
                        palette: palette
                    )
                }
            }

            // Size Picker + Add Button
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(widget.supportedSizes) { sz in
                        let isChosen = (activeSize == sz)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selectedSizes[widget.id] = sz
                            }
                        } label: {
                            Text(sz.badgeLabel)
                                .font(.caption2.weight(isChosen ? .semibold : .medium))
                                .foregroundStyle(isChosen ? palette.accent : palette.inkSecondary)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 32)
                                .background(
                                    isChosen ? palette.accent.opacity(0.15) : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    widgetStore.addCustomWidgetToBoard(widget.id, size: activeSize)
                    statusBanner = "已添加「\(widget.name)（\(activeSize.displayName)）」到手帐"
                } label: {
                    Label("添加到手帐", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20)
    }

    private func builtInGalleryRow(_ module: ReadingJournalModule) -> some View {
        let onBoard = widgetStore.isBuiltInOnBoard(module)
        let activeSize = selectedSizes["builtin.\(module.rawValue)"] ?? module.defaultWidgetSize

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: module.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 32, height: 32)
                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(module.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("支持：\(module.supportedWidgetSizes.map(\.badgeLabel).joined(separator: " / "))")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer()

                Button {
                    if onBoard {
                        widgetStore.toggleBuiltIn(module)
                        statusBanner = "已移出「\(module.title)」"
                    } else {
                        widgetStore.addBuiltIn(module, size: activeSize)
                        statusBanner = "已添加「\(module.title)」"
                    }
                } label: {
                    Text(onBoard ? "已添加" : "添加")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(onBoard ? palette.inkSecondary : palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(
                            onBoard ? palette.cardElevated : palette.primaryButtonBg,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            if module.supportedWidgetSizes.count > 1 {
                HStack(spacing: 6) {
                    ForEach(module.supportedWidgetSizes) { sz in
                        let isChosen = (activeSize == sz)
                        Button {
                            selectedSizes["builtin.\(module.rawValue)"] = sz
                            if onBoard, let entry = widgetStore.boardEntries.first(where: { $0.builtinModule == module }) {
                                widgetStore.setSize(entryID: entry.id, size: sz)
                            }
                        } label: {
                            Text(sz.badgeLabel)
                                .font(.caption2.weight(isChosen ? .semibold : .medium))
                                .foregroundStyle(isChosen ? palette.accent : palette.inkSecondary)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 28)
                                .background(
                                    isChosen ? palette.accent.opacity(0.15) : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func galleryQuickPill(title: String, icon: String, accented: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            galleryQuickPillLabel(title: title, icon: icon, accented: accented)
        }
        .buttonStyle(.plain)
    }

    private func galleryQuickPillLabel(title: String, icon: String, accented: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(accented ? palette.primaryButtonFg : palette.inkPrimary)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background {
            if accented {
                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(palette.primaryButtonBg)
            }
        }
        .liquidGlassSurface(
            palette,
            in: RoundedRectangle(cornerRadius: 13, style: .continuous),
            interactive: true,
            tintOverride: accented ? palette.primaryButtonBg.opacity(0.22) : nil
        )
    }

    private func presentWidgetFilePicker() {
        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
            handleFileImport(.success(urls))
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            errorMessage = err.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let imported = try widgetStore.importWidget(from: data, addToBoard: true)
                statusBanner = "已导入并添加第三方小组件「\(imported.name)」"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importFromClipboard() {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              let data = text.data(using: .utf8), !data.isEmpty else {
            errorMessage = "剪贴板为空，请先复制第三方小组件 JSON 代码"
            return
        }
        do {
            let imported = try widgetStore.importWidget(from: data, addToBoard: true)
            statusBanner = "已从剪贴板导入并添加「\(imported.name)」"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportWidget(_ widget: JournalWidgetDefinition) {
        do {
            exportURL = try widgetStore.exportWidgetFile(widget)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Visual Configurator + Live Code Editor Sheet

struct JournalWidgetEditorSheet: View {
    @Bindable var widgetStore: JournalWidgetStore
    let snapshot: JournalStatsSnapshot
    let recentBooks: [Book]
    let palette: AppSkinPalette
    let onSaved: (JournalWidgetDefinition) -> Void

    @Environment(\.dismiss) private var dismiss

    enum EditorTab: String, CaseIterable, Identifiable {
        case visual = "可视化配置"
        case code = "代码编辑"
        var id: String { rawValue }
    }

    @State private var draft: JournalWidgetDefinition
    @State private var activeTab: EditorTab = .visual
    @State private var previewSize: JournalWidgetSize
    @State private var jsonCodeBuffer: String = ""
    @State private var codeError: String?
    @State private var exportURL: URL?
    @State private var saveError: String?

    init(
        initialWidget: JournalWidgetDefinition,
        widgetStore: JournalWidgetStore,
        snapshot: JournalStatsSnapshot,
        recentBooks: [Book],
        palette: AppSkinPalette,
        onSaved: @escaping (JournalWidgetDefinition) -> Void
    ) {
        self.widgetStore = widgetStore
        self.snapshot = snapshot
        self.recentBooks = recentBooks
        self.palette = palette
        self.onSaved = onSaved
        var editable = initialWidget
        editable.isBuiltInTemplate = false
        self._draft = State(initialValue: editable)
        self._previewSize = State(initialValue: editable.defaultSize)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Live Preview Canvas
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("实时预览")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                Spacer()
                                HStack(spacing: 4) {
                                    ForEach(draft.supportedSizes) { sz in
                                        let active = (previewSize == sz)
                                        Button {
                                            previewSize = sz
                                        } label: {
                                            Text(sz.displayName)
                                                .font(.caption2.weight(active ? .semibold : .medium))
                                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                                .padding(.horizontal, 10)
                                                .frame(minHeight: 26)
                                                .background(
                                                    active ? palette.primaryButtonBg : palette.cardElevated,
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            HStack {
                                if previewSize == .small {
                                    Spacer(minLength: 0)
                                    JournalWidgetCardView(
                                        definition: draft,
                                        size: .small,
                                        snapshot: snapshot,
                                        recentBooks: recentBooks,
                                        palette: palette
                                    )
                                    .frame(width: 176)
                                    Spacer(minLength: 0)
                                } else {
                                    JournalWidgetCardView(
                                        definition: draft,
                                        size: previewSize,
                                        snapshot: snapshot,
                                        recentBooks: recentBooks,
                                        palette: palette
                                    )
                                }
                            }
                        }

                        // Mode Segmented Picker
                        Picker("编辑模式", selection: $activeTab) {
                            ForEach(EditorTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: activeTab) { _, newTab in
                            if newTab == .code && draft.engine == .declarative {
                                syncDraftToJSONBuffer()
                            }
                        }

                        if activeTab == .visual {
                            visualConfiguratorSection
                        } else {
                            codeEditorSection
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("编辑小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        exportDraft()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .foregroundStyle(palette.inkPrimary)

                    Button("保存") {
                        saveDraft()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                syncDraftToJSONBuffer()
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let url = exportURL {
                    ShareActivitySheet(activityItems: [url]) {
                        exportURL = nil
                    }
                }
            }
            .alert("无法保存", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("知道了", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    // MARK: - Visual Configurator

    private var visualConfiguratorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Identity & Engine Card
            VStack(spacing: 10) {
                HStack {
                    Text("名称")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 56, alignment: .leading)
                    TextField("小组件名称", text: $draft.name)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                }
                Divider().opacity(0.35)
                HStack {
                    Text("作者")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 56, alignment: .leading)
                    TextField("作者署名", text: $draft.author)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                }
                Divider().opacity(0.35)
                HStack {
                    Text("引擎")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Picker("引擎", selection: $draft.engine) {
                        ForEach(JournalWidgetEngineKind.allCases) { kind in
                            Text(kind.shortName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                    .onChange(of: draft.engine) { _, newEngine in
                        if newEngine == .html && (draft.htmlTemplate?.isEmpty ?? true) {
                            draft.htmlTemplate = JournalWidgetStore.starterWidgets.last?.htmlTemplate
                            draft.cssTemplate = JournalWidgetStore.starterWidgets.last?.cssTemplate
                        } else if newEngine == .declarative && draft.blocks.isEmpty {
                            draft.blocks = [
                                JournalDeclarativeBlock(kind: .metric, field: .todayMinutes, title: "今日阅读"),
                                JournalDeclarativeBlock(kind: .progressBar, title: "每日目标")
                            ]
                        }
                    }
                }
                Divider().opacity(0.35)
                Toggle("使用原生液态玻璃底板", isOn: $draft.useLiquidGlass)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)

            // Supported Sizes Card
            VStack(alignment: .leading, spacing: 8) {
                Text("允许调节的尺寸")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                HStack(spacing: 8) {
                    ForEach(JournalWidgetSize.allCases) { sz in
                        let enabled = draft.supportedSizes.contains(sz)
                        Button {
                            toggleSupportedSize(sz)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                    .font(.caption)
                                Text(sz.badgeLabel)
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(enabled ? palette.accent : palette.inkSecondary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                enabled ? palette.accent.opacity(0.14) : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)

            // Accent Color Override
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("强调色")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if draft.accentHex != nil {
                        Button("恢复跟随主题") {
                            draft.accentHex = nil
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                    } else {
                        Text("跟随主题")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                ColorPicker(
                    "自定义强调色",
                    selection: Binding(
                        get: {
                            if let hex = draft.accentHex, let ui = UIColor(hexString: hex) {
                                return Color(uiColor: ui)
                            }
                            return palette.accent
                        },
                        set: { newColor in
                            draft.accentHex = UIColor(newColor).hexString
                        }
                    ),
                    supportsOpacity: false
                )
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)

            // Engine-Specific Content Configurator
            if draft.engine == .declarative {
                declarativeBlocksConfigurator
            } else {
                htmlQuickVariablesBar
                Button {
                    activeTab = .code
                } label: {
                    Label("打开 HTML / CSS 代码编辑器", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var declarativeBlocksConfigurator: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("显示内容积木（\(draft.blocks.count)）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Menu {
                    ForEach(JournalDeclarativeBlockKind.allCases) { kind in
                        Button {
                            draft.blocks.append(JournalDeclarativeBlock(
                                kind: kind,
                                field: kind == .metric ? .todayMinutes : nil,
                                title: kind.displayName,
                                text: kind == .text ? "连续打卡 {{streakDays}} 天" : nil
                            ))
                        } label: {
                            Label(kind.displayName, systemImage: kind.systemImage)
                        }
                    }
                } label: {
                    Label("添加内容", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }

            ForEach(draft.blocks) { block in
                let blockID = block.id
                let currentIndex = draft.blocks.firstIndex(where: { $0.id == blockID })
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: block.kind.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text(block.kind.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }), idx > 0 else { return }
                            draft.blocks.swapAt(idx, idx - 1)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.caption)
                                .foregroundStyle((currentIndex ?? 0) == 0 ? palette.inkMuted : palette.inkSecondary)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .disabled((currentIndex ?? 0) == 0)

                        Button {
                            guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }), idx + 1 < draft.blocks.count else { return }
                            draft.blocks.swapAt(idx, idx + 1)
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.caption)
                                .foregroundStyle((currentIndex ?? draft.blocks.count) + 1 >= draft.blocks.count ? palette.inkMuted : palette.inkSecondary)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .disabled((currentIndex ?? draft.blocks.count) + 1 >= draft.blocks.count)

                        Button(role: .destructive) {
                            draft.blocks.removeAll { $0.id == blockID }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(palette.destructiveInk)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }

                    if block.kind == .metric {
                        HStack {
                            Text("绑定数据")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Picker("绑定数据", selection: Binding<JournalMetricField>(
                                get: {
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return .todayMinutes }
                                    return draft.blocks[idx].field ?? .todayMinutes
                                },
                                set: { newField in
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return }
                                    draft.blocks[idx].field = newField
                                    draft.blocks[idx].title = newField.displayName
                                }
                            )) {
                                ForEach(JournalMetricField.allCases) { field in
                                    Text(field.displayName).tag(field)
                                }
                            }
                            .tint(palette.accent)
                        }
                    } else if block.kind == .text {
                        TextField(
                            "支持 {{todayMinutes}} 等实时变量",
                            text: Binding(
                                get: {
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return "" }
                                    return draft.blocks[idx].text ?? ""
                                },
                                set: {
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return }
                                    draft.blocks[idx].text = $0
                                }
                            )
                        )
                        .font(.caption)
                        .padding(8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        TextField(
                            "自定义标题（可选）",
                            text: Binding(
                                get: {
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return "" }
                                    return draft.blocks[idx].title ?? ""
                                },
                                set: {
                                    guard let idx = draft.blocks.firstIndex(where: { $0.id == blockID }) else { return }
                                    draft.blocks[idx].title = $0.isEmpty ? nil : $0
                                }
                            )
                        )
                        .font(.caption)
                        .padding(8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(12)
                .studyCard(palette, cornerRadius: 14)
            }
        }
    }

    // MARK: - Code Editor (Declarative JSON or Sandboxed HTML/CSS)

    @ViewBuilder
    private var codeEditorSection: some View {
        if draft.engine == .declarative {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("小组件 JSON 定义")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Button("复制 JSON") {
                        UIPasteboard.general.string = jsonCodeBuffer
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                    Button("应用变更") {
                        applyJSONBuffer()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.primaryButtonBg, in: Capsule())
                }

                if let codeError {
                    Text(codeError)
                        .font(.caption2)
                        .foregroundStyle(palette.destructiveInk)
                }

                TextEditor(text: $jsonCodeBuffer)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 240)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 16)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                htmlQuickVariablesBar

                VStack(alignment: .leading, spacing: 6) {
                    Text("HTML 模板（禁用 JS 与外网，支持实时变量）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    TextEditor(text: Binding(
                        get: { draft.htmlTemplate ?? "" },
                        set: { draft.htmlTemplate = $0 }
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 150)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                VStack(alignment: .leading, spacing: 6) {
                    Text("CSS 样式（可用 var(--accent) / var(--ink) 等主题变量）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    TextEditor(text: Binding(
                        get: { draft.cssTemplate ?? "" },
                        set: { draft.cssTemplate = $0 }
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 150)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
        }
    }

    private var htmlQuickVariablesBar: some View {
        let chips: [(String, String)] = [
            ("今日分钟", "{{todayMinutes}}"),
            ("目标%", "{{goalProgress}}"),
            ("连读天数", "{{streakDays}}"),
            ("累计小时", "{{totalHours}}"),
            ("在读书名", "{{recentBookTitle}}"),
            ("最新金句", "{{latestQuote}}"),
            ("进度环SVG", "{{progressRingSVG}}"),
            ("七日柱SVG", "{{weekSparklineSVG}}"),
            ("迷你热力格", "{{miniHeatmapHTML}}")
        ]

        return VStack(alignment: .leading, spacing: 6) {
            Text("点击插入实时变量")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.1) { label, token in
                        Button {
                            draft.htmlTemplate = (draft.htmlTemplate ?? "") + token
                        } label: {
                            Text("\(label) \(token)")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func toggleSupportedSize(_ sz: JournalWidgetSize) {
        if let idx = draft.supportedSizes.firstIndex(of: sz) {
            guard draft.supportedSizes.count > 1 else { return }
            draft.supportedSizes.remove(at: idx)
        } else {
            draft.supportedSizes.append(sz)
            draft.supportedSizes.sort {
                JournalWidgetSize.allCases.firstIndex(of: $0)! < JournalWidgetSize.allCases.firstIndex(of: $1)!
            }
        }
        draft.defaultSize = draft.normalizedSize(draft.defaultSize)
        previewSize = draft.normalizedSize(previewSize)
    }

    private func syncDraftToJSONBuffer() {
        if let data = try? widgetStore.exportWidgetData(draft),
           let str = String(data: data, encoding: .utf8) {
            jsonCodeBuffer = str
            codeError = nil
        }
    }

    private func applyJSONBuffer() {
        guard let data = jsonCodeBuffer.data(using: .utf8) else {
            codeError = "无法编码文本"
            return
        }
        do {
            let originalID = draft.id
            let decoded = try JSONDecoder().decode(JournalWidgetDefinition.self, from: data)
            var sanitized = try JournalWidgetStore.validateAndSanitize(decoded)
            sanitized.id = originalID
            sanitized.isBuiltInTemplate = false
            draft = sanitized
            previewSize = sanitized.normalizedSize(previewSize)
            codeError = nil
        } catch {
            codeError = error.localizedDescription
        }
    }

    private func saveDraft() {
        if activeTab == .code && draft.engine == .declarative {
            applyJSONBuffer()
            if codeError != nil {
                saveError = codeError
                return
            }
        }
        do {
            try widgetStore.saveCustomWidget(draft)
            HTMLWidgetSnapshotEngine.shared.invalidateAll()
            onSaved(draft)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func exportDraft() {
        do {
            let validated = try JournalWidgetStore.validateAndSanitize(draft)
            exportURL = try widgetStore.exportWidgetFile(validated)
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Built-In Board Entry Quick Config Sheet

struct JournalBuiltInConfigSheet: View {
    let entry: JournalBoardEntry
    @Bindable var widgetStore: JournalWidgetStore
    let palette: AppSkinPalette

    @Environment(\.dismiss) private var dismiss

    @State private var selectedSize: JournalWidgetSize
    @State private var customTitle: String

    init(entry: JournalBoardEntry, widgetStore: JournalWidgetStore, palette: AppSkinPalette) {
        self.entry = entry
        self.widgetStore = widgetStore
        self.palette = palette
        self._selectedSize = State(initialValue: entry.size)
        self._customTitle = State(initialValue: entry.customTitle ?? "")
    }

    var body: some View {
        let supported = widgetStore.supportedSizes(for: entry)
        let defaultName = entry.builtinModule?.title ?? "小组件"

        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("小组件尺寸")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        HStack(spacing: 8) {
                            ForEach(supported) { sz in
                                let active = (selectedSize == sz)
                                Button {
                                    selectedSize = sz
                                } label: {
                                    Text(sz.badgeLabel)
                                        .font(.subheadline.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                        .frame(maxWidth: .infinity, minHeight: 42)
                                        .background(
                                            active ? palette.primaryButtonBg : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("自定义卡片标题（留空恢复默认「\(defaultName)」）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        TextField(defaultName, text: $customTitle)
                            .font(.subheadline)
                            .padding(10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("配置小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        widgetStore.setSize(entryID: entry.id, size: selectedSize)
                        widgetStore.updateEntryConfig(id: entry.id, customTitle: customTitle, visibleFields: entry.visibleFields)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
        .presentationDetents([.height(320), .medium])
    }
}

// MARK: - Third-Party Authoring Spec Sheet

struct JournalThirdPartySpecSheet: View {
    let palette: AppSkinPalette
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                ScrollView {
                    Text(JournalWidgetStore.thirdPartyAuthoringSpec)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .studyCard(palette, cornerRadius: 16)
                        .padding(18)
                }
            }
            .navigationTitle("第三方小组件制作规范")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(copied ? "已复制" : "复制规范") {
                        UIPasteboard.general.string = JournalWidgetStore.thirdPartyAuthoringSpec
                        copied = true
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
    }
}
