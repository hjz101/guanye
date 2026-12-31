import PhotosUI
import SwiftUI

struct ThemeEditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(ThemeManager.self) var themeManager

    private let initialSnapshot: ThemePack
    @State var session: ThemeEditingSession
    @State var canvasMode: CanvasMode
    @State private var previewAppearance: ColorScheme?
    @State var activeModule: EditorDeckModule?
    @State var isDeckExpanded = false
    @State private var isInspectorCollapsed = false
    @FocusState var isCodeEditorFocused: Bool

    @State var globalPhotoItem: PhotosPickerItem?
    @State var globalDarkPhotoItem: PhotosPickerItem?
    @State var readerPhotoItem: PhotosPickerItem?
    @State var readerDarkPhotoItem: PhotosPickerItem?
    @State var settingsCardPhotoItem: PhotosPickerItem?
    @State var defaultCoverLightPhotoItem: PhotosPickerItem?
    @State var defaultCoverDarkPhotoItem: PhotosPickerItem?
    @State var editingIconSlot: ThemeIconSlot?
    @State var assetPickerRequest: AssetPickerRequest?
    @State private var photoError: String?
    @State var feedbackNotice: String?
    @State private var showFullscreenPreview = false
    @State var showFreeMarginCanvasEditor = false
    @State private var showRemixSheet = false
    @State var showNineSliceEditor = false
    @State var showChapterTitleDesigner = false
    @State private var isComparingBefore = false
    @State var didExplicitlyPickBuiltInFont = false

    enum CanvasMode: String, CaseIterable, Identifiable {
        case reader = "正文"
        case bookshelf = "书架"
        case settings = "设置"
        case icons = "图标"
        var id: String { rawValue }

        /// Modules spatially visible on this canvas stage (dual-path selector).
        var scopedModules: [EditorDeckModule] {
            switch self {
            case .reader:
                return [.typography, .chapterTitle, .commentBubble, .godComment, .chapterBar, .paperAndWallpaper, .headerFooter, .dialogueHighlight]
            case .bookshelf:
                return [.colorsAndGlass, .paperAndWallpaper, .settingsCards, .icons]
            case .settings:
                return [.settingsCards, .colorsAndGlass, .paperAndWallpaper]
            case .icons:
                return [.icons, .colorsAndGlass]
            }
        }
    }

    /// Preserved public entry section enum for callers & rendering tests.
    enum EditorSection: String, CaseIterable, Identifiable {
        case chrome = "外观"
        case paper = "阅读"
        case style = "标题·评论"
        var id: String { rawValue }

        var defaultDeckModule: EditorDeckModule {
            switch self {
            case .chrome: return .colorsAndGlass
            case .paper: return .typography
            case .style: return .chapterTitle
            }
        }

        var defaultCanvasMode: CanvasMode {
            switch self {
            case .chrome: return .bookshelf
            case .paper, .style: return .reader
            }
        }
    }

    enum EditorDeckModule: String, CaseIterable, Identifiable {
        case typography = "正文排版"
        case chapterTitle = "章节标题"
        case commentBubble = "段评气泡"
        case godComment = "神评卡片"
        case chapterBar = "本章说栏"
        case paperAndWallpaper = "阅读壁纸"
        case colorsAndGlass = "配色玻璃"
        case settingsCards = "栏目样式"
        case icons = "全局图标"
        case headerFooter = "页眉页脚"
        case dialogueHighlight = "对话高亮"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .typography: return "textformat.size"
            case .chapterTitle: return "text.aligncenter"
            case .commentBubble: return "bubble.left.and.text.bubble.right"
            case .godComment: return "sparkles.rectangle.stack"
            case .chapterBar: return "text.bubble.fill"
            case .paperAndWallpaper: return "photo.on.rectangle.angled"
            case .colorsAndGlass: return "paintpalette"
            case .settingsCards: return "rectangle.stack"
            case .icons: return "app.grid"
            case .headerFooter: return "rectangle.topthird.inset.filled"
            case .dialogueHighlight: return "text.quote"
            }
        }
    }

    struct AssetPickerRequest: Identifiable {
        let id = UUID()
        let kind: ThemeAssetKind
        let title: String
        let selectedFilename: String?
        var preferredCSSScope: ReaderCSSScope? = nil
        let onSelect: (ThemeLibraryAsset) -> Void
    }

    init(
        pack: ThemePack,
        session: ThemeEditingSession,
        initialSection: EditorSection = .paper,
        previewAppearance: ColorScheme? = nil,
        showFullscreenPreview: Bool = false
    ) {
        self.initialSnapshot = session.initial
        _session = State(initialValue: session)
        _activeModule = State(initialValue: initialSection.defaultDeckModule)
        _canvasMode = State(initialValue: initialSection.defaultCanvasMode)
        _previewAppearance = State(initialValue: previewAppearance)
        _showFullscreenPreview = State(initialValue: showFullscreenPreview)
    }

    var currentModule: EditorDeckModule {
        activeModule ?? .typography
    }

    private var effectivePreviewScheme: ColorScheme {
        previewAppearance ?? colorScheme
    }

    var previewIsDark: Bool {
        effectivePreviewScheme == .dark
    }

    var compiledDraftSnapshot: CompiledThemeSnapshot {
        themeManager.compiledSnapshot(for: session.draft)
    }

    var previewPalette: AppSkinPalette {
        compiledDraftSnapshot.appearance(for: effectivePreviewScheme).palette
    }

    var editorChromePalette: AppSkinPalette {
        compiledDraftSnapshot.appearance(for: colorScheme).palette
    }

    /// Live typography used by the real-time reading canvas and the typography deck card.
    var liveTypographyPreset: ThemeTypographyPreset {
        session.draft.typographyPreset ?? settings.currentTypographyPreset()
    }

    func jumpToModule(_ module: EditorDeckModule, preferredCanvas: CanvasMode? = nil) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            activeModule = module
            isInspectorCollapsed = false
            isDeckExpanded = false
            if let preferredCanvas {
                canvasMode = preferredCanvas
            }
        }
    }

    var body: some View {
        // iOS 1 MB stack guard: separates editor canvas + photo observers from outer sheet/fullScreenCover modifiers.
        AnyView(
            AnyView(themeEditorCanvasStage)
                .onChange(of: isCodeEditorFocused) { _, focused in
                    if focused && !isDeckExpanded {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isDeckExpanded = true
                        }
                    }
                }
                .onChange(of: globalPhotoItem) { _, item in
                    importPhoto(item, target: .global)
                }
                .onChange(of: globalDarkPhotoItem) { _, item in
                    importPhoto(item, target: .globalDark)
                }
                .onChange(of: readerPhotoItem) { _, item in
                    importPhoto(item, target: .readerLight)
                }
                .onChange(of: readerDarkPhotoItem) { _, item in
                    importPhoto(item, target: .readerDark)
                }
                .onChange(of: settingsCardPhotoItem) { _, item in
                    importPhoto(item, target: .settingsCard)
                }
                .onChange(of: defaultCoverLightPhotoItem) { _, item in
                    importDefaultCoverPhoto(item, isDark: false)
                }
                .onChange(of: defaultCoverDarkPhotoItem) { _, item in
                    importDefaultCoverPhoto(item, isDark: true)
                }
        )
        .fullScreenCover(isPresented: $showFullscreenPreview) {
            ThemeFullscreenReaderPreview(
                pack: session.draft,
                initialIsDark: previewIsDark
            )
        }
        .fullScreenCover(isPresented: $showFreeMarginCanvasEditor) {
            ThemeFreeMarginFullscreenSheet(
                pack: session.draft,
                isDark: previewIsDark,
                palette: editorChromePalette,
                onCommit: { updated in
                    session.draft.headerFooter = updated
                    showFreeMarginCanvasEditor = false
                    feedbackNotice = updated.layoutMode == .freeCanvas
                        ? "已更新自由页眉页脚（正文 \(updated.freeWidgets.count) 项 · 高度 \(Int(updated.headerHeight))/\(Int(updated.footerHeight))pt）"
                        : "已切回经典六宫格页眉页脚"
                },
                onCancel: {
                    showFreeMarginCanvasEditor = false
                }
            )
        }
        .sheet(isPresented: $showNineSliceEditor) {
            let binding = Binding<CardNineSliceConfig>(
                get: { session.draft.chrome.settingsCard.nineSlice ?? CardNineSliceConfig() },
                set: { newVal in
                    session.draft.chrome.settingsCard.nineSlice = newVal.hasAnyImage || newVal.isEnabled ? newVal : nil
                }
            )
            CardNineSliceEditorSheet(
                config: binding,
                palette: editorChromePalette,
                assetStore: themeManager.assetStore,
                onCreatedAsset: { session.recordCreatedAsset($0) }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showChapterTitleDesigner) {
            let snapshot = compiledDraftSnapshot
            ChapterTitleVisualDesignerSheet(
                themeName: session.draft.name,
                sourcePackID: session.draft.id,
                palette: editorChromePalette,
                previewLightPalette: snapshot.appearance(for: .light).palette,
                previewDarkPalette: snapshot.appearance(for: .dark).palette,
                assetStore: themeManager.assetStore,
                onSavedToLibrary: {
                    themeManager.bumpAssetLibraryRevision()
                },
                onApply: { compiledCSS, splitNumber in
                    session.draft.chapterTitleCSS = compiledCSS
                    session.draft.chapterTitle.splitChapterNumber = splitNumber
                    feedbackNotice = "已将可视化章节标题设计编译为原生 CSS 并应用"
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingIconSlot) { slot in
            IconSlotPickerSheet(
                slot: slot,
                palette: editorChromePalette,
                currentOverride: session.draft.iconOverrides[slot.rawValue],
                assetStore: themeManager.assetStore,
                onCreatedAsset: { session.recordCreatedAsset($0) }
            ) { newOverride in
                guard !session.isClosed else { return }
                if let newOverride {
                    session.draft.iconOverrides[slot.rawValue] = newOverride
                } else {
                    session.draft.iconOverrides.removeValue(forKey: slot.rawValue)
                }
            }
        }
        .sheet(item: $assetPickerRequest) { req in
            ThemeAssetLibraryPickerSheet(
                kind: req.kind,
                palette: editorChromePalette,
                selectedFilename: req.selectedFilename,
                title: req.title,
                preferredCSSScope: req.preferredCSSScope,
                onSelect: req.onSelect
            )
        }
        .sheet(isPresented: $showRemixSheet) {
            ThemeModuleRemixSheet(
                currentPackID: session.draft.id,
                palette: editorChromePalette
            ) { source, modules in
                withAnimation(.easeInOut(duration: 0.2)) {
                    session.remix(from: source, modules: modules, assetStore: themeManager.assetStore)
                }
                feedbackNotice = "已从「\(source.name)」吸取 \(modules.count) 项模块（可随时撤销）"
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var themeEditorCanvasStage: some View {
        GeometryReader { geo in
            let isWide = AdaptiveLayoutMetrics.isWideSplitEligible(width: geo.size.width)
            let compactCanvasHeight: CGFloat = 104
            let splitCanvasHeight = min(max(geo.size.height * 0.44, 220), 360)
            let fullCanvasHeight = max(280, geo.size.height - 134)
            let canvasHeight: CGFloat = isInspectorCollapsed
                ? fullCanvasHeight
                : (isDeckExpanded ? compactCanvasHeight : splitCanvasHeight)
            let stageModules = canvasMode.scopedModules

            VStack(spacing: 0) {
                // Top Stage Bar: 4-Stage Canvas Switcher + Press-and-Hold Compare + Day/Night + Fullscreen
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        ForEach(CanvasMode.allCases) { mode in
                            let selected = (canvasMode == mode)
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                    canvasMode = mode
                                    if !mode.scopedModules.contains(currentModule) {
                                        activeModule = mode.scopedModules.first
                                    }
                                    if isDeckExpanded { isDeckExpanded = false }
                                }
                            } label: {
                                Text(mode.rawValue)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .contentShape(Capsule())
                                    .background(selected ? editorChromePalette.cardSurface : .clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .liquidGlassSurface(editorChromePalette, in: Capsule(), interactive: true)

                    Spacer(minLength: 2)

                    if session.draft != initialSnapshot {
                        HStack(spacing: 3) {
                            Image(systemName: isComparingBefore ? "eye.fill" : "rectangle.lefthalf.inset.filled.arrow.left")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(isComparingBefore ? "原貌中" : "按住对比")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(isComparingBefore ? editorChromePalette.primaryButtonFg : editorChromePalette.inkPrimary)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 34)
                        .background(
                            isComparingBefore ? AnyShapeStyle(editorChromePalette.accent) : AnyShapeStyle(.clear),
                            in: Capsule()
                        )
                        .liquidGlassSurface(editorChromePalette, in: Capsule(), interactive: true)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !isComparingBefore {
                                        withAnimation(.easeInOut(duration: 0.14)) { isComparingBefore = true }
                                    }
                                }
                                .onEnded { _ in
                                    withAnimation(.easeInOut(duration: 0.14)) { isComparingBefore = false }
                                }
                        )
                        .accessibilityLabel("长按对比修改前原貌")
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            previewAppearance = previewIsDark ? .light : .dark
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: previewIsDark ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(previewIsDark ? "夜" : "日")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(editorChromePalette.accent)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 34)
                        .liquidGlassSurface(editorChromePalette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换预览日夜外观")

                    Button {
                        showFullscreenPreview = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .frame(width: 34, height: 34)
                            .liquidGlassSurface(editorChromePalette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("全屏预览当前主题效果")
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 8)

                if isWide {
                    AnyView(
                        wideSplitWorkspace(
                            totalWidth: geo.size.width,
                            stageModules: stageModules
                        )
                    )
                } else {
                    AnyView(
                        compactStackedWorkspace(
                            canvasHeight: canvasHeight,
                            stageModules: stageModules
                        )
                    )
                }
            }
        }
        .studyCanvas(editorChromePalette)
        .navigationTitle(session.draft.name.isEmpty ? "定制主题" : session.draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        session.undo()
                    }
                    feedbackNotice = "已撤销上一步修改"
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .semibold))
                }
                .disabled(!session.canUndo)
                .accessibilityLabel("撤销")

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        session.redo()
                    }
                    feedbackNotice = "已重做修改"
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 13, weight: .semibold))
                }
                .disabled(!session.canRedo)
                .accessibilityLabel("重做")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showRemixSheet = true
                } label: {
                    Image(systemName: "wand.and.rays")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                }
                .accessibilityLabel("从其他主题混搭局部模块")

                if session.draft != initialSnapshot {
                    Button("还原") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            session.restore(using: themeManager)
                        }
                        feedbackNotice = "已还原为本次打开时的主题配置"
                    }
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkSecondary)
                }

                Button("完成") {
                    isCodeEditorFocused = false
                    if commitEdits() { dismiss() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(editorChromePalette.accent)
            }
        }
        .hidesMainDock()
    }

    // MARK: - Responsive Workspaces (iPad Split vs Compact Stacked)

    @ViewBuilder
    private var editorBanners: some View {
        if let error = photoError ?? session.importError ?? themeManager.storageError {
            Text(error)
                .font(.caption2)
                .foregroundStyle(editorChromePalette.destructiveInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }

                if let feedbackNotice {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.accent)
                        Text(feedbackNotice)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.snappy) {
                                self.feedbackNotice = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .studyCard(editorChromePalette, cornerRadius: 10, elevated: true)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
    }

    private func moduleStrip(stageModules: [EditorDeckModule], leadingInset: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(stageModules) { mod in
                        let selected = (currentModule == mod)
                        Button {
                            jumpToModule(mod)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mod.icon)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(mod.rawValue)
                                    .font(.caption2.weight(selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? editorChromePalette.primaryButtonFg : editorChromePalette.inkSecondary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(
                                selected ? editorChromePalette.accent : editorChromePalette.cardElevated,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .ipadHoverHighlight()
                        .id(mod)
                    }
                }
                .padding(.leading, leadingInset)
                .padding(.trailing, 4)
            }
            .onChange(of: activeModule) { _, newMod in
                if let newMod {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newMod, anchor: .center)
                    }
                }
            }
        }
    }

    private func wideSplitWorkspace(totalWidth: CGFloat, stageModules: [EditorDeckModule]) -> some View {
        let previewWidth = min(max(totalWidth * 0.44, 340), 480)
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                activeCanvasPreview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.easeInOut(duration: 0.22), value: effectivePreviewScheme)
                    .animation(.easeInOut(duration: 0.18), value: isComparingBefore)

                editorBanners
            }
            .frame(width: previewWidth)
            .padding(.bottom, 12)

            VStack(spacing: 10) {
                moduleStrip(stageModules: stageModules, leadingInset: 0)

                deckCard(for: currentModule, showExpandToggle: false)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func compactStackedWorkspace(canvasHeight: CGFloat, stageModules: [EditorDeckModule]) -> some View {
        VStack(spacing: 0) {
            activeCanvasPreview
                .frame(height: canvasHeight)
                .padding(.horizontal, 14)
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isDeckExpanded)
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isInspectorCollapsed)
                .animation(.easeInOut(duration: 0.22), value: effectivePreviewScheme)
                .animation(.easeInOut(duration: 0.18), value: isComparingBefore)

            editorBanners
                .padding(.horizontal, 14)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    moduleStrip(stageModules: stageModules, leadingInset: 14)

                    Button {
                        if isCodeEditorFocused { isCodeEditorFocused = false }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            if isInspectorCollapsed {
                                isInspectorCollapsed = false
                                isDeckExpanded = false
                            } else if isDeckExpanded {
                                isDeckExpanded = false
                            } else {
                                isInspectorCollapsed = true
                            }
                        }
                    } label: {
                        Image(systemName: isInspectorCollapsed ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .frame(width: 30, height: 30)
                            .liquidGlassSurface(editorChromePalette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .accessibilityLabel(isInspectorCollapsed ? "展开属性检查器" : "收起属性检查器")
                }
                .padding(.top, 8)

                if !isInspectorCollapsed {
                    deckCard(for: currentModule, showExpandToggle: true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxHeight: isInspectorCollapsed ? nil : .infinity)
        }
    }

    // MARK: - Deck Card Shell

    private func deckCard(for module: EditorDeckModule, showExpandToggle: Bool = true) -> some View {
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: module.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(editorChromePalette.accent)
                Text(module.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                Spacer()
                if session.draft != initialSnapshot {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            resetSingleModule(module)
                        }
                        feedbackNotice = "已还原「\(module.rawValue)」模块（可撤销）"
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkMuted)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("还原\(module.rawValue)模块")
                }
                if showExpandToggle {
                    Button {
                        if isCodeEditorFocused { isCodeEditorFocused = false }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isDeckExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: isDeckExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkMuted)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.24)

            ScrollView {
                VStack(spacing: 12) {
                    deckContent(for: module)
                }
                .padding(14)
            }
            .id(module)
            .transition(.opacity)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(AppMotion.snappy, value: module)
        .frame(maxHeight: .infinity)
        .studyCard(editorChromePalette, cornerRadius: 22)
    }

    private func resetSingleModule(_ module: EditorDeckModule) {
        switch module {
        case .typography: session.resetModule(typography: true)
        case .chapterTitle: session.resetModule(chapterTitle: true)
        case .commentBubble: session.resetModule(commentBubble: true)
        case .godComment: session.resetModule(godComment: true)
        case .chapterBar: session.resetModule(chapterBar: true)
        case .paperAndWallpaper: session.resetModule(paperAndWallpaper: true)
        case .colorsAndGlass: session.resetModule(colorsAndGlass: true)
        case .settingsCards: session.resetModule(settingsCards: true)
        case .icons: session.resetModule(icons: true)
        case .headerFooter: session.resetModule(headerFooter: true)
        case .dialogueHighlight: session.resetModule(dialogueHighlight: true)
        }
    }

    @ViewBuilder
    private var activeCanvasPreview: some View {
        if isComparingBefore {
            ZStack(alignment: .topLeading) {
                ThemePaperSpecimenView(
                    pack: initialSnapshot,
                    colorScheme: effectivePreviewScheme,
                    assetStore: themeManager.assetStore,
                    compact: isDeckExpanded
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(editorChromePalette.accent, lineWidth: 1.5)
                )

                Text("修改前原貌 · 松手返回")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(editorChromePalette.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(editorChromePalette.accent, in: Capsule())
                    .padding(10)
            }
            .environment(\.colorScheme, effectivePreviewScheme)
        } else {
            switch canvasMode {
            case .reader:
                directTapReaderCanvas(compact: isDeckExpanded).environment(\.colorScheme, effectivePreviewScheme)
            case .bookshelf:
                directTapBookshelfCanvas(compact: isDeckExpanded).environment(\.colorScheme, effectivePreviewScheme)
            case .settings:
                directTapSettingsCanvas(compact: isDeckExpanded).environment(\.colorScheme, effectivePreviewScheme)
            case .icons:
                directTapIconsCanvas(compact: isDeckExpanded).environment(\.colorScheme, effectivePreviewScheme)
            }
        }
    }

    @ViewBuilder
    private func deckContent(for module: EditorDeckModule) -> some View {
        switch module {
        case .typography:
            liveTypographyDeckControls
        case .chapterTitle:
            chapterTitleCSSDeckControls
        case .commentBubble:
            commentBubbleCSSDeckControls
        case .godComment:
            godCommentCSSDeckControls
        case .chapterBar:
            chapterBarDeckControls
        case .paperAndWallpaper:
            paperAndWallpaperDeckControls
        case .colorsAndGlass:
            colorsAndGlassDeckControls
        case .settingsCards:
            settingsCardsDeckControls
        case .icons:
            iconSlotControls
        case .headerFooter:
            headerFooterControls
        case .dialogueHighlight:
            dialogueAndTTSCard
        }
    }

    // MARK: - Helpers

    func labeledSlider<Control: View>(
        _ title: String,
        valueText: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(editorChromePalette.inkSecondary)
            }
            control()
        }
    }

    func optionalColorPickerRow(
        title: String,
        hex: Binding<String?>,
        fallbackColor: Color
    ) -> some View {
        let colorBinding = Binding<Color>(
            get: {
                if let h = hex.wrappedValue, let ui = UIColor(hexString: h) {
                    return Color(uiColor: ui)
                }
                return fallbackColor
            },
            set: { newColor in
                hex.wrappedValue = UIColor(newColor).hexString
            }
        )

        return HStack(spacing: 10) {
            ColorPicker(title, selection: colorBinding, supportsOpacity: false)
                .font(.subheadline)
                .foregroundStyle(editorChromePalette.inkPrimary)

            if hex.wrappedValue != nil {
                Button("还原") {
                    hex.wrappedValue = nil
                }
                .font(.caption)
                .foregroundStyle(editorChromePalette.accent)
                .buttonStyle(.plain)
            }
        }
    }

    func applyExtractedColors(from image: UIImage, sourceLabel: String) {
        guard let extracted = ThemeColorExtractor.extractPalette(from: image) else {
            photoError = "无法从\(sourceLabel)中提取有效配色"
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            session.draft.chrome.accentHex = extracted.lightAccentHex
            session.draft.chrome.canvasTintHex = extracted.lightCanvasHex
            session.draft.chrome.darkAccentHex = extracted.darkAccentHex
            session.draft.chrome.darkCanvasTintHex = extracted.darkCanvasHex
            session.draft.readerPaper.lightBackgroundHex = extracted.paperLightBgHex
            session.draft.readerPaper.lightTextHex = extracted.paperLightTextHex
            session.draft.readerPaper.darkBackgroundHex = extracted.paperDarkBgHex
            session.draft.readerPaper.darkTextHex = extracted.paperDarkTextHex
            session.draft.readerPaper.linkPaperColors = true
        }
        feedbackNotice = "已根据\(sourceLabel)自动配齐日/夜界面与正文配色"
    }

    private func importPhoto(_ item: PhotosPickerItem?, target: ThemeEditingSession.PhotoTarget) {
        guard let item else { return }
        photoError = nil
        session.importPhoto(target: target, assetStore: themeManager.assetStore) {
            try await item.loadTransferable(type: Data.self)
        }
    }

    private func importDefaultCoverPhoto(_ item: PhotosPickerItem?, isDark: Bool) {
        guard let item else { return }
        photoError = nil
        Task { @MainActor in
            defer {
                if isDark { defaultCoverDarkPhotoItem = nil } else { defaultCoverLightPhotoItem = nil }
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else { return }
                let saved = try themeManager.assetStore.saveImage(from: data)
                session.recordCreatedAsset(saved)
                if isDark {
                    session.draft.chrome.defaultCoverDarkFilenames.append(saved)
                } else {
                    session.draft.chrome.defaultCoverLightFilenames.append(saved)
                }
                feedbackNotice = isDark ? "已添加深色默认封面" : "已添加浅色默认封面"
            } catch {
                photoError = "默认封面导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func commitEdits() -> Bool {
        guard !session.isClosed else { return true }
        guard session.finish(using: themeManager) else {
            photoError = themeManager.storageError
            return false
        }
        if themeManager.activePackID == session.draft.id {
            settings.appSkin = session.draft.baseSkin
        }
        let activeReaderID = themeManager.effectiveReaderPack(for: settings.baseIsDark ? .dark : .light).id
        let affectsReader = (activeReaderID == session.draft.id)
            || (themeManager.readerPackID == session.draft.id)
            || (themeManager.readerPackID == nil && themeManager.activePackID == session.draft.id)
        if affectsReader, let preset = session.draft.typographyPreset {
            settings.applyTypographyPreset(
                preset,
                includeFont: true,
                clearCustomFontWhenPresetNil: didExplicitlyPickBuiltInFont
            )
        }
        return true
    }

    @ViewBuilder
    func contrastAuditBanner(
        modeLabel: String,
        bgHex: String,
        textHex: String,
        onFix: @escaping (String) -> Void
    ) -> some View {
        if let bg = UIColor(hexString: bgHex), let fg = UIColor(hexString: textHex) {
            let ratio = ThemeContrastAuditor.contrastRatio(foreground: fg, background: bg)
            let isHealthy = ratio >= 4.5
            HStack(spacing: 8) {
                Image(systemName: isHealthy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(isHealthy ? editorChromePalette.inkMuted : editorChromePalette.accent)
                Text(
                    isHealthy
                        ? "\(modeLabel)护眼对比度 \(String(format: "%.1f", ratio)):1（\(ratio >= 7.0 ? "优 AAA" : "良 AA")）"
                        : "\(modeLabel)对比度仅 \(String(format: "%.1f", ratio)):1，长读易疲劳"
                )
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isHealthy ? editorChromePalette.inkMuted : editorChromePalette.accent)

                Spacer(minLength: 4)

                if !isHealthy {
                    Button("一键调优") {
                        onFix(ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: bgHex))
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(editorChromePalette.primaryButtonFg)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(editorChromePalette.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                isHealthy ? editorChromePalette.cardElevated.opacity(0.6) : editorChromePalette.accent.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
        }
    }
}
