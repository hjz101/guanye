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

    enum StudioDisplayMode: String, CaseIterable, Identifiable {
        case carousel
        case grid
        var id: String { rawValue }
    }

    struct ABComparePair: Identifiable, Equatable {
        let id = UUID()
        let leftID: String
        let rightID: String
    }

    @State private var editorPresentation: ThemeEditorPresentation
    @State var selectedScope: ThemeTargetScope = .global
    @State var displayMode: StudioDisplayMode = .carousel
    @State var searchQuery: String = ""
    @State var showSearchField: Bool = false

    @State var showWallpaperWizard: Bool = false
    @State var abComparePair: ABComparePair?
    @State var stagedImport: ThemeManager.StagedThemeImport?
    @State var centeredPackID: String?
    @State var expandedCardPackID: String?
    @State var previewingPack: ThemePack?
    @State var statusBanner: String?
    @State var exportItem: ShareableURL?
    @State private var pendingExportItem: ShareableURL?
    @State var packPendingExport: ThemePack?
    @State var packPendingDelete: ThemePack?
    @State var storageBytes: Int64 = 0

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

    var body: some View {
        let baseContent = AnyView(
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
                    onOpenABCompare: { openABCompare(withLeft: activeGlobalPack) },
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
        )

        return baseContent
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
            .sheet(item: $abComparePair) { pair in
                ThemeABCompareSheet(
                    initialLeftID: pair.leftID,
                    initialRightID: pair.rightID
                ) { chosen in
                    activatePack(chosen, for: selectedScope)
                    centeredPackID = chosen.id
                }
            }
            .sheet(item: $stagedImport) { staged in
                ThemeImportPreviewSheet(
                    staged: staged,
                    onCommit: { finalName in
                        commitStagedImport(staged, customName: finalName)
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
            .onChange(of: exportItem) { previous, current in
                if let previous, previous.id != current?.id {
                    ThemeArchiveService.cleanupExportedArchive(at: previous.url)
                }
            }
            .alert(
                "删除自定义主题？",
                isPresented: Binding(
                    get: { packPendingDelete != nil },
                    set: { if !$0 { packPendingDelete = nil } }
                ),
                presenting: packPendingDelete
            ) { pack in
                Button("取消", role: .cancel) { packPendingDelete = nil }
                Button("删除", role: .destructive) {
                    if themeManager.deletePack(pack.id) {
                        storageBytes = themeManager.assetStorageBytes()
                        expandedCardPackID = nil
                        centeredPackID = focusedPack.id
                        statusBanner = "已删除主题「\(pack.name)」"
                    } else {
                        statusBanner = themeManager.storageError
                    }
                    packPendingDelete = nil
                }
            } message: { pack in
                Text("主题「\(pack.name)」将被移除，已收录进素材库的壁纸与图标不会受影响。")
            }
    }

    // MARK: - 4 Directory Groups

    private var switcherGroupSection: some View {
        let count = themeManager.allPacks.count
        let summary = themeManager.autoSwitchDayNightPacks
            ? "日/夜独立 · \(count) 套"
            : "\(activeGlobalPack.name) · \(count) 套"

        return ThemeDirectoryGroupCard(palette: palette) {
            NavigationLink {
                ThemeSwitcherGridView(
                    onOpenCanvas: { pack in openEditor(pack) },
                    onCreateFromWallpaper: { showWallpaperWizard = true },
                    onImportFiles: { presentThemeFilePicker() },
                    onExportPack: { pack in exportPack(pack) },
                    onExportPreset: { pack in exportTypographyPreset(pack) },
                    onDeletePack: { pack in packPendingDelete = pack }
                )
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    systemImage: "square.grid.2x2.fill",
                    title: "主题切换",
                    summary: summary,
                    accentSummary: true
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    private var componentsGroupSection: some View {
        let pack = activeGlobalPack
        let iconCount = pack.iconOverrides.count
        let dockLabel = settings.tabBarFourPlusOneEnabled ? "4+1" : "3+1"
        let coverCount = pack.chrome.defaultCoverLightFilenames.count + pack.chrome.defaultCoverDarkFilenames.count

        return VStack(alignment: .leading, spacing: 6) {
            sectionCaption("界面部件")
            ThemeDirectoryGroupCard(palette: palette) {
                NavigationLink {
                    ThemeReaderStyleHubView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        systemImage: "book.pages",
                        title: "阅读界面",
                        summary: "\(pack.readerPaper.texture.displayName) · \(pack.commentStyle.bubbleStyle.displayName)"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeTabAndIconsView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        systemImage: "app.badge.checkmark",
                        title: "Tab 栏与 40 槽图标",
                        summary: iconCount > 0 ? "\(dockLabel) · \(iconCount) 槽" : "\(dockLabel) 底栏"
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeBookshelfAndCoverView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        systemImage: "books.vertical",
                        title: "书架与默认封面",
                        summary: coverCount > 0 ? "\(coverCount) 张封面" : pack.chrome.listDensity.displayName
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                Divider().opacity(0.28).padding(.leading, 56)

                NavigationLink {
                    ThemeVibeBundleView()
                } label: {
                    ThemeDirectoryNavRow(
                        palette: palette,
                        systemImage: "sparkles.tv",
                        title: "启动、加载与白噪音",
                        summary: LaunchAnimationStore.shared.statusBadgeText(forThemePackID: pack.id),
                        accentSummary: LaunchAnimationStore.shared.isEnabled
                    )
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            }
        }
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
                        systemImage: "photo.on.rectangle.angled",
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
                        systemImage: "rectangle.3.group",
                        title: "卡片背景与九宫格",
                        summary: pack.chrome.settingsCard.visualBackgroundMode.displayName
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
                        systemImage: "photo.stack",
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
                        systemImage: "wand.and.stars",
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
                        systemImage: "square.and.arrow.down",
                        title: "导入主题包",
                        summary: ".qtheme / .red / .styles"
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
        expandedCardPackID = nil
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
            if affectsReader, let preset = saved.typographyPreset {
                settings.applyTypographyPreset(preset)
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
    let onOpenABCompare: () -> Void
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
                Button(action: onOpenABCompare) {
                    Label("双主题并排 A/B 对比", systemImage: "square.split.2x1")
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
