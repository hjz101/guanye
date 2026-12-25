import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Appearance & Theme Directory Home (Leaflow 4-group skeleton × Scheme D direct-manipulation canvas).
/// Consolidates theme switching, per-component customization, asset library, and launch/ambient vibe
/// under one clean Apple-style directory without cluttering top-level Settings.
struct ThemeStudioView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(ThemeManager.self) var themeManager

    struct ShareableURL: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    enum ThemeTargetScope: String, CaseIterable, Identifiable {
        case global = "全局"
        case reader = "阅读"
        var id: String { rawValue }
    }

    @State private var editorPresentation: ThemeEditorPresentation
    @State var selectedScope: ThemeTargetScope = .global
    @State var searchQuery: String = ""
    @State var showSearchField: Bool = false

    @State var showWallpaperWizard: Bool = false
    @State var stagedImport: ThemeManager.StagedThemeImport?
    @State var centeredPackID: String?
    @State var previewingPack: ThemePack?
    @State var statusBanner: String?
    @State var exportItem: ShareableURL?
    @State private var pendingExportItem: ShareableURL?
    @State var packPendingExport: ThemePack?
    @State var packPendingPublish: ThemePack?
    @State var packPendingDelete: ThemePack?
    @State var isCheckingUpdates: Bool = false
    @State var isBatchUpdating: Bool = false
    @State var storageBytes: Int64 = 0
    @State private var themeStoreClient = ThemeStoreClient.shared

    init(initialExportURL: URL? = nil, editorPresentation: ThemeEditorPresentation = ThemeEditorPresentation()) {
        _exportItem = State(initialValue: initialExportURL.map { ShareableURL(url: $0) })
        _editorPresentation = State(initialValue: editorPresentation)
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var activeGlobalPack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var activeReaderPack: ThemePack {
        themeManager.effectiveReaderPack(for: colorScheme)
    }

    var focusedPack: ThemePack {
        selectedScope == .global ? activeGlobalPack : activeReaderPack
    }

    var orderedCarouselPacks: [ThemePack] {
        let combined = themeManager.customPacks + ThemePack.builtInPacks
        let pinned = combined.filter { themeManager.isPackPinned($0.id) }
        let unpinned = combined.filter { !themeManager.isPackPinned($0.id) }
        let ordered = pinned + unpinned
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return ordered }
        return ordered.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.tagline.localizedCaseInsensitiveContains(q)
        }
    }

    var currentCarouselPack: ThemePack {
        if let centeredPackID, let found = orderedCarouselPacks.first(where: { $0.id == centeredPackID }) {
            return found
        }
        return focusedPack
    }

    private var baseContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let statusBanner {
                    statusNoticeBanner(statusBanner)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let warning = themeManager.storageError ?? themeManager.storageWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .groupedStudyCard(palette)
                }

                ThemeStudioRemoteUpdatesBanner(
                    updates: themeStoreClient.availableUpdates(for: themeManager.customPacks),
                    isBatchUpdating: isBatchUpdating,
                    palette: palette,
                    onBatchUpdate: {
                        Task { await runBatchThemeUpdates() }
                    }
                )

                // Top Dual-Screen Specimen Hero -> Scheme D Direct-Manipulation Canvas
                ThemeDirectoryHeroCard(
                    pack: activeGlobalPack,
                    palette: palette,
                    isDark: colorScheme == .dark,
                    isDualDayNightEnabled: themeManager.autoSwitchDayNightPacks,
                    hasDedicatedReaderPack: themeManager.readerPackID != nil,
                    onOpenCanvas: { openEditor(activeGlobalPack) },
                    onOpenFullscreenPreview: { previewingPack = activeGlobalPack }
                )

                // Group 1: Theme Switcher
                AnyView(switcherGroupSection)

                // Group 2: Interface Components (Leaflow Skeleton)
                AnyView(componentsGroupSection)

                // Group 3: Current Theme Surfaces
                AnyView(surfacesGroupSection)

                // Group 4: Assets & Import/Export
                AnyView(assetsAndImportGroupSection)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .animation(AppMotion.snappy, value: statusBanner)
        .groupedStudyCanvas(palette)
        .navigationTitle("外观与主题")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ThemeStudioToolbar(
                palette: palette,
                hasCustomPacks: !themeManager.customPacks.isEmpty,
                onWallpaperWizard: { showWallpaperWizard = true },
                onCreateFromFocused: { createCustomPackFromFocused() },
                onCopyAIPrompt: {
                    UIPasteboard.general.string = ThemeAIPromptHelper.buildGenerationPrompt()
                    statusBanner = "已复制 AI 主题创作提示词，发送给任意 AI 生成 JSON 后粘贴导入即可"
                },
                onImportFromClipboard: { importFromClipboardCode() },
                onImportFiles: { presentThemeFilePicker() },
                onExportCurrentPack: { exportPack(activeGlobalPack) },
                onExportCollection: { exportAllCustomThemesCollection() }
            )
        }
        .hidesMainDock()
        .onAppear {
            if centeredPackID == nil {
                centeredPackID = activeGlobalPack.id
            }
        }
        .task(id: themeManager.assetLibraryRevision) {
            let store = themeManager.assetStore
            let bytes = await Task.detached(priority: .utility) { store.totalStorageBytes() }.value
            if !Task.isCancelled { storageBytes = bytes }
        }
        .task {
            await themeStoreClient.refreshUpdatesSilentlyIfStale(installedPacks: themeManager.customPacks)
        }
    }

    var body: some View {
        // Stack guard: isolate modal presentation modifiers into child stages so ThemeStudioView.Body stays < 2 KB.
        AnyView(presentationPrimaryStage)
            .confirmationDialog(
                "删除主题「\(packPendingDelete?.name ?? "")」",
                isPresented: Binding(
                    get: { packPendingDelete != nil },
                    set: { if !$0 { packPendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: packPendingDelete
            ) { pack in
                let assetCount = themeManager.associatedAssetsSummary(for: pack).totalCount
                if assetCount > 0 {
                    Button("仅删除主题（保留 \(assetCount) 项素材）") {
                        performDelete(pack, deleteImportedAssets: false, assetCount: assetCount)
                    }
                    Button("删除主题并清理 \(assetCount) 项素材", role: .destructive) {
                        performDelete(pack, deleteImportedAssets: true, assetCount: assetCount)
                    }
                } else {
                    Button("删除主题", role: .destructive) {
                        performDelete(pack, deleteImportedAssets: false, assetCount: 0)
                    }
                }
                Button("取消", role: .cancel) { packPendingDelete = nil }
            } message: { pack in
                let assetCount = themeManager.associatedAssetsSummary(for: pack).totalCount
                if assetCount > 0 {
                    Text("主题「\(pack.name)」关联了 \(assetCount) 项导入素材（壁纸、图标、样式或动效）。可选择是否一并删除；被其他主题引用的素材会自动保留。")
                } else {
                    Text("主题「\(pack.name)」将被永久移除。")
                }
            }
    }

    @ViewBuilder
    private var presentationPrimaryStage: some View {
        AnyView(presentationSecondaryStage)
            .sheet(item: $editorPresentation.pack, onDismiss: {
                finishEditing()
            }) { pack in
                NavigationStack {
                    if let session = editorPresentation.session {
                        ThemeEditorView(
                            pack: pack,
                            session: session,
                            initialSection: selectedScope == .reader ? .paper : .chrome
                        )
                    }
                }
                .presentationDragIndicator(.visible)
            }
            .onChange(of: editorPresentation.pack?.id) { _, id in
                if id == nil { finishEditing() }
            }
            .fullScreenCover(item: $previewingPack) { pack in
                ThemeFullscreenReaderPreview(
                    pack: pack,
                    initialIsDark: colorScheme == .dark
                )
            }
    }

    @ViewBuilder
    private var presentationSecondaryStage: some View {
        AnyView(baseContent)
            .sheet(item: $packPendingExport, onDismiss: {
                if let pending = pendingExportItem {
                    pendingExportItem = nil
                    exportItem = pending
                }
            }) { pack in
                ThemeBundleExportSheet(pack: pack) { bundle in
                    do {
                        pendingExportItem = ShareableURL(url: try themeManager.exportPackArchive(pack, bundle: bundle))
                        packPendingExport = nil
                    } catch {
                        packPendingExport = nil
                        statusBanner = "导出失败：\(error.localizedDescription)"
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showWallpaperWizard) {
                WallpaperThemeWizardSheet { created in
                    activatePack(created, for: selectedScope)
                    centeredPackID = created.id
                    storageBytes = themeManager.assetStorageBytes()
                    statusBanner = "已根据壁纸生成并启用主题「\(created.name)」"
                }
            }
            .sheet(item: $stagedImport) { staged in
                ThemeImportPreviewSheet(
                    staged: staged,
                    onCommit: { options in
                        commitStagedImport(staged, options: options)
                        stagedImport = nil
                    },
                    onCancel: {
                        themeManager.discardStagedImport(staged)
                        stagedImport = nil
                        statusBanner = "已取消导入，未写入本地主题库"
                    }
                )
            }
            .sheet(item: $exportItem) { item in
                ShareActivitySheet(activityItems: [item.url]) {
                    if exportItem?.id == item.id { exportItem = nil }
                }
            }
            .sheet(item: $packPendingPublish) { pack in
                let catalogURL = pack.remoteSource?.catalogBaseURL
                    ?? themeStoreClient.activeSource?.catalogURL
                    ?? ThemeStoreClient.defaultOfficialSource.catalogURL
                ThemeHubPublishSheet(
                    catalogURL: catalogURL,
                    palette: palette,
                    initialPackID: pack.id
                ) { message in
                    statusBanner = message
                }
            }
            .onChange(of: exportItem) { previous, current in
                if let previous, previous.id != current?.id {
                    ThemeArchiveService.cleanupExportedArchive(at: previous.url)
                }
            }
    }

    private func performDelete(_ pack: ThemePack, deleteImportedAssets: Bool, assetCount: Int) {
        if themeManager.deletePack(pack.id, deleteImportedAssets: deleteImportedAssets) {
            storageBytes = themeManager.assetStorageBytes()
            centeredPackID = focusedPack.id
            if deleteImportedAssets && assetCount > 0 {
                statusBanner = "已删除主题「\(pack.name)」并清理 \(assetCount) 项关联素材"
            } else {
                statusBanner = "已删除主题「\(pack.name)」"
            }
        } else {
            statusBanner = themeManager.storageError
        }
        packPendingDelete = nil
    }

    // MARK: - 4 Directory Groups

    private var switcherGroupSection: some View {
        let count = themeManager.allPacks.count
        let summary = themeManager.autoSwitchDayNightPacks
            ? "日/夜独立 · \(count) 套"
            : "\(activeGlobalPack.name) · \(count) 套"
        let updateCount = themeStoreClient.availableUpdates(for: themeManager.customPacks).count
        let storeSummary: String = {
            if updateCount > 0 { return "有 \(updateCount) 套可更新" }
            if !themeStoreClient.activeItems.isEmpty { return "在线 \(themeStoreClient.activeItems.count) 套" }
            return themeStoreClient.sources.isEmpty ? "绑定广场域名" : "浏览与更新"
        }()

        return ThemeDirectoryGroupCard(palette: palette) {
            NavigationLink {
                ThemeSwitcherGridView(
                    onOpenCanvas: { pack in openEditor(pack) },
                    onCreateFromWallpaper: { showWallpaperWizard = true },
                    onImportFiles: { presentThemeFilePicker() },
                    onExportPack: { pack in exportPack(pack) },
                    onExportPreset: { pack in exportTypographyPreset(pack) },
                    onDeletePack: { _ in
                        storageBytes = themeManager.assetStorageBytes()
                        centeredPackID = focusedPack.id
                    }
                )
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    slot: .themeSwitcher,
                    title: "主题切换",
                    summary: summary,
                    accentSummary: true
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 56)

            NavigationLink {
                ThemeOnlineStoreView()
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    slot: .themeImportPack,
                    title: "在线主题广场",
                    summary: storeSummary,
                    accentSummary: updateCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 56)

            Button {
                Task { await checkInstalledThemeUpdates() }
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    slot: .themeImportPack,
                    title: "检查已装主题更新",
                    summary: isCheckingUpdates
                        ? "检查中…"
                        : (updateCount > 0 ? "\(updateCount) 套可升级" : "一键检测"),
                    accentSummary: updateCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            .disabled(isCheckingUpdates || isBatchUpdating)

            if !activeGlobalPack.isBuiltIn {
                Divider().opacity(0.28).padding(.leading, 56)

                Button {
                    packPendingPublish = activeGlobalPack
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeImportPack,
                        title: activeGlobalPack.remoteSource != nil ? "推送当前主题新版本" : "发布当前主题到广场",
                        summary: activeGlobalPack.name,
                        accentSummary: true
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            }
        }
    }

    private func checkInstalledThemeUpdates() async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        let updates = await themeStoreClient.checkAllInstalledUpdatesNow(installedPacks: themeManager.customPacks)
        withAnimation(AppMotion.snappy) {
            if updates.isEmpty {
                statusBanner = "所有已安装的在线主题均已是最新版本"
            } else {
                statusBanner = "发现 \(updates.count) 套在线主题有新版本，点击顶部横幅即可一键更新"
            }
        }
    }

    private func runBatchThemeUpdates() async {
        guard !isBatchUpdating else { return }
        isBatchUpdating = true
        defer { isBatchUpdating = false }
        let outcome = await themeStoreClient.batchUpdateCleanThemes(
            themeManager: themeManager,
            settings: settings
        )
        withAnimation(AppMotion.snappy) {
            statusBanner = outcome.summaryMessage
        }
    }

    private var componentsGroupSection: some View {
        ThemeStudioComponentsGroupSection(
            pack: activeGlobalPack,
            palette: palette,
            tabBarFourPlusOneEnabled: settings.tabBarFourPlusOneEnabled
        )
    }

    private var surfacesGroupSection: some View {
        let pack = activeGlobalPack
        let hasWallpaper = pack.chrome.backgroundImageFilename != nil
            || pack.chrome.darkBackgroundImageFilename != nil
            || !pack.chrome.tabWallpaperOverrides.isEmpty
        let wallpaperSummary: String = {
            if hasWallpaper {
                return pack.chrome.canvasGlowIntensity > 0.01 ? "壁纸 + 光晕" : "已配置壁纸"
            }
            return pack.chrome.canvasGlowIntensity > 0.01
                ? "混色光晕 \(Int(pack.chrome.canvasGlowIntensity * 100))%"
                : "原生清朗"
        }()

        return VStack(alignment: .leading, spacing: 6) {
            sectionCaption("当前主题外观")
            ThemeDirectoryGroupCard(palette: palette) {
                NavigationLink {
                    ThemePageBackgroundView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themePageWallpaper,
                        title: "页面壁纸与混色光晕",
                        summary: wallpaperSummary
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeCardAppearanceView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeCardAppearance,
                        title: "卡片背景与九宫格",
                        summary: pack.chrome.settingsCard.visualBackgroundMode.displayName
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeGlobalFontView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeGlobalFont,
                        title: "全局字体",
                        summary: AppGlobalFontStore.shared.currentDisplayName
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            }
        }
    }

    private var assetsAndImportGroupSection: some View {
        let sizeText = storageBytes > 0
            ? ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file)
            : "素材与贴图"

        return VStack(alignment: .leading, spacing: 6) {
            sectionCaption("素材与导入导出")
            ThemeDirectoryGroupCard(palette: palette) {
                NavigationLink {
                    ThemeAssetLibraryView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeAssetLibrary,
                        title: "主题素材库",
                        summary: sizeText
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                Button {
                    showWallpaperWizard = true
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themePhotoWizard,
                        title: "照片一键生成主题",
                        summary: "自动取色"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                Button {
                    presentThemeFilePicker()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeImportPack,
                        title: "导入主题包",
                        summary: ".qtheme / .red / .styles"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeLiveBridgeView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeLiveBridge,
                        title: "AI 实时主题联调",
                        summary: ThemeLiveBridgeCoordinator.shared.isRunning ? "运行中" : "MCP 热更新"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeAIGuideView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeAIGuide,
                        title: "AI 主题创作指南",
                        summary: "复制 / 存文件"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            }
        }
    }

    private func sectionCaption(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.leading, 6)
    }

    private func presentThemeFilePicker() {
        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
            handleImport(.success(urls))
        }
    }

    func openEditor(_ pack: ThemePack) {
        editorPresentation.open(pack)
    }

    private func finishEditing() {
        let editingID = editorPresentation.session?.draft.id
        if !editorPresentation.finish(using: themeManager) {
            statusBanner = themeManager.storageError
        } else if let editingID,
                  let saved = themeManager.allPacks.first(where: { $0.id == editingID }) {
            if themeManager.activePackID == saved.id {
                settings.appSkin = saved.baseSkin
            }
            let affectsReader = (themeManager.readerPackID == saved.id)
                || (themeManager.readerPackID == nil && themeManager.activePackID == saved.id)
            if affectsReader {
                settings.applyTypographyPresetIfAllowed(saved.typographyPreset, includeFont: false)
            }
        }
        storageBytes = themeManager.assetStorageBytes()
    }
}

struct ShareActivitySheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let onComplete: () -> Void

    @MainActor final class Coordinator {
        let urls: [URL]
        let onComplete: () -> Void
        private var finished = false

        init(urls: [URL], onComplete: @escaping () -> Void) {
            self.urls = urls
            self.onComplete = onComplete
        }

        func finish(updatePresentation: Bool) {
            guard !finished else { return }
            finished = true
            for url in urls { ThemeArchiveService.cleanupExportedArchive(at: url) }
            if updatePresentation { onComplete() }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(urls: activityItems.compactMap { $0 as? URL }, onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in context.coordinator.finish(updatePresentation: true) }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) {
        coordinator.finish(updatePresentation: false)
    }
}

/// Top toolbar for Appearance & Theme directory: appearance mode menu + overflow actions.
struct ThemeStudioToolbar: ToolbarContent {
    @Environment(ThemeManager.self) private var themeManager

    let palette: AppSkinPalette
    let hasCustomPacks: Bool
    let onWallpaperWizard: () -> Void
    let onCreateFromFocused: () -> Void
    let onCopyAIPrompt: () -> Void
    let onImportFromClipboard: () -> Void
    let onImportFiles: () -> Void
    let onExportCurrentPack: () -> Void
    let onExportCollection: () -> Void

    private var appearanceIcon: String {
        switch themeManager.appearanceMode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            themeManager.appearanceMode = mode
                        }
                    } label: {
                        if themeManager.appearanceMode == mode {
                            Label(mode.shortName, systemImage: "checkmark")
                        } else {
                            Text(mode.shortName)
                        }
                    }
                }
            } label: {
                Image(systemName: appearanceIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
            .accessibilityLabel("外观模式切换")

            Menu {
                Button(action: onWallpaperWizard) {
                    Label("照片一键生成主题", systemImage: "wand.and.stars")
                }
                Button(action: onCreateFromFocused) {
                    Label("基于当前主题新建副本", systemImage: "plus.circle")
                }
                Divider()
                Button(action: onCopyAIPrompt) {
                    Label("复制 AI 主题创作提示词", systemImage: "sparkles.rectangle.stack")
                }
                Button(action: onImportFromClipboard) {
                    Label("粘贴主题口令 / AI JSON", systemImage: "doc.on.clipboard")
                }
                Divider()
                Button(action: onImportFiles) {
                    Label("导入主题包 (.qtheme / .red / .styles)", systemImage: "square.and.arrow.down")
                }
                Button(action: onExportCurrentPack) {
                    Label("导出当前主题 (.qtheme)", systemImage: "square.and.arrow.up")
                }
                if hasCustomPacks {
                    Button(action: onExportCollection) {
                        Label("导出全部自定义主题合集 (.qthemeset)", systemImage: "shippingbox.fill")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
            .accessibilityLabel("更多主题操作")
        }
    }
}

/// Extracted directory group view keeping `ThemeStudioView.Body` stack frame well below the 8 KB safety limit.
private struct ThemeStudioComponentsGroupSection: View {
    let pack: ThemePack
    let palette: AppSkinPalette
    let tabBarFourPlusOneEnabled: Bool

    private var autoRuleSummary: String {
        let store = ThemeAutoRuleStore.shared
        let sceneEnabled = SceneAutomationStore.shared.isEnabled
        let activeCount = store.rules.filter(\.isEnabled).count
        if store.isEnabled && activeCount > 0 {
            return "\(activeCount) 条题材/时段规则"
        }
        return sceneEnabled ? "已开启日夜场景" : "按题材/时段切换"
    }

    private var autoRuleHighlighted: Bool {
        (ThemeAutoRuleStore.shared.isEnabled && ThemeAutoRuleStore.shared.rules.contains(where: \.isEnabled))
            || SceneAutomationStore.shared.isEnabled
    }

    var body: some View {
        let iconCount = pack.iconOverrides.count
        let dockLabel = "4+1"
        let coverCount = pack.chrome.defaultCoverLightFilenames.count + pack.chrome.defaultCoverDarkFilenames.count

        VStack(alignment: .leading, spacing: 6) {
            Text("界面部件")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 6)

            ThemeDirectoryGroupCard(palette: palette) {
                NavigationLink {
                    ThemeReaderStyleHubView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeReaderStyle,
                        title: "阅读界面",
                        summary: "\(pack.commentStyle.bubbleStyle.displayName) · \(pack.headerFooter.progressBarStyle.displayName)"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeTabAndIconsView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeTabIcons,
                        title: "Tab 栏与全站图标",
                        summary: iconCount > 0 ? "\(dockLabel) · \(iconCount)/\(ThemeIconSlot.allCases.count) 槽" : "\(dockLabel) · \(ThemeIconSlot.allCases.count) 槽"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeBookshelfAndCoverView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeBookshelfCover,
                        title: "书架与默认封面",
                        summary: coverCount > 0 ? "\(coverCount) 张封面" : pack.chrome.listDensity.displayName
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    BookDetailCustomizeSheet(
                        initialConfig: pack.resolvedBookDetail,
                        palette: palette,
                        embeddedInNavigationStack: false
                    )
                } label: {
                    let bd = pack.resolvedBookDetail
                    let bdSummary = bd.hasHTMLTemplate
                        ? "\(bd.layoutStyle.displayName) · HTML+CSS"
                        : (bd.hasCustomCSS ? "\(bd.layoutStyle.displayName) · CSS" : bd.layoutStyle.displayName)
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeCardAppearance,
                        title: "书籍详情页布局与 CSS",
                        summary: bdSummary,
                        accentSummary: bd.hasCustomCSS || bd.hasHTMLTemplate
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeVibeBundleView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .settingsLaunchAnimation,
                        title: "启动、加载与白噪音",
                        summary: LaunchAnimationStore.shared.statusBadgeText(forThemePackID: pack.id),
                        accentSummary: LaunchAnimationStore.shared.isEnabled
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    SceneAutomationSettingsView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .settingsSceneAutomation,
                        title: "题材与时段自动换肤",
                        summary: autoRuleSummary,
                        accentSummary: autoRuleHighlighted
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeVisualRemixComposerView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        slot: .themeCardAppearance,
                        title: "跨主题自由混搭",
                        summary: "多套主题按模块拼装成新主题"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            }
        }
    }
}

private struct ThemeStudioRemoteUpdatesBanner: View {
    let updates: [ThemeStoreAvailableUpdate]
    let isBatchUpdating: Bool
    let palette: AppSkinPalette
    let onBatchUpdate: () -> Void

    var body: some View {
        if !updates.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("发现 \(updates.count) 套在线主题可更新")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(updates.map { "\($0.localPack.name) v\($0.installedRevision)→v\($0.remoteItem.revision)" }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: onBatchUpdate) {
                    if isBatchUpdating {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(palette.primaryButtonFg)
                            .frame(width: 64, height: 34)
                    } else {
                        Text("一键更新")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                    }
                }
                .background(palette.accent, in: Capsule())
                .buttonStyle(StudyCardPressStyle())
                .disabled(isBatchUpdating)
            }
            .padding(14)
            .groupedStudyCard(palette)
        }
    }
}
