import PhotosUI
import SwiftUI

struct ThemeEditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    private let initialSnapshot: ThemePack
    @State private var session: ThemeEditingSession
    @State private var previewMode: PreviewMode = .reader
    @State private var previewAppearance: ColorScheme?
    @State private var activeSection: EditorSection
    @State private var globalPhotoItem: PhotosPickerItem?
    @State private var readerPhotoItem: PhotosPickerItem?
    @State private var readerDarkPhotoItem: PhotosPickerItem?
    @State private var editingIconSlot: ThemeIconSlot?
    @State private var photoError: String?
    @State private var feedbackNotice: String?
    @State private var showFullscreenPreview = false
    @State private var isPreviewExpanded = true

    private enum PreviewMode: String, CaseIterable, Identifiable {
        case reader = "阅读正文预览"
        case chrome = "书房界面预览"
        var id: String { rawValue }
    }

    enum EditorSection: String, CaseIterable, Identifiable {
        case chrome = "全局"
        case paper = "纸张"
        case title = "标题"
        case comments = "段评"
        case margins = "页眉"
        case icons = "图标"
        var id: String { rawValue }
    }

    init(
        pack: ThemePack, session: ThemeEditingSession, initialSection: EditorSection = .chrome,
        previewAppearance: ColorScheme? = nil, showFullscreenPreview: Bool = false
    ) {
        self.initialSnapshot = pack
        _session = State(initialValue: session)
        _activeSection = State(initialValue: initialSection)
        _previewAppearance = State(initialValue: previewAppearance)
        _showFullscreenPreview = State(initialValue: showFullscreenPreview)
    }

    private var effectivePreviewScheme: ColorScheme {
        previewAppearance ?? colorScheme
    }

    private var previewIsDark: Bool {
        effectivePreviewScheme == .dark
    }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: session.draft, colorScheme: effectivePreviewScheme)
    }

    private var editorChromePalette: AppSkinPalette {
        AppSkinPalette.palette(for: session.draft, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sticky Live Dual Preview Header
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Picker("预览模式", selection: $previewMode) {
                        ForEach(PreviewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Instant Light / Dark Preview Toggle
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            previewAppearance = previewIsDark ? .light : .dark
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: previewIsDark ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(previewIsDark ? "夜" : "日")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(editorChromePalette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(editorChromePalette.cardSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换预览日夜外观")

                    // Fullscreen Real Reader Page Preview trigger
                    Button {
                        showFullscreenPreview = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .frame(width: 30, height: 30)
                            .background(editorChromePalette.cardSurface, in: Circle())
                            .overlay(Circle().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("全屏预览当前主题效果")

                    // Collapse / Expand Preview Card to reclaim editing space
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isPreviewExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: isPreviewExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .frame(width: 30, height: 30)
                            .background(editorChromePalette.cardSurface, in: Circle())
                            .overlay(Circle().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPreviewExpanded ? "收起预览区域" : "展开预览区域")
                }

                if isPreviewExpanded {
                    Group {
                        if previewMode == .reader {
                            liveReaderPreviewCard
                                .environment(\.colorScheme, effectivePreviewScheme)
                        } else {
                            liveChromePreviewCard
                                .environment(\.colorScheme, effectivePreviewScheme)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // 6-Tab Section Bar
                HStack(spacing: 4) {
                    ForEach(EditorSection.allCases) { sec in
                        let selected = (activeSection == sec)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                activeSection = sec
                            }
                        } label: {
                            Text(sec.rawValue)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? editorChromePalette.cardSurface : .clear,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.cardBorder : .clear, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3.5)
                .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            Divider().opacity(0.22)

            // Active Editor Controls
            ScrollView {
                VStack(spacing: 14) {
                    if let error = photoError ?? session.importError ?? themeManager.storageError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(editorChromePalette.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let feedbackNotice {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption)
                                .foregroundStyle(editorChromePalette.accent)
                            Text(feedbackNotice)
                                .font(.caption)
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Spacer()
                            Button {
                                self.feedbackNotice = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(editorChromePalette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .studyCard(editorChromePalette, cornerRadius: 12, elevated: true)
                    }

                    switch activeSection {
                    case .chrome:
                        chromeControls
                    case .paper:
                        paperControls
                    case .title:
                        chapterTitleControls
                    case .comments:
                        commentStyleControls
                    case .margins:
                        headerFooterControls
                    case .icons:
                        iconSlotControls
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .studyCanvas(editorChromePalette)
        .navigationTitle(session.draft.name.isEmpty ? "定制主题" : session.draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { if commitEdits() { dismiss() } }
                    .foregroundStyle(editorChromePalette.accent)
            }
            if session.draft != initialSnapshot {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("还原") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            session.restore(using: themeManager)
                        }
                        feedbackNotice = "已还原为本次打开时的主题配置"
                    }
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.accent)
                }
            }
        }
        .hidesMainDock()
        .onChange(of: globalPhotoItem) { _, item in
            importPhoto(item, target: .global)
        }
        .onChange(of: readerPhotoItem) { _, item in
            importPhoto(item, target: .readerLight)
        }
        .onChange(of: readerDarkPhotoItem) { _, item in
            importPhoto(item, target: .readerDark)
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
        .fullScreenCover(isPresented: $showFullscreenPreview) {
            ThemeFullscreenReaderPreview(
                pack: session.draft,
                initialIsDark: previewIsDark
            )
        }
    }

    // MARK: - Live Previews

    private var liveReaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let titleStyle = session.draft.chapterTitle
        let cStyle = session.draft.commentStyle
        let paperBgColor: Color = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.backgroundHex) {
                return Color(uiColor: ui)
            }
            return previewIsDark ? ReaderTheme.dark.backgroundColor : ReaderTheme.paper.backgroundColor
        }()
        let paperTextColor: Color = {
            if let linked = session.draft.readerPaper.resolvedPaperHexPair(isDark: previewIsDark),
               let ui = UIColor(hexString: linked.textHex) {
                return Color(uiColor: ui)
            }
            return previewIsDark ? ReaderTheme.dark.textColor : ReaderTheme.paper.textColor
        }()
        let defaultAccent = previewPalette.accent
        let titleColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? paperTextColor
        let dialogueColor = session.draft.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let bubbleAlpha = min(max(cStyle.bubbleOpacity, 0.35), 1.0)
        let bubbleText = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent)
            .opacity(bubbleAlpha)
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.14))
            .opacity(bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.55))
            .opacity(bubbleAlpha)
        let radius = CGFloat(min(max(cStyle.bubbleCornerRadius, 3), 12))
        let resolvedBgFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
        let titleWeight: UIFont.Weight = titleStyle.isBold ? .semibold : .regular
        let titleFontSize = min(22, 14 + CGFloat(titleStyle.sizeDelta))
        let titleUIFont = titleStyle.fontFamily?.uiFont(size: titleFontSize, weight: titleWeight)
            ?? cfg.resolvedUIFont(size: titleFontSize, weight: titleWeight)
        let splitHeading = titleStyle.splitChapterNumber
            ? ChapterTitleThemeConfig.splitHeading("第一章 朱雀街的灯笼")
            : (kicker: nil as String?, mainTitle: "第一章 朱雀街的灯笼")
        let hf = session.draft.headerFooter
        let marginTextColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let bubbleLabel = cStyle.bubbleShowIcon ? "✦28" : "28"
        let bubbleFontSize = max(9.5, 14.5 * CGFloat(min(max(cStyle.bubbleFontScale, 0.58), 0.92)))

        let previewBody: AttributedString = {
            let raw = (titleStyle.dropCapEnabled ? "" : "　　") + "立秋后的长安城，“灯笼亮了。”暮色更早些。"
            var attr = AttributedString(raw)
            if let dialogueColor {
                for r in TextPaginator.dialogueRanges(in: raw) {
                    if let s = AttributedString.Index(r.lowerBound, within: attr),
                       let e = AttributedString.Index(r.upperBound, within: attr) {
                        attr[s..<e].foregroundColor = dialogueColor
                    }
                }
            }
            if titleStyle.dropCapEnabled, let second = raw.index(raw.startIndex, offsetBy: 1, limitedBy: raw.endIndex),
               let s = AttributedString.Index(raw.startIndex, within: attr),
               let e = AttributedString.Index(second, within: attr) {
                attr[s..<e].font = Font(titleStyle.fontFamily?.uiFont(size: 21, weight: .bold) ?? cfg.resolvedUIFont(size: 21, weight: .bold))
                attr[s..<e].foregroundColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
            }
            return attr
        }()

        return ZStack {
            paperBgColor
            if let img = themeManager.assetStore.blurredImage(named: resolvedBgFilename, radius: session.draft.readerPaper.backgroundBlur) {
                GeometryReader { geo in
                    if session.draft.readerPaper.backgroundTileMode {
                        Image(uiImage: img)
                            .resizable(resizingMode: .tile)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
                paperBgColor.opacity(min(max(session.draft.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
            }
            if session.draft.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: session.draft.readerPaper.texture,
                    intensity: session.draft.readerPaper.textureIntensity,
                    isDark: previewIsDark
                )
            }
            if session.draft.readerPaper.backdropArtwork != .none {
                ReaderBackdropArtworkView(
                    artwork: session.draft.readerPaper.backdropArtwork,
                    accentColor: defaultAccent,
                    inkColor: paperTextColor,
                    isDark: previewIsDark
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                // Live Header Margin Preview
                if hf.headerLeft != .none || hf.headerCenter != .none || hf.headerRight != .none {
                    VStack(spacing: 3) {
                        HStack {
                            Text(previewMarginText(for: hf.headerLeft))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(previewMarginText(for: hf.headerCenter))
                                .frame(maxWidth: .infinity, alignment: .center)
                            Text(previewMarginText(for: hf.headerRight))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.system(size: min(11, CGFloat(hf.fontSize) * 0.85), design: .monospaced))
                        .foregroundStyle(marginTextColor)
                        .lineLimit(1)

                        if hf.showHeaderDivider {
                            Rectangle().fill(marginTextColor.opacity(0.32)).frame(height: 0.6)
                        }
                    }
                }

                // Title preview
                VStack(alignment: titleStyle.alignment == .center ? .center : .leading, spacing: 4) {
                    if let kicker = splitHeading.kicker {
                        Text(kicker)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(titleColor.opacity(0.66))
                    }
                    HStack(spacing: 5) {
                        if titleStyle.decoration == .cinnabarStamp {
                            RoundedRectangle(cornerRadius: 2).fill(defaultAccent).frame(width: 3.5, height: 17)
                        }
                        Text(splitHeading.mainTitle)
                            .font(Font(titleUIFont))
                            .foregroundStyle(titleColor)
                    }
                    if titleStyle.decoration == .thinLine {
                        Rectangle().fill(defaultAccent.opacity(0.55)).frame(width: 90, height: 1.2)
                    } else if titleStyle.decoration == .doubleBookLine {
                        VStack(spacing: 2.5) {
                            Rectangle().fill(defaultAccent.opacity(0.55)).frame(height: 1.1)
                            Rectangle().fill(defaultAccent.opacity(0.28)).frame(height: 0.6)
                        }
                    } else if titleStyle.decoration == .diamondOrnament {
                        HStack(spacing: 6) {
                            Rectangle().fill(defaultAccent.opacity(0.45)).frame(width: 34, height: 0.8)
                            Rectangle().fill(defaultAccent.opacity(0.8)).frame(width: 4.5, height: 4.5).rotationEffect(.degrees(45))
                            Rectangle().fill(defaultAccent.opacity(0.45)).frame(width: 34, height: 0.8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: titleStyle.alignment == .center ? .center : .leading)
                .padding(.horizontal, titleStyle.decoration == .bannerTint ? 8 : 0)
                .padding(.vertical, titleStyle.decoration == .bannerTint ? 5 : 0)
                .background(
                    titleStyle.decoration == .bannerTint ? defaultAccent.opacity(previewIsDark ? 0.18 : 0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

                // Prose + live comment bubble
                HStack(alignment: .bottom, spacing: 6) {
                    Text(previewBody)
                        .font(Font(cfg.resolvedUIFont(size: 14, weight: .regular)))
                        .foregroundStyle(paperTextColor)
                        .lineLimit(2)

                    Group {
                        switch cStyle.bubbleStyle {
                        case .brackets:
                            Text("〔\(bubbleLabel)〕")
                                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                        case .capsule:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(bubbleFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(bubbleBorder, lineWidth: 0.8))
                        case .stamp:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .bold, design: .monospaced))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(bubbleFill.opacity(0.4), in: RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous).strokeBorder(bubbleBorder, lineWidth: 1.1))
                        case .minimal:
                            Text(bubbleLabel)
                                .font(.system(size: bubbleFontSize, weight: .medium, design: .monospaced))
                                .foregroundStyle(bubbleText)
                        }
                    }
                }

                // Live god comment card
                HStack(spacing: 6) {
                    if cStyle.godCommentStyle == .accentBar {
                        RoundedRectangle(cornerRadius: 1.5).fill(bubbleText).frame(width: 2.5, height: 18)
                    }
                    Text("神评")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(bubbleText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(bubbleText.opacity(0.12), in: Capsule())
                    Text("长安夜雨配半枚铜鱼符，氛围感直接拉满！")
                        .font(.caption2)
                        .foregroundStyle(paperTextColor.opacity(0.75))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, cStyle.godCommentStyle == .accentBar ? 4 : 8)
                .padding(.vertical, cStyle.godCommentStyle == .accentBar ? 2 : 6)
                .background {
                    switch cStyle.godCommentStyle {
                    case .accentBar:
                        Color.clear
                    case .tintedCard:
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bubbleText.opacity(0.09))
                    case .classicBox:
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(bubbleText.opacity(0.04))
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(bubbleText.opacity(0.32), lineWidth: 0.8))
                    }
                }
                // Live Footer Margin Preview
                if hf.footerLeft != .none || hf.footerCenter != .none || hf.footerRight != .none {
                    HStack {
                        Text(previewMarginText(for: hf.footerLeft))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(previewMarginText(for: hf.footerCenter))
                            .frame(maxWidth: .infinity, alignment: .center)
                        Text(previewMarginText(for: hf.footerRight))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: min(10.5, CGFloat(hf.fontSize) * 0.85), design: .monospaced))
                    .foregroundStyle(marginTextColor)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(previewPalette.cardBorder, lineWidth: 0.9)
        )
    }

    private var liveChromePreviewCard: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: previewPalette)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(session.draft.name.isEmpty ? "我的书房" : session.draft.name)
                        .font(.bookSerif(size: 18, weight: .bold))
                        .foregroundStyle(previewPalette.inkPrimary)
                    Spacer()
                    StudyBadge(text: "强调色预览", palette: previewPalette)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("卡片圆角 \(themeSafeInt(session.draft.chrome.cardCornerRadius))pt")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(previewPalette.inkPrimary)
                        Text("不透明度 \(themeSafeInt(session.draft.chrome.cardOpacity * 100))% · 图标 \(session.draft.iconOverrides.count) 处定制")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(previewPalette.inkMuted)
                    }
                    Spacer()
                    HStack(spacing: 12) {
                        ThemeSlotIconView(slot: .tabBookshelf, size: 15, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .tabDiscover, size: 15, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .readerComments, size: 15, explicitPack: session.draft)
                        ThemeSlotIconView(slot: .tabSettings, size: 15, explicitPack: session.draft)
                    }
                    .foregroundStyle(previewPalette.accent)
                }
                .padding(12)
                .studyCard(previewPalette)
            }
            .padding(14)
        }
        .frame(height: 148)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(previewPalette.cardBorder, lineWidth: 0.9)
        )
    }

    // MARK: - Section 1: Global Chrome & Background

    private var chromeControls: some View {
        let lightBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .light)
        let darkBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .dark)
        let globalPhotoTitle = session.draft.chrome.backgroundImageFilename == nil ? "从相册选择全局背景图" : "更换全局背景图"
        let pickerPalette = editorChromePalette

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("基础信息与基底皮肤")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                TextField("主题名称", text: $session.draft.name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("主题简介（可选）", text: $session.draft.tagline)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("基底风格", selection: $session.draft.baseSkin) {
                    ForEach(AppSkinKind.allCases) { skin in
                        Text(skin.displayName).tag(skin)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Curated Study Color Palettes
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("书房精选色板（一键配齐日/夜）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CuratedThemePalette.presets) { preset in
                            let isMatched = (session.draft.chrome.accentHex == preset.lightAccentHex && session.draft.chrome.canvasTintHex == preset.lightCanvasHex)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    preset.apply(to: &session.draft, includeReaderPaper: true)
                                    session.draft.readerPaper.linkPaperColors = true
                                }
                                feedbackNotice = "已套用「\(preset.name)」日/夜双态配色及联动纸色"
                            } label: {
                                VStack(spacing: 5) {
                                    HStack(spacing: 0) {
                                        Color(uiColor: UIColor(hexString: preset.lightAccentHex) ?? UIColor(editorChromePalette.accent))
                                        Color(uiColor: UIColor(hexString: preset.lightCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                        Color(uiColor: UIColor(hexString: preset.darkCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                    }
                                    .frame(width: 54, height: 22)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.6))

                                    Text(preset.name)
                                        .font(.system(size: 10.5, weight: isMatched ? .semibold : .regular))
                                        .foregroundStyle(isMatched ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(
                                    isMatched ? editorChromePalette.accent.opacity(0.10) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isMatched ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Dual-mode Light & Dark Colors
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("浅色模式配色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }
                optionalColorPickerRow(
                    title: "浅色强调色",
                    hex: $session.draft.chrome.accentHex,
                    fallbackColor: lightBase.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "浅色画布底色",
                    hex: $session.draft.chrome.canvasTintHex,
                    fallbackColor: lightBase.canvasTop
                )

                Divider().opacity(0.45)

                HStack {
                    Text("深色模式配色（留空时自动护眼转换）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                }
                optionalColorPickerRow(
                    title: "深色强调色",
                    hex: $session.draft.chrome.darkAccentHex,
                    fallbackColor: darkBase.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "深色画布底色",
                    hex: $session.draft.chrome.darkCanvasTintHex,
                    fallbackColor: darkBase.canvasTop
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("全局背景壁纸")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.chrome.backgroundImageFilename != nil {
                        Button("清除") {
                            session.clearPhoto(.global)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                PhotosPicker(selection: $globalPhotoItem, matching: .images) {
                    Label(
                        globalPhotoTitle,
                        systemImage: "photo.on.rectangle.angled"
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(pickerPalette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(pickerPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let filename = session.draft.chrome.backgroundImageFilename,
                   let img = themeManager.assetStore.image(named: filename) {
                    Button {
                        applyExtractedColors(from: img, sourceLabel: "全局壁纸")
                    } label: {
                        Label("从全局壁纸一键智能取色", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    labeledSlider("背景模糊", valueText: "\(themeSafeInt(session.draft.chrome.backgroundBlur)) pt") {
                        Slider(value: $session.draft.chrome.backgroundBlur, in: 0...24, step: 1)
                            .tint(editorChromePalette.accent)
                    }
                    labeledSlider("蒙层压暗（保可读性）", valueText: "\(themeSafeInt(session.draft.chrome.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.chrome.backgroundOverlayOpacity, in: 0.15...0.90, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }

                Divider().opacity(0.35)

                labeledSlider("卡片圆角", valueText: "\(themeSafeInt(session.draft.chrome.cardCornerRadius)) pt") {
                    Slider(value: $session.draft.chrome.cardCornerRadius, in: 8...26, step: 2)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("卡片不透明度", valueText: "\(themeSafeInt(session.draft.chrome.cardOpacity * 100))%") {
                    Slider(value: $session.draft.chrome.cardOpacity, in: 0.55...1.0, step: 0.05)
                        .tint(editorChromePalette.accent)
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Bookshelf Plank & Floating Dock Style
            VStack(alignment: .leading, spacing: 12) {
                Text("书架木板材质")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ShelfPlankStyle.allCases) { plank in
                        let selected = (session.draft.chrome.shelfPlankStyle == plank)
                        Button {
                            session.draft.chrome.shelfPlankStyle = plank
                        } label: {
                            Text(plank.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("悬浮导航与阅读 HUD 风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(DockChromeStyle.allCases) { style in
                        let selected = (session.draft.chrome.dockStyle == style)
                        Button {
                            session.draft.chrome.dockStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("无封面书默认装帧风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(CoverlessBookStyle.allCases) { style in
                        let selected = (session.draft.chrome.coverlessBookStyle == style)
                        Button {
                            session.draft.chrome.coverlessBookStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 4)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.35)

                Text("听书播放器舞台风格")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(AudiobookStageStyle.allCases) { style in
                        let selected = (session.draft.chrome.audiobookStageStyle == style)
                        Button {
                            session.draft.chrome.audiobookStageStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Optional Theme-Bundled Typography Preset
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { session.draft.typographyPreset != nil },
                    set: { enabled in
                        session.draft.typographyPreset = enabled ? settings.currentTypographyPreset() : nil
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("绑定推荐阅读排版到主题")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("切换或分享本主题包时，一并应用字体、字号、行距与页边距")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)

                if let preset = session.draft.typographyPreset {
                    HStack {
                        Text("\(preset.fontFamily.displayName) · \(Int(preset.fontSize))pt · 行距 \(Int(preset.lineSpacing)) · 边距 \(Int(preset.horizontalMargin))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("更新为当前排版") {
                            session.draft.typographyPreset = settings.currentTypographyPreset()
                            feedbackNotice = "已捕获当前阅读排版参数"
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Section 2: Reader Paper Texture, Linked Colors & Wallpaper

    private var paperControls: some View {
        let lightPhotoTitle = session.draft.readerPaper.backgroundImageFilename == nil ? "日间壁纸" : "更换日间图"
        let darkPhotoTitle = session.draft.readerPaper.darkBackgroundImageFilename == nil ? "夜间壁纸" : "更换夜间图"
        let pickerPalette = editorChromePalette
        return VStack(spacing: 12) {
            // Built-in procedural paper texture
            VStack(alignment: .leading, spacing: 10) {
                Text("内置程序化纸纹（零图片体积 · 120Hz 流畅）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ReaderPaperTexture.allCases) { tex in
                        let selected = (session.draft.readerPaper.texture == tex)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.readerPaper.texture = tex
                            }
                        } label: {
                            Text(tex.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if session.draft.readerPaper.texture != .none {
                    labeledSlider("纸纹清晰度", valueText: "\(themeSafeInt(session.draft.readerPaper.textureIntensity * 100))%") {
                        Slider(value: $session.draft.readerPaper.textureIntensity, in: 0.15...1.0, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }

                Divider().opacity(0.35)

                Text("内置书房矢量底图与古籍页框")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(ReaderBackdropArtwork.allCases) { art in
                        let selected = (session.draft.readerPaper.backdropArtwork == art)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.readerPaper.backdropArtwork = art
                            }
                        } label: {
                            Text(art.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Linked Reader Paper Colors
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $session.draft.readerPaper.linkPaperColors) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("联动阅读正文纸张配色")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("启用本主题或导出分享时，一并切换阅读器日/夜纸色与墨色")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)
                .onChange(of: session.draft.readerPaper.linkPaperColors) { _, enabled in
                    if enabled {
                        if session.draft.readerPaper.lightBackgroundHex == nil { session.draft.readerPaper.lightBackgroundHex = "#F6EFE2" }
                        if session.draft.readerPaper.lightTextHex == nil { session.draft.readerPaper.lightTextHex = "#2C241B" }
                        if session.draft.readerPaper.darkBackgroundHex == nil { session.draft.readerPaper.darkBackgroundHex = "#181512" }
                        if session.draft.readerPaper.darkTextHex == nil { session.draft.readerPaper.darkTextHex = "#CEC5B8" }
                    }
                }

                if session.draft.readerPaper.linkPaperColors {
                    Divider().opacity(0.35)
                    optionalColorPickerRow(
                        title: "日间纸张底色",
                        hex: $session.draft.readerPaper.lightBackgroundHex,
                        fallbackColor: ReaderTheme.paper.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "日间正文墨色",
                        hex: $session.draft.readerPaper.lightTextHex,
                        fallbackColor: ReaderTheme.paper.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "日间",
                        bgHex: session.draft.readerPaper.lightBackgroundHex ?? "#F6EFE2",
                        textHex: session.draft.readerPaper.lightTextHex ?? "#2C241B"
                    ) { fixedHex in
                        session.draft.readerPaper.lightTextHex = fixedHex
                        feedbackNotice = "已优化日间护眼正文墨色（对比度 ≥ 7:1）"
                    }
                    Divider().opacity(0.35)
                    optionalColorPickerRow(
                        title: "夜间纸张底色",
                        hex: $session.draft.readerPaper.darkBackgroundHex,
                        fallbackColor: ReaderTheme.dark.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "夜间正文墨色",
                        hex: $session.draft.readerPaper.darkTextHex,
                        fallbackColor: ReaderTheme.dark.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "夜间",
                        bgHex: session.draft.readerPaper.darkBackgroundHex ?? "#181512",
                        textHex: session.draft.readerPaper.darkTextHex ?? "#CEC5B8"
                    ) { fixedHex in
                        session.draft.readerPaper.darkTextHex = fixedHex
                        feedbackNotice = "已优化夜间护眼正文墨色（对比度 ≥ 7:1）"
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Custom Reader Wallpaper (Day + Night Independent)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("阅读器正文壁纸（日 / 夜独立）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.readerPaper.backgroundImageFilename != nil || session.draft.readerPaper.darkBackgroundImageFilename != nil {
                        Button("清除全部") {
                            session.clearPhoto(.readerLight)
                            session.clearPhoto(.readerDark)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                Text("导入时自动压缩并缓存模糊结果，确保仿真翻页 120Hz 流畅不掉帧；支持日间与夜间分别选图。")
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)

                HStack(spacing: 8) {
                    PhotosPicker(selection: $readerPhotoItem, matching: .images) {
                        Label(
                            lightPhotoTitle,
                            systemImage: "sun.max.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pickerPalette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    PhotosPicker(selection: $readerDarkPhotoItem, matching: .images) {
                        Label(
                            darkPhotoTitle,
                            systemImage: "moon.stars.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pickerPalette.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }

                let activePreviewFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
                if let filename = activePreviewFilename,
                   let img = themeManager.assetStore.image(named: filename) {
                    Button {
                        applyExtractedColors(from: img, sourceLabel: "阅读壁纸")
                    } label: {
                        Label("从阅读壁纸一键智能取色", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    labeledSlider("护眼蒙层浓度", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.readerPaper.backgroundOverlayOpacity, in: 0.15...0.92, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }

                    labeledSlider("壁纸柔焦模糊", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundBlur)) pt") {
                        Slider(value: $session.draft.readerPaper.backgroundBlur, in: 0...20, step: 1)
                            .tint(editorChromePalette.accent)
                    }

                    Toggle(isOn: $session.draft.readerPaper.backgroundTileMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("无缝纹理平铺模式")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Text("适合宣纸、方格、木纹等循环底图；关闭则整页等比铺满")
                                .font(.caption2)
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                    }
                    .tint(editorChromePalette.accent)

                    if session.draft.readerPaper.backgroundOverlayOpacity < 0.35 {
                        Label("蒙层过低可能影响复杂图片上的正文对比度，建议保持 45% 以上。", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.accent)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Body Dialogue Tint & TTS Spoken Highlight Style
            VStack(alignment: .leading, spacing: 12) {
                Text("正文对话与听书跟读高亮")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                optionalColorPickerRow(
                    title: "对话引号独立染色",
                    hex: $session.draft.readerPaper.dialogueColorHex,
                    fallbackColor: editorChromePalette.accent
                )

                Divider().opacity(0.35)

                Text("听书朗读当前段高亮样式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(TTSHighlightStyle.allCases) { style in
                        let selected = (session.draft.readerPaper.ttsHighlightStyle == style)
                        Button {
                            session.draft.readerPaper.ttsHighlightStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                optionalColorPickerRow(
                    title: "跟读高亮独立配色",
                    hex: $session.draft.readerPaper.ttsHighlightHex,
                    fallbackColor: editorChromePalette.accent
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Section 3: Chapter Title Customization

    private var chapterTitleControls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("对齐方式")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("对齐", selection: $session.draft.chapterTitle.alignment) {
                        ForEach(ChapterTitleAlignment.allCases) { align in
                            Text(align.displayName).tag(align)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                Divider().opacity(0.35)

                Toggle(isOn: $session.draft.chapterTitle.splitChapterNumber) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("章号与标题自动分行")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("将「第十二章 灰雾之上」拆为小号章号 + 大号主标题")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)

                Divider().opacity(0.35)

                Toggle(isOn: $session.draft.chapterTitle.dropCapEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("章首首字下沉放大")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("章节首段第一字放大加粗并以强调色点缀")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)

                Divider().opacity(0.35)

                HStack {
                    Text("标题独立字体")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("标题字体", selection: $session.draft.chapterTitle.fontFamily) {
                        Text("跟随正文").tag(Optional<ReaderFontFamily>.none)
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.displayName).tag(Optional(family))
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(editorChromePalette.accent)
                }

                Toggle("标题字重加粗", isOn: $session.draft.chapterTitle.isBold)
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .tint(editorChromePalette.accent)

                Divider().opacity(0.35)

                Text("标题装饰风格")
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(ChapterTitleDecoration.allCases) { dec in
                        let selected = (session.draft.chapterTitle.decoration == dec)
                        Button {
                            session.draft.chapterTitle.decoration = dec
                        } label: {
                            Text(dec.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(spacing: 12) {
                labeledSlider("标题相对正文字号", valueText: "+\(themeSafeInt(session.draft.chapterTitle.sizeDelta)) pt") {
                    Slider(value: $session.draft.chapterTitle.sizeDelta, in: 2...12, step: 1)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("标题上方留白", valueText: "\(themeSafeInt(session.draft.chapterTitle.topSpacing)) pt") {
                    Slider(value: $session.draft.chapterTitle.topSpacing, in: 0...40, step: 2)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("标题下方留白", valueText: "\(themeSafeInt(session.draft.chapterTitle.bottomSpacing)) pt") {
                    Slider(value: $session.draft.chapterTitle.bottomSpacing, in: 10...36, step: 2)
                        .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.35)

                optionalColorPickerRow(
                    title: "标题独立文字色",
                    hex: $session.draft.chapterTitle.colorHex,
                    fallbackColor: settings.effectiveTextColor
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Section 4: Comment Bubble & God Comment Customization

    private var commentStyleControls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("段评气泡形态")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(CommentBubbleStyle.allCases) { style in
                        let selected = (session.draft.commentStyle.bubbleStyle == style)
                        Button {
                            session.draft.commentStyle.bubbleStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if session.draft.commentStyle.bubbleStyle == .capsule || session.draft.commentStyle.bubbleStyle == .stamp {
                    labeledSlider("气泡圆角", valueText: "\(themeSafeInt(session.draft.commentStyle.bubbleCornerRadius)) pt") {
                        Slider(value: $session.draft.commentStyle.bubbleCornerRadius, in: 3...12, step: 1)
                            .tint(editorChromePalette.accent)
                    }
                    .padding(.top, 4)
                }

                labeledSlider("气泡字号比例", valueText: "\(themeSafeInt(session.draft.commentStyle.bubbleFontScale * 100))%") {
                    Slider(value: $session.draft.commentStyle.bubbleFontScale, in: 0.58...0.92, step: 0.02)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("气泡透明度", valueText: "\(themeSafeInt(session.draft.commentStyle.bubbleOpacity * 100))%") {
                    Slider(value: $session.draft.commentStyle.bubbleOpacity, in: 0.35...1.0, step: 0.05)
                        .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.35)

                Toggle("数字前显示装饰星标（✦）", isOn: $session.draft.commentStyle.bubbleShowIcon)
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .tint(editorChromePalette.accent)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("热评显示阈值")
                            .font(.subheadline)
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("仅当该段评论数达到阈值时才显示气泡")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                    Spacer()
                    Stepper(value: $session.draft.commentStyle.minHotCommentCount, in: 1...50) {
                        Text("≥ \(session.draft.commentStyle.minHotCommentCount) 条")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                    }
                    .fixedSize()
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(spacing: 10) {
                optionalColorPickerRow(
                    title: "气泡文字色",
                    hex: $session.draft.commentStyle.bubbleTextHex,
                    fallbackColor: editorChromePalette.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "气泡底色",
                    hex: $session.draft.commentStyle.bubbleFillHex,
                    fallbackColor: editorChromePalette.accent.opacity(0.14)
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "气泡边框色",
                    hex: $session.draft.commentStyle.bubbleBorderHex,
                    fallbackColor: editorChromePalette.accent.opacity(0.55)
                )
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(alignment: .leading, spacing: 10) {
                Text("神评卡片样式")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(GodCommentCardStyle.allCases) { gStyle in
                        let selected = (session.draft.commentStyle.godCommentStyle == gStyle)
                        Button {
                            session.draft.commentStyle.godCommentStyle = gStyle
                        } label: {
                            Text(gStyle.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Section 5: Reader Header & Footer Slot Editor

    private var headerFooterControls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("页眉三槽位编排（顶部）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Button("恢复默认") {
                        session.draft.headerFooter = .default
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.accent)
                    .buttonStyle(.plain)
                }

                marginSlotRow("顶部左侧", selection: $session.draft.headerFooter.headerLeft)
                Divider().opacity(0.3)
                marginSlotRow("顶部居中", selection: $session.draft.headerFooter.headerCenter)
                Divider().opacity(0.3)
                marginSlotRow("顶部右侧", selection: $session.draft.headerFooter.headerRight)
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(alignment: .leading, spacing: 10) {
                Text("页脚三槽位编排（底部）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                marginSlotRow("底部左侧", selection: $session.draft.headerFooter.footerLeft)
                Divider().opacity(0.3)
                marginSlotRow("底部居中", selection: $session.draft.headerFooter.footerCenter)
                Divider().opacity(0.3)
                marginSlotRow("底部右侧", selection: $session.draft.headerFooter.footerRight)
            }
            .padding(14)
            .studyCard(editorChromePalette)

            VStack(spacing: 12) {
                labeledSlider("页眉页脚字号", valueText: String(format: "%.1f pt", session.draft.headerFooter.fontSize)) {
                    Slider(value: $session.draft.headerFooter.fontSize, in: 9...15, step: 0.5)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("页眉页脚淡隐透明度", valueText: "\(themeSafeInt(session.draft.headerFooter.opacity * 100))%") {
                    Slider(value: $session.draft.headerFooter.opacity, in: 0.20...0.95, step: 0.05)
                        .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.3)

                Toggle("显示顶部书眉极细分割线", isOn: $session.draft.headerFooter.showHeaderDivider)
                    .font(.subheadline)
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .tint(editorChromePalette.accent)
            }
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    private func marginSlotRow(_ label: String, selection: Binding<ReaderMarginSlot>) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(editorChromePalette.inkPrimary)
            Spacer()
            Picker(label, selection: selection) {
                ForEach(ReaderMarginSlot.allCases) { slot in
                    Text(slot.displayName).tag(slot)
                }
            }
            .pickerStyle(.menu)
            .tint(editorChromePalette.accent)
        }
    }

    private func previewMarginText(for slot: ReaderMarginSlot) -> String {
        switch slot {
        case .none: return ""
        case .bookTitle: return "长安夜雨"
        case .chapterTitle: return "第一章 朱雀街"
        case .progressPercent: return "36.2%"
        case .pageNumber: return "3 / 12"
        case .time: return "21:30"
        case .battery: return "88%"
        case .timeAndBattery: return "21:30 · 88%"
        }
    }

    // MARK: - Section 5: Interactive Icon Slot Customization

    private var iconSlotControls: some View {
        VStack(spacing: 12) {
            // One-tap icon pack presets
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("一键套用图标风格")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if !session.draft.iconOverrides.isEmpty {
                        Button("重置全部") {
                            session.draft.iconOverrides = [:]
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(ThemeIconPackPreset.allCases) { preset in
                        Button {
                            session.draft.iconOverrides = preset.overrides()
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(editorChromePalette)

            // Per-slot icon customization grouped by screen region
            ForEach(ThemeIconGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.rawValue)
                        .font(.bookSerif(size: 14.5, weight: .semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                        .padding(.leading, 4)

                    VStack(spacing: 0) {
                        let slots = ThemeIconSlot.slots(in: group)
                        ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                            let isCustomized = (session.draft.iconOverrides[slot.rawValue] != nil)
                            Button {
                                editingIconSlot = slot
                            } label: {
                                HStack(spacing: 12) {
                                    ThemeSlotIconView(slot: slot, size: 16, weight: .semibold, explicitPack: session.draft)
                                        .foregroundStyle(editorChromePalette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(editorChromePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(slot.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(editorChromePalette.inkPrimary)
                                        Text(iconOverrideSubtitle(for: slot))
                                            .font(.caption2)
                                            .foregroundStyle(editorChromePalette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if isCustomized {
                                        StudyBadge(text: "已定制", palette: editorChromePalette)
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(editorChromePalette.inkMuted)
                                }
                                .padding(.vertical, 9)
                            }
                            .buttonStyle(.plain)

                            if idx < slots.count - 1 {
                                Divider().opacity(0.3).padding(.leading, 46)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .studyCard(editorChromePalette)
                }
            }
        }
    }

    private func iconOverrideSubtitle(for slot: ThemeIconSlot) -> String {
        guard let ov = session.draft.iconOverrides[slot.rawValue] else {
            return "默认图标（\(slot.defaultSymbol)）"
        }
        if ov.imageFilename != nil {
            return ov.useOriginalColors ? "自定义相册图片（原色）" : "自定义相册图片（跟随主题着色）"
        }
        if let sym = ov.symbolName, !sym.isEmpty {
            return "SF Symbol：\(sym)"
        }
        return "默认图标"
    }

    // MARK: - Helpers

    private func labeledSlider<Control: View>(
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

    private func optionalColorPickerRow(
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

    private func applyExtractedColors(from image: UIImage, sourceLabel: String) {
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
        feedbackNotice = "已根据\(sourceLabel)自动配齐日/夜书房与正文配色"
    }

    private func importPhoto(_ item: PhotosPickerItem?, target: ThemeEditingSession.PhotoTarget) {
        guard let item else { return }
        photoError = nil
        session.importPhoto(target: target, assetStore: themeManager.assetStore) {
            try await item.loadTransferable(type: Data.self)
        }
    }

    private func commitEdits() -> Bool {
        guard !session.isClosed else { return true }
        guard session.finish(using: themeManager) else {
            photoError = themeManager.storageError
            return false
        }
        if themeManager.activePackID == session.draft.id { settings.appSkin = session.draft.baseSkin }
        return true
    }

    @ViewBuilder
    private func contrastAuditBanner(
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

// MARK: - Per-Slot Icon Picker Sheet

private struct IconSlotPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let slot: ThemeIconSlot
    let palette: AppSkinPalette
    let currentOverride: ThemeIconOverride?
    let assetStore: ThemeAssetStore
    let onCreatedAsset: (String) -> Void
    let onApply: (ThemeIconOverride?) -> Void

    @State private var selectedSymbol: String
    @State private var customImageFilename: String?
    @State private var useOriginalColors: Bool
    @State private var photoItem: PhotosPickerItem?
    @State private var errorMsg: String?
    @State private var iconLoadEpoch = 0
    @State private var iconLoadTask: Task<Void, Never>?
    @State private var isClosed = false

    init(
        slot: ThemeIconSlot,
        palette: AppSkinPalette,
        currentOverride: ThemeIconOverride?,
        assetStore: ThemeAssetStore,
        onCreatedAsset: @escaping (String) -> Void,
        onApply: @escaping (ThemeIconOverride?) -> Void
    ) {
        self.slot = slot
        self.palette = palette
        self.currentOverride = currentOverride
        self.assetStore = assetStore
        self.onCreatedAsset = onCreatedAsset
        self.onApply = onApply
        _selectedSymbol = State(initialValue: currentOverride?.symbolName ?? slot.defaultSymbol)
        _customImageFilename = State(initialValue: currentOverride?.imageFilename)
        _useOriginalColors = State(initialValue: currentOverride?.useOriginalColors ?? false)
    }

    var body: some View {
        let photoTitle = customImageFilename == nil ? "选择自定义图标图片" : "更换图标图片"
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Live Preview Tile
                    HStack(spacing: 14) {
                        Group {
                            if let img = assetStore.image(named: customImageFilename) {
                                Image(uiImage: img)
                                    .renderingMode(useOriginalColors ? .original : .template)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 28, height: 28)
                            } else {
                                Image(systemName: selectedSymbol.isEmpty ? slot.defaultSymbol : selectedSymbol)
                                    .font(.system(size: 24, weight: .semibold))
                            }
                        }
                        .foregroundStyle(palette.accent)
                        .frame(width: 56, height: 56)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("替换「\(slot.displayName)」图标")
                                .font(.bookSerif(size: 17, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(customImageFilename != nil ? "当前使用相册自定义 PNG 图标" : "当前使用矢量图标 \(selectedSymbol)")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .studyCard(palette)

                    // Curated SF Symbol Suggestions
                    VStack(alignment: .leading, spacing: 10) {
                        Text("精选矢量图标")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 54))], spacing: 10) {
                            ForEach(slot.suggestedSymbols, id: \.self) { sym in
                                let isChosen = (customImageFilename == nil && selectedSymbol == sym)
                                Button {
                                    cancelIconImport()
                                    customImageFilename = nil
                                    selectedSymbol = sym
                                    applyCurrent()
                                } label: {
                                    Image(systemName: sym)
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(isChosen ? palette.accent : palette.inkPrimary)
                                        .frame(width: 54, height: 48)
                                        .background(
                                            isChosen ? palette.accent.opacity(0.14) : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isChosen ? palette.accent : .clear, lineWidth: 1.4)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette)

                    // Custom Image from Photos
                    VStack(alignment: .leading, spacing: 12) {
                        Text("从相册导入自定义图标（推荐透明 PNG）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)

                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label(
                                photoTitle,
                                systemImage: "photo.badge.plus"
                            )
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        if customImageFilename != nil {
                            Toggle("保留图片原始色彩（关闭则随主题色着色）", isOn: $useOriginalColors)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                                .tint(palette.accent)
                                .onChange(of: useOriginalColors) { _, _ in applyCurrent() }
                        }

                        if let errorMsg {
                            Text(errorMsg)
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .padding(14)
                    .studyCard(palette)

                    if currentOverride != nil || customImageFilename != nil || selectedSymbol != slot.defaultSymbol {
                        Button(role: .destructive) {
                            cancelIconImport(close: true)
                            onApply(nil)
                            dismiss()
                        } label: {
                            Text("恢复默认图标")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .studyCard(palette, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle(slot.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { cancelIconImport(close: true); dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onChange(of: photoItem) { _, item in
                cancelIconImport()
                guard let item, !isClosed else { return }
                let epoch = iconLoadEpoch
                iconLoadTask = Task { await loadIconPhoto(item, epoch: epoch) }
            }
            .onDisappear { cancelIconImport(close: true) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func applyCurrent() {
        guard !isClosed else { return }
        if let customImageFilename {
            onApply(ThemeIconOverride(symbolName: nil, imageFilename: customImageFilename, useOriginalColors: useOriginalColors))
        } else if selectedSymbol == slot.defaultSymbol {
            onApply(nil)
        } else {
            onApply(ThemeIconOverride(symbolName: selectedSymbol, imageFilename: nil, useOriginalColors: false))
        }
    }

    private func cancelIconImport(close: Bool = false) {
        iconLoadEpoch &+= 1
        iconLoadTask?.cancel()
        iconLoadTask = nil
        if close { isClosed = true }
    }

    private func loadIconPhoto(_ item: PhotosPickerItem, epoch: Int) async {
        errorMsg = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            guard !Task.isCancelled, !isClosed, epoch == iconLoadEpoch else { return }
            let saved = try assetStore.saveIconImage(from: data)
            guard !Task.isCancelled, !isClosed, epoch == iconLoadEpoch else {
                assetStore.deleteImage(named: saved)
                return
            }
            onCreatedAsset(saved)
            customImageFilename = saved
            useOriginalColors = true
            applyCurrent()
        } catch {
            if !Task.isCancelled, !isClosed, epoch == iconLoadEpoch {
                errorMsg = "图标保存失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Fullscreen Real Reader Page Preview

struct ThemeFullscreenReaderPreview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let pack: ThemePack
    @State private var isDark: Bool

    init(pack: ThemePack, initialIsDark: Bool) {
        self.pack = pack
        _isDark = State(initialValue: initialIsDark)
    }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: pack, colorScheme: isDark ? .dark : .light)
    }

    private var paperBgColor: Color {
        if let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: linked.backgroundHex) {
            return Color(uiColor: ui)
        }
        return isDark ? ReaderTheme.dark.backgroundColor : ReaderTheme.paper.backgroundColor
    }

    private var paperTextColor: Color {
        if let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: linked.textHex) {
            return Color(uiColor: ui)
        }
        return isDark ? ReaderTheme.dark.textColor : ReaderTheme.paper.textColor
    }

    var body: some View {
        let cfg = settings.typographyConfig
        let titleStyle = pack.chapterTitle
        let cStyle = pack.commentStyle
        let hf = pack.headerFooter
        let accent = previewPalette.accent
        let titleColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? paperTextColor
        let dialogueColor = pack.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let marginColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let split = titleStyle.splitChapterNumber
            ? ChapterTitleThemeConfig.splitHeading("第十二章 朱雀街的灯笼")
            : (kicker: nil as String?, mainTitle: "第十二章 朱雀街的灯笼")
        let titleWeight: UIFont.Weight = titleStyle.isBold ? .semibold : .regular
        let titleFontSize = cfg.fontSize + CGFloat(titleStyle.sizeDelta)
        let titleUIFont = titleStyle.fontFamily?.uiFont(size: titleFontSize, weight: titleWeight)
            ?? cfg.resolvedUIFont(size: titleFontSize, weight: titleWeight)
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)

        let paragraphs = [
            "立秋后的长安城，暮色比往日来得更早些。朱雀大街两侧的灯笼一盏盏亮了起来，暖黄光晕映在青石板上，像极了一川流动的星河。",
            "“你听见了吗？更鼓刚敲过二更。”沈清秋合上折扇，指尖轻轻摩挲着半枚温润的铜鱼符，“这批旧卷宗，今夜怕是要有人来取。”",
            "茶楼二层临窗的位置静悄悄的，唯有炭炉上的紫砂壶发出细微的松风声。窗外细雨渐密，檐角滴落的雨珠在灯火下划出银亮的细线。"
        ]

        ZStack {
            paperBgColor.ignoresSafeArea()

            if let img = themeManager.assetStore.blurredImage(named: bgFilename, radius: pack.readerPaper.backgroundBlur) {
                GeometryReader { geo in
                    if pack.readerPaper.backgroundTileMode {
                        Image(uiImage: img)
                            .resizable(resizingMode: .tile)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
                .ignoresSafeArea()
                paperBgColor.opacity(min(max(pack.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
                    .ignoresSafeArea()
            }

            if pack.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: pack.readerPaper.texture,
                    intensity: pack.readerPaper.textureIntensity,
                    isDark: isDark
                )
                .ignoresSafeArea()
            }

            if pack.readerPaper.backdropArtwork != .none {
                ReaderBackdropArtworkView(
                    artwork: pack.readerPaper.backdropArtwork,
                    accentColor: accent,
                    inkColor: paperTextColor,
                    isDark: isDark
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                // Header Margin
                VStack(spacing: 4) {
                    HStack {
                        Text(slotText(hf.headerLeft))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(slotText(hf.headerCenter))
                            .frame(maxWidth: .infinity, alignment: .center)
                        Text(slotText(hf.headerRight))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: CGFloat(hf.fontSize), design: .monospaced))
                    .foregroundStyle(marginColor)
                    .lineLimit(1)

                    if hf.showHeaderDivider {
                        Rectangle().fill(marginColor.opacity(0.32)).frame(height: 0.6)
                    }
                }
                .padding(.horizontal, CGFloat(settings.horizontalMargin))
                .padding(.top, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: CGFloat(settings.paragraphSpacing)) {
                        // Chapter Title
                        VStack(alignment: titleStyle.alignment == .center ? .center : .leading, spacing: 6) {
                            if let kicker = split.kicker {
                                Text(kicker)
                                    .font(.system(size: max(11, cfg.fontSize * 0.76), weight: .medium, design: .monospaced))
                                    .foregroundStyle(titleColor.opacity(0.66))
                            }
                            HStack(spacing: 6) {
                                if titleStyle.decoration == .cinnabarStamp {
                                    RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 4, height: titleFontSize)
                                }
                                Text(split.mainTitle)
                                    .font(Font(titleUIFont))
                                    .foregroundStyle(titleColor)
                            }
                            if titleStyle.decoration == .thinLine {
                                Rectangle().fill(accent.opacity(0.55)).frame(width: 110, height: 1.2)
                            } else if titleStyle.decoration == .doubleBookLine {
                                VStack(spacing: 3) {
                                    Rectangle().fill(accent.opacity(0.55)).frame(height: 1.2)
                                    Rectangle().fill(accent.opacity(0.28)).frame(height: 0.7)
                                }
                            } else if titleStyle.decoration == .diamondOrnament {
                                HStack(spacing: 8) {
                                    Rectangle().fill(accent.opacity(0.42)).frame(width: 48, height: 0.9)
                                    Rectangle().fill(accent.opacity(0.78)).frame(width: 5.5, height: 5.5).rotationEffect(.degrees(45))
                                    Rectangle().fill(accent.opacity(0.42)).frame(width: 48, height: 0.9)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: titleStyle.alignment == .center ? .center : .leading)
                        .padding(.horizontal, titleStyle.decoration == .bannerTint ? 12 : 0)
                        .padding(.vertical, titleStyle.decoration == .bannerTint ? 10 : 0)
                        .background(
                            titleStyle.decoration == .bannerTint ? accent.opacity(isDark ? 0.16 : 0.09) : .clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .padding(.top, max(10, CGFloat(titleStyle.topSpacing) + 12))
                        .padding(.bottom, max(6, CGFloat(titleStyle.bottomSpacing) - CGFloat(settings.paragraphSpacing)))

                        ForEach(Array(paragraphs.enumerated()), id: \.offset) { idx, para in
                            let useDropCap = (idx == 0 && titleStyle.dropCapEnabled)
                            let raw = (useDropCap || !settings.firstLineIndentEnabled ? "" : "　　") + para
                            let styled: AttributedString = {
                                var a = AttributedString(raw)
                                if let dialogueColor {
                                    for r in TextPaginator.dialogueRanges(in: raw) {
                                        if let s = AttributedString.Index(r.lowerBound, within: a),
                                           let e = AttributedString.Index(r.upperBound, within: a) {
                                            a[s..<e].foregroundColor = dialogueColor
                                        }
                                    }
                                }
                                if useDropCap, let second = raw.index(raw.startIndex, offsetBy: 1, limitedBy: raw.endIndex),
                                   let s = AttributedString.Index(raw.startIndex, within: a),
                                   let e = AttributedString.Index(second, within: a) {
                                    let capFont = titleStyle.fontFamily?.uiFont(size: cfg.fontSize * 1.52, weight: .bold)
                                        ?? cfg.resolvedUIFont(size: cfg.fontSize * 1.52, weight: .bold)
                                    a[s..<e].font = Font(capFont)
                                    a[s..<e].foregroundColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accent
                                }
                                return a
                            }()

                            Text(styled)
                                .font(Font(cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular)))
                                .lineSpacing(CGFloat(settings.lineSpacing))
                                .foregroundStyle(paperTextColor)
                        }

                        // Sample God Comment Card
                        HStack(spacing: 8) {
                            if cStyle.godCommentStyle == .accentBar {
                                RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 2.5, height: 22)
                            }
                            Text("神评")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.12), in: Capsule())
                            Text("长安夜雨配铜鱼符，这一幕的画面感绝了！")
                                .font(.caption)
                                .foregroundStyle(paperTextColor.opacity(0.75))
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(
                            cStyle.godCommentStyle == .accentBar ? .clear : accent.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .padding(.horizontal, CGFloat(settings.horizontalMargin))
                    .padding(.bottom, 80)
                }

                // Footer Margin
                HStack {
                    Text(slotText(hf.footerLeft))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(slotText(hf.footerCenter))
                        .frame(maxWidth: .infinity, alignment: .center)
                    Text(slotText(hf.footerRight))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: CGFloat(hf.fontSize), design: .monospaced))
                .foregroundStyle(marginColor)
                .lineLimit(1)
                .padding(.horizontal, CGFloat(settings.horizontalMargin))
                .padding(.bottom, 10)
            }

            // Floating Preview Controls Pill
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isDark.toggle()
                        }
                    } label: {
                        Label(isDark ? "切日间预览" : "切夜间预览", systemImage: isDark ? "sun.max.fill" : "moon.stars.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(previewPalette.inkPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(previewPalette.cardSurface.opacity(0.92), in: Capsule())
                            .overlay(Capsule().strokeBorder(previewPalette.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)

                    Button {
                        dismiss()
                    } label: {
                        Label("退出全屏预览", systemImage: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(previewPalette.primaryButtonFg)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(previewPalette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .shadow(color: previewPalette.shelfShadow, radius: 12, y: 4)
                .padding(.bottom, 28)
            }
        }
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func slotText(_ slot: ReaderMarginSlot) -> String {
        switch slot {
        case .none: return ""
        case .bookTitle: return "长安夜雨"
        case .chapterTitle: return "第十二章 朱雀街的灯笼"
        case .progressPercent: return "36.2%"
        case .pageNumber: return "3 / 12"
        case .time: return "21:30"
        case .battery: return "88%"
        case .timeAndBattery: return "21:30 · 88%"
        }
    }
}
