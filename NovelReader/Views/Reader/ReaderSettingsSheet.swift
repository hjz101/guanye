import SwiftUI
import UniformTypeIdentifiers

/// Plan A: Compact half-sheet floating panel ("直视真实正文") that sits over the bottom ~44%
/// without dimming the real book page above, offering 1-tap access to 90% of typography controls
/// and clean in-place subpages for fonts, custom colors, fine spacing, and reading ergonomics.
struct ReaderSettingsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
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

    @State private var subpage: SettingsSubpage = .main
    @State private var fontImportMessage: String?
    @State private var screenBrightness: Double = 0.5
    @State var themeEditorPresentation = ThemeEditorPresentation()
    @State private var themeSaveError: String?
    @State private var showHighlightRules = false
    @State private var highlightRuleStore = HighlightRuleStore.shared
    /// Cell being edited in the 3×3 tap grid; nil means the editor is closed.
    @State private var editingTapCell: (row: Int, column: Int)? = nil

    private enum SettingsSubpage: Equatable {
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

    private enum SpacingPreset: String, CaseIterable, Identifiable {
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

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeScreen: UIScreen? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
    }

    private var activeSpacingPreset: SpacingPreset? {
        SpacingPreset.allCases.first { preset in
            Int(settings.lineSpacing) == Int(preset.lineSpacing) &&
            Int(settings.paragraphSpacing) == Int(preset.paragraphSpacing) &&
            Int(settings.horizontalMargin) == Int(preset.horizontalMargin)
        }
    }

    private var customBgColorBinding: Binding<Color> {
        Binding(
            get: { settings.effectiveBackgroundColor },
            set: { newColor in
                settings.customBackgroundHex = UIColor(newColor).hexString
                settings.theme = .custom
                onTypographyChanged()
            }
        )
    }

    private var customTextColorBinding: Binding<Color> {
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

    private func openThemeEditor(_ pack: ThemePack) {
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

    // MARK: - Row 1~4 Main Compact Panel (Zero Scrolling)

    private var mainPanel: some View {
        VStack(spacing: 11) {
            if !showHeaderPreview {
                // Row 0: Compact Screen Brightness Strip
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                    Slider(
                        value: Binding(
                            get: { screenBrightness },
                            set: { val in
                                screenBrightness = val
                                activeScreen?.brightness = CGFloat(val)
                            }
                        ),
                        in: 0.02...1.0
                    )
                    .tint(palette.accent)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("\(Int(screenBrightness * 100))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 34, alignment: .trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .studyCard(palette, cornerRadius: 14)
            }

            // Row 1: Font Size Stepper + Font Selector Entry
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    Button {
                        if settings.fontSize > 14 {
                            settings.fontSize = max(14, settings.fontSize - 1)
                            onTypographyChanged()
                        }
                    } label: {
                        Text("A-")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.fontSize <= 14 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 56, height: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize <= 14)
                    .accessibilityLabel("减小字号")

                    Spacer(minLength: 4)

                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(Int(settings.fontSize))")
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("pt")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }

                    Spacer(minLength: 4)

                    Button {
                        if settings.fontSize < 32 {
                            settings.fontSize = min(32, settings.fontSize + 1)
                            onTypographyChanged()
                        }
                    } label: {
                        Text("A+")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(settings.fontSize >= 32 ? palette.inkMuted : palette.inkPrimary)
                            .frame(width: 56, height: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(settings.fontSize >= 32)
                    .accessibilityLabel("增大字号")
                }
                .padding(4)
                .studyCard(palette, cornerRadius: 16)

                Button {
                    subpage = .fonts
                } label: {
                    HStack(spacing: 5) {
                        Text(settings.activeFontDisplayName)
                            .font(Font(settings.typographyConfig.resolvedUIFont(size: 15, weight: .medium)))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .studyCard(palette, cornerRadius: 16)
                }
                .buttonStyle(.plain)
            }

            // Row 2: Paper Theme Cards with Live "Aa" Preview + Theme-Linked Option + Custom Color Entry
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    let activePack = themeManager.effectivePack(for: settings.effectiveIsDark ? .dark : .light)
                    if let linkedHex = activePack.readerPaper.resolvedPaperHexPair(isDark: settings.effectiveIsDark),
                       let linkedBg = UIColor(hexString: linkedHex.backgroundHex),
                       let linkedText = UIColor(hexString: linkedHex.textHex) {
                        let isLinkedSelected = settings.isUsingThemeLinkedPaperColors
                        Button {
                            settings.followThemePaperColors = true
                            onTypographyChanged()
                        } label: {
                            VStack(spacing: 2) {
                                Text("Aa")
                                    .font(.bookSerif(size: 15, weight: .bold))
                                    .foregroundStyle(Color(uiColor: linkedText))
                                Text("跟随主题")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(uiColor: linkedText).opacity(0.86))
                            }
                            .frame(width: 62, height: 52)
                            .background(Color(uiColor: linkedBg), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isLinkedSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isLinkedSelected ? 2.2 : 0.9
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(ReaderTheme.presetCases) { theme in
                        let isSelected = (!settings.isUsingThemeLinkedPaperColors && settings.theme == theme)
                        Button {
                            settings.followThemePaperColors = false
                            settings.theme = theme
                            onTypographyChanged()
                        } label: {
                            VStack(spacing: 2) {
                                Text("Aa")
                                    .font(.bookSerif(size: 15, weight: .bold))
                                    .foregroundStyle(theme.textColor)
                                Text(theme.displayName)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(theme.textColor.opacity(0.82))
                            }
                            .frame(width: 58, height: 52)
                            .background(theme.backgroundColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isSelected ? 2.2 : 0.9
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // Custom Color Card
                    let isCustom = (!settings.isUsingThemeLinkedPaperColors && settings.theme == .custom)
                    Button {
                        settings.followThemePaperColors = false
                        subpage = .customColor
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "eyedropper")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isCustom ? settings.effectiveTextColor : palette.accent)
                            Text("自定义")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(isCustom ? settings.effectiveTextColor.opacity(0.85) : palette.inkSecondary)
                        }
                        .frame(width: 58, height: 52)
                        .background(
                            (isCustom ? settings.effectiveBackgroundColor : palette.cardElevated),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isCustom ? palette.accent : palette.cardBorder,
                                    lineWidth: isCustom ? 2.2 : 0.9
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    // Per-Book Theme Binding shortcut (only shown when opened inside a book)
                    if let bookID {
                        let boundName = themeManager.boundThemePackName(for: bookID)
                        Menu {
                            Button {
                                themeManager.bindTheme(nil, for: bookID)
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text("跟随全局主题")
                                    if boundName == nil {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            Divider()
                            ForEach(themeManager.allPacks) { pack in
                                Button {
                                    themeManager.bindTheme(pack.id, for: bookID)
                                    if pack.readerPaper.linkPaperColors {
                                        settings.followThemePaperColors = true
                                    }
                                    if let preset = pack.typographyPreset {
                                        settings.applyTypographyPreset(preset)
                                    }
                                    onTypographyChanged()
                                } label: {
                                    HStack {
                                        Text(pack.name)
                                        if themeManager.boundThemePackID(for: bookID) == pack.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: boundName == nil ? "book.pages" : "sparkles")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(boundName == nil ? palette.inkSecondary : palette.accent)
                                Text(boundName == nil ? "本书主题" : "已绑专属")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(boundName == nil ? palette.inkSecondary : palette.accent)
                            }
                            .frame(width: 62, height: 52)
                            .background(
                                boundName == nil ? palette.cardElevated : palette.accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(boundName == nil ? palette.cardBorder : palette.accent, lineWidth: boundName == nil ? 0.9 : 1.5)
                            )
                        }
                    }

                    // Direct shortcut to Highlight Rules (关键词/人名/对话/正则自动高亮)
                    Button {
                        showHighlightRules = true
                    } label: {
                        let activeCount = highlightRuleStore.enabledRules(forBookTitle: bookTitle).count
                        VStack(spacing: 2) {
                            Image(systemName: "highlighter")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(activeCount > 0 ? palette.accent : palette.inkSecondary)
                            Text(activeCount > 0 ? "高亮(\(activeCount))" : "高亮规则")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(activeCount > 0 ? palette.accent : palette.inkSecondary)
                        }
                        .frame(width: 62, height: 52)
                        .background(
                            activeCount > 0 ? palette.accent.opacity(0.14) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(activeCount > 0 ? palette.accent : palette.cardBorder, lineWidth: activeCount > 0 ? 1.5 : 0.9)
                        )
                    }
                    .buttonStyle(.plain)

                    // Direct shortcut to customize reader wallpaper, chapter title, bubbles & header/footer
                    Button {
                        let current = themeManager.effectivePack(for: settings.effectiveIsDark ? .dark : .light)
                        if current.isBuiltIn {
                            do {
                                let cloned = try themeManager.duplicatePack(current, name: "\(current.name) · 定制")
                                settings.appSkin = cloned.baseSkin
                                openThemeEditor(cloned)
                            } catch { themeSaveError = error.localizedDescription }
                        } else {
                            openThemeEditor(current)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.accent)
                            Text("壁纸/主题")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(width: 62, height: 52)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

            // Row 3: 3 Spacing Presets + Fine Tune
            HStack(spacing: 8) {
                ForEach(SpacingPreset.allCases) { preset in
                    let selected = (activeSpacingPreset == preset)
                    Button {
                        settings.lineSpacing = preset.lineSpacing
                        settings.paragraphSpacing = preset.paragraphSpacing
                        settings.horizontalMargin = preset.horizontalMargin
                        onTypographyChanged()
                    } label: {
                        VStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: preset.iconLineGap) {
                                Capsule().frame(width: 22, height: 1.6)
                                Capsule().frame(width: 22, height: 1.6)
                                Capsule().frame(width: 14, height: 1.6)
                            }
                            .frame(height: 18, alignment: .center)
                            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)

                            Text(preset.rawValue)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            selected ? palette.accent.opacity(0.12) : palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    selected ? palette.accent : palette.cardBorder,
                                    lineWidth: selected ? 1.4 : palette.cardBorderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                let isCustomSpacing = (activeSpacingPreset == nil)
                Button {
                    subpage = .fineTypography
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .frame(height: 18)
                            .foregroundStyle(isCustomSpacing ? palette.accent : palette.inkSecondary)

                        HStack(spacing: 2) {
                            Text("精调")
                                .font(.caption.weight(isCustomSpacing ? .semibold : .regular))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(isCustomSpacing ? palette.accent : palette.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        isCustomSpacing ? palette.accent.opacity(0.12) : palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isCustomSpacing ? palette.accent : palette.cardBorder,
                                lineWidth: isCustomSpacing ? 1.4 : palette.cardBorderWidth
                            )
                    )
                }
                .buttonStyle(.plain)
            }

            // Row 4: Page Turn Mode Carousel (13 modes) + More Ergonomics Bar
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("翻页方式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(settings.pageTurnMode.shortDescription)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 2)

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(PageTurnMode.allCases) { mode in
                                    let selected = (settings.pageTurnMode == mode)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            settings.pageTurnMode = mode
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: mode.systemIcon)
                                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                            Text(mode.displayName)
                                                .font(.caption.weight(selected ? .semibold : .regular))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            selected ? palette.primaryButtonBg : palette.cardSurface,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(
                                                selected ? .clear : palette.cardBorder,
                                                lineWidth: 0.7
                                            )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id(mode)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .onAppear {
                            proxy.scrollTo(settings.pageTurnMode, anchor: .center)
                        }
                        .onChange(of: settings.pageTurnMode) { _, newMode in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(newMode, anchor: .center)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if onOpenInBookSearch != nil || onToggleAutoPaging != nil || canBatchCache {
                    HStack(spacing: 8) {
                        if let onOpenInBookSearch {
                            Button(action: onOpenInBookSearch) {
                                HStack(spacing: 4) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(canBatchCache ? "搜索" : "书内搜索")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .studyCard(palette, cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                        }

                        if let onToggleAutoPaging {
                            Button(action: onToggleAutoPaging) {
                                HStack(spacing: 4) {
                                    Image(systemName: isAutoPaging ? "pause.circle.fill" : "play.circle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isAutoPaging ? palette.accent : palette.inkPrimary)
                                    Text(isAutoPaging ? "停止" : (canBatchCache ? "自动" : "自动翻页"))
                                        .font(.caption.weight(isAutoPaging ? .semibold : .medium))
                                        .foregroundStyle(isAutoPaging ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    isAutoPaging ? palette.accent.opacity(0.12) : palette.cardSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            isAutoPaging ? palette.accent : palette.cardBorder,
                                            lineWidth: isAutoPaging ? 1.4 : palette.cardBorderWidth
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if canBatchCache {
                            if isBatchCaching {
                                Button {
                                    onCancelBatchCache?()
                                } label: {
                                    HStack(spacing: 4) {
                                        ProgressView()
                                            .tint(palette.accent)
                                            .scaleEffect(0.65)
                                        Text("\(batchCacheCompleted)/\(batchCacheTotal)")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        palette.accent.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(palette.accent, lineWidth: 1.4)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("停止离线下载")
                            } else {
                                Menu {
                                    Button("下载后 50 章") { onBatchCache?(50) }
                                    Button("下载后 100 章") { onBatchCache?(100) }
                                    Button("下载全本剩余章节") { onBatchCache?(nil) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("下载")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            subpage = .ergonomics
                        } label: {
                            HStack(spacing: 3) {
                                Text(canBatchCache ? "更多" : "更多设置")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        subpage = .ergonomics
                    } label: {
                        HStack {
                            Text("段评显示 · 音量键 · 亮度手势 · 常亮")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                            Spacer()
                            HStack(spacing: 3) {
                                Text("更多")
                                    .font(.caption.weight(.semibold))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, showHeaderPreview ? 6 : 20)
        .padding(.bottom, 16)
    }

    private var compactHeaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let previewFont = Font(cfg.resolvedUIFont(size: min(cfg.fontSize, 20)))
        let indent = settings.firstLineIndentEnabled ? "　　" : ""

        return VStack(alignment: .leading, spacing: min(settings.paragraphSpacing * 0.45, 10)) {
            Text("\(indent)立秋后的长安城，暮色比往日来得更早些。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.65, 12))
                .foregroundStyle(settings.effectiveTextColor)
            Text("\(indent)檐下烛光轻晃，翻开书页即是另一个世界。")
                .font(previewFont)
                .lineSpacing(min(settings.lineSpacing * 0.65, 12))
                .foregroundStyle(settings.effectiveTextColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, min(settings.horizontalMargin, 24))
        .padding(.vertical, 12)
        .background(settings.effectiveBackgroundColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }

    // MARK: - Subpage 1: Fonts & Custom Import

    private var fontsSubpage: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(ReaderFontFamily.allCases) { font in
                    let isSelected = settings.customFontPostScriptName.isEmpty && settings.fontFamily == font
                    Button {
                        settings.fontFamily = font
                        settings.customFontPostScriptName = ""
                        onTypographyChanged()
                    } label: {
                        HStack {
                            Text("\(font.displayName) · 观页书房")
                                .font(Font(font.uiFont(size: 16)))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            isSelected ? palette.accent.opacity(0.10) : palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isSelected ? palette.accent : palette.cardBorder,
                                    lineWidth: isSelected ? 1.4 : palette.cardBorderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                ForEach(settings.importedFonts) { imported in
                    let isSelected = (settings.customFontPostScriptName == imported.postScriptName)
                    HStack {
                        Button {
                            settings.customFontPostScriptName = imported.postScriptName
                            onTypographyChanged()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(imported.displayName)
                                        .font(Font(UIFont(name: imported.postScriptName, size: 16) ?? .systemFont(ofSize: 16)))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    Text("已导入外部字体")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            CustomFontManager.deleteFont(imported)
                            settings.refreshImportedFonts()
                            onTypographyChanged()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.leading, 10)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除导入字体")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        isSelected ? palette.accent.opacity(0.10) : palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isSelected ? palette.accent : palette.cardBorder,
                                lineWidth: isSelected ? 1.4 : palette.cardBorderWidth
                            )
                    )
                }

                Button {
                    SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                        handleFontImport(.success(urls))
                    }
                } label: {
                    Label("从「文件」导入字体（.ttf / .otf）", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        )
                }
                .buttonStyle(.plain)

                if let fontImportMessage {
                    Text(fontImportMessage)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Subpage 2: Custom Colors

    private var customColorSubpage: some View {
        let curatedSwatches: [(name: String, bg: String, fg: String)] = [
            ("古籍宣纸", "#F5EEDB", "#2C2218"),
            ("青瓷护眼", "#DCE9DD", "#1E3022"),
            ("松烟夜墨", "#171A21", "#D2D7E0"),
            ("暖褐深书房", "#1B1612", "#DED4C5")
        ]

        return ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    ColorPicker("自定义背景色", selection: customBgColorBinding, supportsOpacity: false)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                    Divider().opacity(0.35).padding(.horizontal, 14)

                    ColorPicker("自定义文字色", selection: customTextColorBinding, supportsOpacity: false)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                }
                .studyCard(palette, cornerRadius: 16)

                VStack(alignment: .leading, spacing: 8) {
                    Text("推荐配色组合")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 2)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(curatedSwatches, id: \.name) { swatch in
                            let bgCol = Color(uiColor: UIColor(hexString: swatch.bg) ?? .white)
                            let fgCol = Color(uiColor: UIColor(hexString: swatch.fg) ?? .black)
                            Button {
                                settings.customBackgroundHex = swatch.bg
                                settings.customTextHex = swatch.fg
                                settings.theme = .custom
                                onTypographyChanged()
                            } label: {
                                HStack {
                                    Text("Aa")
                                        .font(.bookSerif(size: 14, weight: .bold))
                                        .foregroundStyle(fgCol)
                                    Text(swatch.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(fgCol.opacity(0.9))
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(bgCol, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Subpage 3: Fine Typography Sliders & Script

    private var fineTypographySubpage: some View {
        @Bindable var settings = settings

        return ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 12) {
                    sliderRow(title: "行距", valueText: "\(Int(settings.lineSpacing)) pt") {
                        Slider(value: $settings.lineSpacing, in: 4...24, step: 1)
                            .tint(palette.accent)
                            .onChange(of: settings.lineSpacing) { _, _ in onTypographyChanged() }
                    }

                    sliderRow(title: "段距", valueText: "\(Int(settings.paragraphSpacing)) pt") {
                        Slider(value: $settings.paragraphSpacing, in: 4...28, step: 2)
                            .tint(palette.accent)
                            .onChange(of: settings.paragraphSpacing) { _, _ in onTypographyChanged() }
                    }

                    sliderRow(title: "左右页边距", valueText: "\(Int(settings.horizontalMargin)) pt") {
                        Slider(value: $settings.horizontalMargin, in: 12...40, step: 2)
                            .tint(palette.accent)
                            .onChange(of: settings.horizontalMargin) { _, _ in onTypographyChanged() }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                VStack(spacing: 12) {
                    Toggle("段首缩进两字符", isOn: $settings.firstLineIndentEnabled)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)
                        .onChange(of: settings.firstLineIndentEnabled) { _, _ in onTypographyChanged() }

                    Divider().opacity(0.35)

                    HStack {
                        Text("对齐方式")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(ReaderTextAlignment.allCases) { align in
                                let selected = (settings.textAlignment == align)
                                Button {
                                    settings.textAlignment = align
                                    onTypographyChanged()
                                } label: {
                                    Text(align.displayName)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Text("繁简转换")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(ChineseScriptMode.allCases) { mode in
                                let selected = (settings.chineseScriptMode == mode)
                                Button {
                                    settings.chineseScriptMode = mode
                                    onTypographyChanged()
                                } label: {
                                    Text(mode.displayName)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Subpage 4: Reading Ergonomics & Comments Toggle

    /// 3×3 grid editor: tap a cell to cycle its action; a long-press reveals the full action menu.
    private var tapZoneEditor: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 10) {
            Text("自定义九宫格点击热区")
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)

            // Presets
            HStack(spacing: 6) {
                ForEach(TapZonePreset.allCases) { preset in
                    Button {
                        settings.applyTapZonePreset(preset)
                    } label: {
                        Text(preset.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Grid: 3 columns × 3 rows. Body-sized cells are comfortable to hit.
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { column in
                            let action = settings.tapZones[row, column]
                            Button {
                                // Cycle forward through the actions; the menu guard prevents ending
                                // in a state where no cell opens the HUD.
                                let all = TapZoneAction.allCases
                                let next = all[(all.firstIndex(of: action)! + 1) % all.count]
                                var grid = settings.tapZones
                                grid[row, column] = next
                                settings.tapZones = grid
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: 15, weight: .semibold))
                                    Text(action.label)
                                        .font(.system(size: 9))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .foregroundStyle(action == .none ? palette.inkMuted : palette.inkPrimary)
                                .background(
                                    action == .toggleHUD
                                        ? palette.accent.opacity(0.16)
                                        : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(action == .toggleHUD ? palette.accent : palette.cardBorder, lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            .onLongPressGesture {
                                editingTapCell = (row, column)
                            }
                        }
                    }
                }
            }

            Text("点格子循环切换动作，长按格子打开完整菜单。菜单格（高亮）至少保留一个，防止唤不出设置。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
        .confirmationDialog("选择此格动作", isPresented: Binding(
            get: { editingTapCell != nil },
            set: { if !$0 { editingTapCell = nil } }
        )) {
            ForEach(TapZoneAction.allCases, id: \.self) { action in
                Button(action.label) {
                    if let cell = editingTapCell {
                        var grid = settings.tapZones
                        grid[cell.row, cell.column] = action
                        settings.tapZones = grid
                    }
                    editingTapCell = nil
                }
            }
            Button("取消", role: .cancel) { editingTapCell = nil }
        }
    }

    private var ergonomicsSubpage: some View {
        @Bindable var settings = settings

        return ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    Toggle("页脚显示实时时间与电量", isOn: $settings.showFooterTimeAndBattery)
                        .onChange(of: settings.showFooterTimeAndBattery) { _, _ in onTypographyChanged() }
                    Divider().opacity(0.35)
                    Toggle("阅读时隐藏顶部状态栏", isOn: $settings.hideStatusBarWhileReading)
                    Divider().opacity(0.35)
                    Toggle("显示正文段评与神评", isOn: $settings.showInlineComments)
                        .onChange(of: settings.showInlineComments) { _, _ in onTypographyChanged() }
                    Divider().opacity(0.35)
                    Toggle("音量键单手翻页（听书时暂停）", isOn: $settings.volumeKeyPagingEnabled)
                    Divider().opacity(0.35)
                    Toggle("左边缘上下滑调节亮度", isOn: $settings.brightnessGestureEnabled)
                    Divider().opacity(0.35)
                    Toggle("阅读时保持屏幕常亮", isOn: $settings.keepScreenAwake)
                }
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
                .padding(14)
                .studyCard(palette, cornerRadius: 16)

                    tapZoneEditor
                VStack(spacing: 6) {
                    sliderRow(title: "自动翻页间隔", valueText: "\(Int(settings.autoPageIntervalSeconds)) 秒/页") {
                        Slider(value: $settings.autoPageIntervalSeconds, in: 3...20, step: 1)
                            .tint(palette.accent)
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func sliderRow<Control: View>(
        title: String,
        valueText: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }
            control()
        }
    }

    private func handleFontImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            fontImportMessage = "导入失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try CustomFontManager.importFont(from: url)
                settings.refreshImportedFonts()
                settings.customFontPostScriptName = imported.postScriptName
                onTypographyChanged()
                fontImportMessage = "已导入并启用字体「\(imported.displayName)」"
            } catch {
                fontImportMessage = error.localizedDescription
            }
        }
    }
}
