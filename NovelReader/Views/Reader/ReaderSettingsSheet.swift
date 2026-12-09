import SwiftUI
import UniformTypeIdentifiers

/// Plan A: Compact half-sheet floating panel ("直视真实正文") that sits over the bottom ~44%
/// without dimming the real book page above, offering 1-tap access to 90% of typography controls
/// and clean in-place subpages for fonts, custom colors, fine spacing, and reading ergonomics.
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
    var canBatchCache: Bool = false
    var isBatchCaching: Bool = false
    var batchCacheCompleted: Int = 0
    var batchCacheTotal: Int = 0
    var onBatchCache: ((Int?) -> Void)? = nil
    var onCancelBatchCache: (() -> Void)? = nil
    let onTypographyChanged: () -> Void

    @State var subpage: SettingsSubpage = .main
    @State var fontImportMessage: String?
    @State var screenBrightness: Double = 0.5
    @State var themeEditorPresentation = ThemeEditorPresentation()
    @State var themeSaveError: String?
    @State var showHighlightRules = false
    @State var highlightRuleStore = HighlightRuleStore.shared
    /// Cell being edited in the 3×3 tap grid; nil means the editor is closed.
    @State var editingTapCell: (row: Int, column: Int)? = nil

    enum SettingsSubpage: Equatable {
        case main
        case fonts
        case customColor
        case fineTypography
        case ergonomics

        var title: String {
            switch self {
            case .main: return "阅读排版"
            case .fonts: return "选择阅读字体"
            case .customColor: return "自定义配色"
            case .fineTypography: return "精细排版"
            case .ergonomics: return "手感与段评"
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
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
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
            }

            if showHeaderPreview {
                compactHeaderPreviewCard
                    .padding(.horizontal, 18)
                    .padding(.top, subpage == .main ? 18 : 2)
                    .padding(.bottom, 6)
            }

            Group {
                switch subpage {
                case .main:
                    mainPanel
                case .fonts:
                    fontsSubpage
                case .customColor:
                    customColorSubpage
                case .fineTypography:
                    fineTypographySubpage
                case .ergonomics:
                    ergonomicsSubpage
                }
            }
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.18), value: subpage)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
        .onAppear {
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
    }

    // MARK: - Subpage Top Bar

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
                subpage = .main
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                    Text("返回")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(palette.accent)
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
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }
}
