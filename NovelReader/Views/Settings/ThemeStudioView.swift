import SwiftUI
import UIKit
import UniformTypeIdentifiers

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

    @State private var editorPresentation: ThemeEditorPresentation
    @State var selectedScope: ThemeTargetScope = .global
    @State var displayMode: StudioDisplayMode = .carousel
    @State var searchQuery: String = ""
    @State var showSearchField: Bool = false
    struct ABComparePair: Identifiable, Equatable {
        let id = UUID()
        let leftID: String
        let rightID: String
    }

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
            VStack(spacing: 12) {
                // 1. Compact Sub-Header: Scope (Global | Reader) + Appearance Mode Menu
                ThemeStudioSubHeader(
                    palette: palette,
                    selectedScope: selectedScope,
                    readerPackIsPinned: themeManager.readerPackID != nil,
                    showSearchField: showSearchField,
                    displayMode: displayMode,
                    onSelectScope: { scope in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedScope = scope
                            expandedCardPackID = nil
                            centeredPackID = (scope == .global ? activeGlobalPack.id : activeReaderPack.id)
                        }
                    },
                    onFollowGlobal: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            themeManager.selectReaderPack(nil)
                            centeredPackID = activeGlobalPack.id
                            statusBanner = "阅读主题已恢复跟随全局"
                        }
                    },
                    onToggleSearch: {
                        withAnimation(AppMotion.snappy) {
                            showSearchField.toggle()
                            if !showSearchField { searchQuery = "" }
                        }
                    },
                    onToggleDisplayMode: {
                        withAnimation(AppMotion.snappy) {
                            displayMode = (displayMode == .carousel) ? .grid : .carousel
                            expandedCardPackID = nil
                        }
                    }
                )

            if showSearchField {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                    TextField("搜索主题名称或描述…", text: $searchQuery)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .studyCard(palette, cornerRadius: 14)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let statusBanner {
                statusNoticeBanner(statusBanner)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let warning = themeManager.storageError ?? themeManager.storageWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .studyCard(palette, cornerRadius: 14)
                    .padding(.horizontal, 16)
            }

            if orderedCarouselPacks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("未找到匹配「\(searchQuery)」的主题")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayMode == .grid {
                // 2A. 2-Column Grid Overview
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(orderedCarouselPacks) { pack in
                            compactGridThemeCard(for: pack)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: .infinity)
            } else {
                // 2B. Lock-Screen Style Large Theme Card Carousel
                GeometryReader { geo in
                    let cardWidth = min(max(geo.size.width * 0.76, 252), 340)
                    let sideInset = max(16, (geo.size.width - cardWidth) * 0.5)
                    let cardHeight = min(max(geo.size.height - 8, 340), 500)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 16) {
                            ForEach(orderedCarouselPacks) { pack in
                                lockScreenThemeCard(
                                    for: pack,
                                    width: cardWidth,
                                    height: cardHeight
                                )
                                .id(pack.id)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity ? 1.0 : 0.93)
                                        .opacity(phase.isIdentity ? 1.0 : 0.78)
                                }
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, sideInset)
                        .padding(.vertical, 4)
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $centeredPackID)
                    .onChange(of: centeredPackID) { _, newID in
                        if expandedCardPackID != nil && expandedCardPackID != newID {
                            withAnimation(.easeOut(duration: 0.16)) {
                                expandedCardPackID = nil
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)

                // 3. Compact Page Dots + Hint
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(orderedCarouselPacks) { pack in
                            let active = (currentCarouselPack.id == pack.id)
                            Capsule()
                                .fill(active ? palette.accent : palette.inkMuted.opacity(0.32))
                                .frame(width: active ? 18 : 6, height: 6)
                                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: currentCarouselPack.id)
                        }
                    }

                    Text(currentCarouselPack.tagline.isEmpty ? "轻点卡片应用或进入点选编辑" : currentCarouselPack.tagline)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .padding(.horizontal, 24)
                }
            }

            // 4. Bottom Compact System Bar (App Icons · Day/Night Schedule · 3+1/4+1 Dock)
            NavigationLink {
                ThemePreferencesMaintenanceView(storageBytes: $storageBytes)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Text("桌面图标 · 日夜定时 · 底栏模式")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(StudyCardPressStyle())
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .animation(AppMotion.snappy, value: statusBanner)
        .animation(AppMotion.snappy, value: selectedScope)
        .groupedStudyCanvas(palette)
        .navigationTitle("外观与自定义主题")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ThemeStudioToolbar(
                accent: palette.accent,
                hasCustomPacks: !themeManager.customPacks.isEmpty,
                onWallpaperWizard: { showWallpaperWizard = true },
                onCreateFromFocused: { createCustomPackFromFocused() },
                onOpenABCompare: { openABCompare(withLeft: currentCarouselPack) },
                onCopyAIPrompt: {
                    UIPasteboard.general.string = ThemeAIPromptHelper.buildGenerationPrompt()
                    statusBanner = "已复制 AI 主题创作提示词，发送给任意 AI 生成 JSON 后粘贴导入即可"
                },
                onImportFromClipboard: { importFromClipboardCode() },
                onImportFiles: {
                    SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                        handleImport(.success(urls))
                    }
                },
                onExportCollection: { exportAllCustomThemesCollection() }
            )
        }
        .hidesMainDock()
        .onAppear {
            if centeredPackID == nil {
                centeredPackID = focusedPack.id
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

    private var appearanceModeIcon: String {
        switch themeManager.appearanceMode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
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

/// Top sub-header for Theme Studio (scope switcher, search, layout toggle, appearance menu).
/// Split into its own `View` so `ThemeStudioView.Body` stays under the iOS 8 KB stack budget.
struct ThemeStudioSubHeader: View {
    @Environment(ThemeManager.self) private var themeManager

    let palette: AppSkinPalette
    let selectedScope: ThemeStudioView.ThemeTargetScope
    let readerPackIsPinned: Bool
    let showSearchField: Bool
    let displayMode: ThemeStudioView.StudioDisplayMode
    let onSelectScope: (ThemeStudioView.ThemeTargetScope) -> Void
    let onFollowGlobal: () -> Void
    let onToggleSearch: () -> Void
    let onToggleDisplayMode: () -> Void

    private var appearanceModeIcon: String {
        switch themeManager.appearanceMode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                ForEach(ThemeStudioView.ThemeTargetScope.allCases) { scope in
                    let selected = (selectedScope == scope)
                    Button {
                        onSelectScope(scope)
                    } label: {
                        Text(scope.rawValue)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                            .contentShape(Capsule())
                            .background(selected ? palette.cardSurface : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)

            if selectedScope == .reader && readerPackIsPinned {
                Button(action: onFollowGlobal) {
                    Text("跟随全局")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            Button(action: onToggleSearch) {
                Image(systemName: showSearchField ? "xmark" : "magnifyingglass")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(showSearchField ? palette.accent : palette.inkPrimary)
                    .frame(width: 34, height: 34)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索主题")

            Button(action: onToggleDisplayMode) {
                Image(systemName: displayMode == .carousel ? "square.grid.2x2" : "rectangle.stack")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(displayMode == .grid ? palette.accent : palette.inkPrimary)
                    .frame(width: 34, height: 34)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换卡片/网格视图")

            appearanceMenu
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var appearanceMenu: some View {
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
            HStack(spacing: 5) {
                Image(systemName: appearanceModeIcon)
                    .font(.system(size: 12, weight: .semibold))
                Text(themeManager.appearanceMode.shortName)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(palette.inkPrimary)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        }
        .accessibilityLabel("外观模式切换")
    }
}

/// Theme Studio top-bar menu; a standalone `ToolbarContent` so `ThemeStudioView.Body`
/// does not capture the whole menu tree and stays under the iOS 8 KB stack budget.
struct ThemeStudioToolbar: ToolbarContent {
    let accent: Color
    let hasCustomPacks: Bool
    let onWallpaperWizard: () -> Void
    let onCreateFromFocused: () -> Void
    let onOpenABCompare: () -> Void
    let onCopyAIPrompt: () -> Void
    let onImportFromClipboard: () -> Void
    let onImportFiles: () -> Void
    let onExportCollection: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button(action: onWallpaperWizard) {
                    Label("以图生主题向导", systemImage: "wand.and.stars")
                }
                Button(action: onCreateFromFocused) {
                    Label("基于当前主题新建", systemImage: "plus.circle")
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
                    Label("导入主题包 (.qtheme / .red / .qitheme / .qipreset)", systemImage: "square.and.arrow.down")
                }
                if hasCustomPacks {
                    Button(action: onExportCollection) {
                        Label("导出全部自定义主题合集 (.qthemeset)", systemImage: "shippingbox.fill")
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .accessibilityLabel("新建或导入主题")
        }
    }
}
