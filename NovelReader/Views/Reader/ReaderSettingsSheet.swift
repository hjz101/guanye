import SwiftUI
import UniformTypeIdentifiers

/// Bento Liquid Glass half-sheet panel ("Bento 灵动功能块") that keeps ~58% of the live
/// reading canvas visible above, organizing settings into a brightness bar + 2×2 Bento grid
/// with dedicated in-place subpages for typography, paper/theme, page-turn modes, and preferences.
struct ReaderSettingsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(ThemeManager.self) var themeManager
    var bookID: UUID? = nil
    var bookTitle: String = ""
    var showHeaderPreview: Bool = false
    var isAutoPaging: Bool = false
    var onToggleAutoPaging: (() -> Void)? = nil
    var onOpenInBookSearch: (() -> Void)? = nil
    var onOpenFreeMarginEditor: (() -> Void)? = nil
    var canBatchCache: Bool = false
    var isBatchCaching: Bool = false
    var batchCacheCompleted: Int = 0
    var batchCacheTotal: Int = 0
    var onBatchCache: ((Int?) -> Void)? = nil
    var onCancelBatchCache: (() -> Void)? = nil
    var onPurificationRulesChanged: (() -> Void)? = nil
    let onTypographyChanged: () -> Void

    @State var subpage: SettingsSubpage = .main
    @State var fontBackTarget: SettingsSubpage = .main
    @State var fontImportMessage: String?
    @State var screenBrightness: Double = 0.5
    @State var activeWindowScene: UIWindowScene? = nil
    @State var themeEditorPresentation = ThemeEditorPresentation()
    @State var themeSaveError: String?
    @State var showHighlightRules = false
    @State var showContextualTypesetting = false
    @State var showOfflineDownloads = false
    @State var highlightRuleStore = HighlightRuleStore.shared
    @State var contextualTypesettingStore = ContextualTypesettingStore.shared
    @State var eyeCare = EyeCareSettingsStore.shared
    /// Cell being edited in the 3×3 tap grid; nil means the editor is closed.
    @State var editingTapCell: (row: Int, column: Int)? = nil

    enum SettingsSubpage: Equatable {
        case main
        case fonts
        case appearance
        case fineTypography
        case pageTurn
        case ergonomics
        case eyeCare
        case ambientSound

        var title: String {
            switch self {
            case .main: return "阅读设置"
            case .fonts: return "选择阅读字体"
            case .appearance: return "纸色与主题"
            case .fineTypography: return "字体与排版"
            case .pageTurn: return "翻页方式"
            case .ergonomics: return "阅读偏好"
            case .eyeCare: return "护眼模式"
            case .ambientSound: return "伴读白噪音"
            }
        }
    }

    enum SpacingPreset: String, CaseIterable, Identifiable {
        case compact = "紧凑"
        case standard = "标准"
        case loose = "宽松"

        var id: String { rawValue }

        var lineSpacing: Double {
            switch self {
            case .compact: return 6
            case .standard: return 10
            case .loose: return 16
            }
        }

        var paragraphSpacing: Double {
            switch self {
            case .compact: return 8
            case .standard: return 14
            case .loose: return 20
            }
        }

        var horizontalMargin: Double {
            switch self {
            case .compact: return 16
            case .standard: return 22
            case .loose: return 28
            }
        }

        var iconLineGap: CGFloat {
            switch self {
            case .compact: return 2.5
            case .standard: return 4.5
            case .loose: return 6.5
            }
        }
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var activeScreen: UIScreen? {
        WindowSceneResolver.screen(for: activeWindowScene)
    }

    var activeSpacingPreset: SpacingPreset? {
        SpacingPreset.allCases.first { preset in
            Int(settings.lineSpacing) == Int(preset.lineSpacing) &&
            Int(settings.paragraphSpacing) == Int(preset.paragraphSpacing) &&
            abs(settings.leftMargin - preset.horizontalMargin) < 0.5 &&
            abs(settings.rightMargin - preset.horizontalMargin) < 0.5
        }
    }

    var customBgColorBinding: Binding<Color> {
        Binding(
            get: { settings.effectiveBackgroundColor },
            set: { newColor in
                settings.followThemePaperColors = false
                settings.customBackgroundHex = UIColor(newColor).hexString
                settings.theme = .custom
                onTypographyChanged()
            }
        )
    }

    var customTextColorBinding: Binding<Color> {
        Binding(
            get: { settings.effectiveTextColor },
            set: { newColor in
                settings.followThemePaperColors = false
                settings.customTextHex = UIColor(newColor).hexString
                settings.theme = .custom
                onTypographyChanged()
            }
        )
    }

    private var fontFileTypes: [UTType] {
        var types: [UTType] = [.font]
        if let ttf = UTType(filenameExtension: "ttf") { types.append(ttf) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        return types
    }

    var body: some View {
        VStack(spacing: 0) {
            if subpage != .main {
                subpageHeader
                    .zIndex(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if showHeaderPreview {
                compactHeaderPreviewCard
                    .padding(.horizontal, 18)
                    .padding(.top, subpage == .main ? 18 : 2)
                    .padding(.bottom, 6)
            }

            activeSubpageView
                .id(subpage)
                .clipped()
                .transition(.opacity)
        }
        .animation(AppMotion.snappy, value: subpage)
        .animation(AppMotion.snappy, value: eyeCare.isEnabled)
        .animation(AppMotion.snappy, value: eyeCare.eInkEnabled)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
        .onWindowSceneChange { scene in
            activeWindowScene = scene
            if let screen = scene?.screen {
                screenBrightness = Double(screen.brightness)
            }
        }
        .onAppear {
            if let bookID {
                settings.activateBookScope(bookID)
            }
            if let screen = activeScreen {
                screenBrightness = Double(screen.brightness)
            }
        }
        .alert("主题未保存", isPresented: Binding(
            get: { themeSaveError != nil },
            set: { if !$0 { themeSaveError = nil } }
        )) { Button("知道了", role: .cancel) { themeSaveError = nil } } message: {
            Text(themeSaveError ?? "")
        }
        .sheet(item: $themeEditorPresentation.pack, onDismiss: {
            finishThemeEditing()
            onTypographyChanged()
        }) { pack in
            NavigationStack {
                if let session = themeEditorPresentation.session {
                    ThemeEditorView(pack: pack, session: session, initialSection: .paper)
                }
            }
        }
        .sheet(isPresented: $showHighlightRules, onDismiss: {
            onTypographyChanged()
        }) {
            HighlightRulesView(currentBookTitle: bookTitle, isSheet: true)
        }
        .sheet(isPresented: $showContextualTypesetting, onDismiss: {
            onTypographyChanged()
        }) {
            ContextualTypesettingView(isSheet: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showOfflineDownloads) {
            NavigationStack {
                OfflineDownloadCenterView()
            }
        }
        .onChange(of: eyeCare.eInkEnabled) { _, _ in
            onTypographyChanged()
        }
        .onChange(of: eyeCare.eInkHighContrastPaper) { _, _ in
            if eyeCare.isEnabled && eyeCare.eInkEnabled {
                onTypographyChanged()
            }
        }
    }

    // MARK: - Subpage Top Bar

    /// Type-erases each subpage so SwiftUI does not fuse all 7 subpages
    /// into one giant `_ConditionalContent` generic `Body` type on iOS's 1MB main-thread stack.
    private var activeSubpageView: AnyView {
        switch subpage {
        case .main:
            return AnyView(mainPanel)
        case .fonts:
            return AnyView(fontsSubpage)
        case .appearance:
            return AnyView(appearanceSubpage)
        case .fineTypography:
            return AnyView(fineTypographySubpage)
        case .pageTurn:
            return AnyView(pageTurnSubpage)
        case .ergonomics:
            return AnyView(ergonomicsSubpage)
        case .eyeCare:
            return AnyView(EyeCareSettingsView(isEmbeddedInSheet: true))
        case .ambientSound:
            let activePackID = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).id
            return AnyView(AmbientSoundSubpageView(palette: palette, activeThemePackID: activePackID))
        }
    }

    func openThemeEditor(_ pack: ThemePack) {
        themeEditorPresentation.open(pack)
    }

    private func finishThemeEditing() {
        guard let session = themeEditorPresentation.session else { return }
        if themeEditorPresentation.finish(using: themeManager) {
            if themeManager.activePackID == session.draft.id { settings.appSkin = session.draft.baseSkin }
        }
    }

    private var subpageHeader: some View {
        HStack {
            Button {
                subpage = (subpage == .fonts) ? fontBackTarget : .main
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                    Text("返回")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(palette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(subpage.title)
                .font(.bookSerif(size: 16, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            Spacer()

            Button("完成") {
                dismiss()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.inkSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}
