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

                // Top Rose-Glaze Porcelain Dual-Screen Specimen Hero
                ThemeStudioPorcelainHeroCard(
                    pack: activeGlobalPack,
                    palette: palette,
                    isDualDayNightEnabled: themeManager.autoSwitchDayNightPacks,
                    hasDedicatedReaderPack: themeManager.readerPackID != nil,
                    onOpenCanvas: { openEditor(activeGlobalPack) },
                    onOpenFullscreenPreview: { previewingPack = activeGlobalPack }
                )

                // Cohesive Porcelain Liquid Glass Bento Body
                AnyView(themeStudioBentoContent)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 28)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .animation(AppMotion.snappy, value: statusBanner)
        .groupedStudyCanvas(palette)
        .navigationTitle("外观与主题")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ThemeStudioToolbar(
                palette: palette,
                hasCustomPacks: !themeManager.customPacks.isEmpty,
                canPublishCurrentPack: !activeGlobalPack.isBuiltIn,
                publishCurrentTitle: activeGlobalPack.remoteSource != nil ? "推送当前主题新版本" : "发布当前主题到广场",
                isCheckingUpdates: isCheckingUpdates,
                onWallpaperWizard: { showWallpaperWizard = true },
                onCreateFromFocused: { createCustomPackFromFocused() },
                onCheckUpdates: { Task { await checkInstalledThemeUpdates() } },
                onPublishCurrentPack: { packPendingPublish = activeGlobalPack },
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

    // MARK: - Porcelain Bento Studio Body

    private var themeStudioBentoContent: some View {
        let updateCount = themeStoreClient.availableUpdates(for: themeManager.customPacks).count
        let storeSummary: String = {
            if updateCount > 0 { return "有 \(updateCount) 套可更新" }
            if !themeStoreClient.activeItems.isEmpty { return "在线 \(themeStoreClient.activeItems.count) 套 · 发布" }
            return themeStoreClient.sources.isEmpty ? "浏览 · 更新 · 发布" : "浏览与更新"
        }()
        let sizeText = storageBytes > 0
            ? ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file)
            : "素材与贴图"

        return ThemeStudioBentoBodyView(
            pack: activeGlobalPack,
            palette: palette,
            totalPackCount: themeManager.allPacks.count,
            storeSummary: storeSummary,
            hasStoreUpdates: updateCount > 0,
            isCheckingUpdates: isCheckingUpdates,
            storageText: sizeText,
            isLiveBridgeRunning: ThemeLiveBridgeCoordinator.shared.isRunning,
            onOpenCanvas: { pack in openEditor(pack) },
            onOpenFullscreenPreview: { previewingPack = activeGlobalPack },
            onCreateFromWallpaper: { showWallpaperWizard = true },
            onImportFiles: { presentThemeFilePicker() },
            onExportPack: { pack in exportPack(pack) },
            onExportPreset: { pack in exportTypographyPreset(pack) },
            onDeletePack: { _ in
                storageBytes = themeManager.assetStorageBytes()
                centeredPackID = focusedPack.id
            },
            onCheckUpdates: { Task { await checkInstalledThemeUpdates() } },
            onPublishCurrentPack: { packPendingPublish = activeGlobalPack }
        )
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
    let canPublishCurrentPack: Bool
    let publishCurrentTitle: String
    let isCheckingUpdates: Bool
    let onWallpaperWizard: () -> Void
    let onCreateFromFocused: () -> Void
    let onCheckUpdates: () -> Void
    let onPublishCurrentPack: () -> Void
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
                Button(action: onCheckUpdates) {
                    Label(isCheckingUpdates ? "正在检查已装主题更新…" : "检查已装主题更新", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isCheckingUpdates)
                if canPublishCurrentPack {
                    Button(action: onPublishCurrentPack) {
                        Label(publishCurrentTitle, systemImage: "icloud.and.arrow.up")
                    }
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
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
            .accessibilityLabel("新建与更多主题操作")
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
