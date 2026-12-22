import PhotosUI
import SwiftUI

// MARK: - Per-Slot Icon Picker Sheet

struct IconSlotPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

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
    @State private var showLibraryPicker = false
    @State private var savedToLibrary = false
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

                    // Custom Image from Asset Library or Photos
                    VStack(alignment: .leading, spacing: 12) {
                        Text("从素材库或相册选用图标（推荐透明 PNG）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)

                        HStack(spacing: 8) {
                            Button {
                                showLibraryPicker = true
                            } label: {
                                Label("从素材库调用", systemImage: "square.stack.3d.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Label(
                                    photoTitle,
                                    systemImage: "photo.badge.plus"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }

                        if let filename = customImageFilename {
                            Toggle("保留图片原始色彩（关闭则随主题色着色）", isOn: $useOriginalColors)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                                .tint(palette.accent)
                                .onChange(of: useOriginalColors) { _, _ in applyCurrent() }

                            Button {
                                _ = try? assetStore.registerExistingFile(
                                    filename: filename,
                                    kind: .icon,
                                    name: slot.displayName
                                )
                                themeManager.bumpAssetLibraryRevision()
                                savedToLibrary = true
                            } label: {
                                Label(
                                    savedToLibrary ? "已收录进主题素材库" : "收录进主题素材库",
                                    systemImage: savedToLibrary ? "checkmark.circle.fill" : "tray.and.arrow.down"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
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
                savedToLibrary = false
                guard let item, !isClosed else { return }
                let epoch = iconLoadEpoch
                iconLoadTask = Task { await loadIconPhoto(item, epoch: epoch) }
            }
            .onDisappear { cancelIconImport(close: true) }
            .sheet(isPresented: $showLibraryPicker) {
                ThemeAssetLibraryPickerSheet(
                    kind: .icon,
                    palette: palette,
                    selectedFilename: customImageFilename,
                    title: "从素材库选图标"
                ) { asset in
                    guard let filename = asset.filename else { return }
                    cancelIconImport()
                    customImageFilename = filename
                    useOriginalColors = true
                    applyCurrent()
                }
            }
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
        let typo = pack.typographyPreset ?? settings.currentTypographyPreset()
        let bodyFontSize = CGFloat(min(max(typo.fontSize, 13), 32))
        let lineSpace = CGFloat(min(max(typo.lineSpacing, 4), 24))
        let paraSpace = CGFloat(min(max(typo.paragraphSpacing, 4), 32))
        let leftPad = CGFloat(min(max(typo.resolvedLeftMargin, 8), 60))
        let rightPad = CGFloat(min(max(typo.resolvedRightMargin, 8), 60))
        let topPad = CGFloat(min(max(typo.verticalMarginTop, 0), 60))
        let bottomPad = CGFloat(min(max(typo.verticalMarginBottom, 0), 60))
        let kerning = CGFloat(min(max(typo.letterSpacing, -1), 6))
        let bodyUIFont: UIFont = {
            if let ps = typo.customFontPostScriptName, !ps.isEmpty, let f = UIFont(name: ps, size: bodyFontSize) {
                return f
            }
            return typo.fontFamily.uiFont(size: bodyFontSize, weight: .regular)
        }()
        let titleStyle = pack.chapterTitle
        let cStyle = pack.commentStyle
        let hf = pack.headerFooter
        let accent = previewPalette.accent
        let dialogueColor = pack.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let marginColor = paperTextColor.opacity(min(max(hf.opacity, 0.2), 0.95))
        let titleFontSize = max(13, bodyFontSize + CGFloat(titleStyle.sizeDelta))
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)

        let paragraphs = [
            "立秋后的长安城，暮色比往日来得更早些。朱雀大街两侧的灯笼一盏盏亮了起来，暖黄光晕映在青石板上，像极了一川流动的星河。",
            "“你听见了吗？更鼓刚敲过二更，这批旧卷宗今夜怕是要有人来取。”",
            "沈清秋合上折扇，指尖轻轻摩挲着半枚温润的铜鱼符。",
            "“无妨，茶楼二层临窗看得一清二楚，我们且静观其变。”"
        ]

        ZStack {
            paperBgColor.ignoresSafeArea()

            if let bgFilename, !bgFilename.isEmpty {
                ThemeBlurredBackdropView(
                    filename: bgFilename,
                    blurRadius: pack.readerPaper.backgroundBlur,
                    assetStore: themeManager.assetStore,
                    tiled: pack.readerPaper.backgroundTileMode
                )
                .ignoresSafeArea()
                paperBgColor.opacity(min(max(pack.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
                    .ignoresSafeArea()
            }

            if pack.readerPaper.backgroundOverlayOpacity >= 0 {
                EmptyView()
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
                .padding(.leading, leftPad)
                .padding(.trailing, rightPad)
                .padding(.top, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: paraSpace) {
                        // Chapter Title (CSS + SVG)
                        let css = pack.resolvedReaderCSS(isDark: isDark)
                        let accentUI = UIColor(accent)
                        let inkUI = UIColor(paperTextColor)
                        let paperUI = UIColor(paperBgColor)
                        ReaderCSSChapterTitleView(
                            rawTitle: "第十二章 朱雀街的灯笼",
                            splitChapterNumber: titleStyle.splitChapterNumber,
                            titleBlock: css.chapterTitle,
                            kickerBlock: css.chapterKicker,
                            baseFont: bodyUIFont,
                            fallbackTitleSize: titleFontSize,
                            accent: accentUI,
                            ink: inkUI,
                            secondaryInk: inkUI.withAlphaComponent(0.62),
                            paper: paperUI
                        )
                        .padding(.top, max(10, css.chapterTitle.margin.top + 12 + topPad * 0.4))
                        .padding(.bottom, max(6, css.chapterTitle.margin.bottom - paraSpace))

                        ForEach(Array(paragraphs.enumerated()), id: \.offset) { idx, para in
                            let activeStyle = pack.readerPaper.dialogueHighlightStyle
                            let effectiveStrip = activeStyle.supportsStripQuotes && pack.readerPaper.dialogueBubbleStripQuotes
                            let bubbleText: String? = activeStyle.usesBlockContainer
                                ? TextPaginator.standaloneDialogueText(from: para, stripQuotes: effectiveStrip)
                                : nil
                            if let bubbleText {
                                let priorBubbles = paragraphs.prefix(idx).filter {
                                    TextPaginator.standaloneDialogueText(from: $0, stripQuotes: true) != nil
                                }.count
                                let side: DialogueBubbleSide = (priorBubbles % 2 == 0) ? .right : .left
                                let sampleSpeaker = (side == .right) ? "沈清辞" : "顾言"
                                ReaderDialogueGlassBubbleView(
                                    style: activeStyle,
                                    side: side,
                                    speaker: sampleSpeaker,
                                    tintHex: pack.readerPaper.dialogueColorHex,
                                    accentColor: accent,
                                    isDark: isDark
                                ) {
                                    Text(bubbleText)
                                        .font(Font(bodyUIFont))
                                        .kerning(kerning)
                                        .lineSpacing(max(2, lineSpace * 0.85))
                                        .foregroundStyle(paperTextColor)
                                }
                            } else {
                                let useDropCap = (idx == 0 && titleStyle.dropCapEnabled)
                                let raw = (useDropCap || !typo.firstLineIndentEnabled ? "" : "　　") + para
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
                                        let capFont = titleStyle.fontFamily?.uiFont(size: bodyFontSize * 1.52, weight: .bold)
                                            ?? cfg.resolvedUIFont(size: bodyFontSize * 1.52, weight: .bold)
                                        a[s..<e].font = Font(capFont)
                                        a[s..<e].foregroundColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accent
                                    }
                                    return a
                                }()

                                Text(styled)
                                    .font(Font(bodyUIFont))
                                    .kerning(kerning)
                                    .lineSpacing(lineSpace)
                                    .foregroundStyle(paperTextColor)
                            }
                        }

                        // Sample CSS + SVG God Comment Cards
                        let sampleGods = [
                            "长安夜雨配铜鱼符，这一幕的画面感绝了！朱雀街灯笼渐次亮起，伏笔与氛围同时拉满。",
                            "重刷第三遍才发现，开头那声钟响其实已经暗示了背后布局的人。",
                            "这一段心理描写太克制了，越平静越让人起鸡皮疙瘩。",
                            "铜鱼符终于亮出来了，下一章怕是要直接摊牌！",
                            "细节狂魔，连雨夜灯影的呼应都写得严丝合缝。"
                        ]
                        ForEach(Array(sampleGods.prefix(max(1, cStyle.godCommentMaxCount)).enumerated()), id: \.offset) { _, sampleText in
                            ReaderCSSGodCommentCardView(
                                text: sampleText,
                                containerBlock: css.godComment,
                                tagBlock: css.godCommentTag,
                                textBlock: css.godCommentText,
                                baseFont: bodyUIFont,
                                accent: UIColor(accent),
                                ink: UIColor(paperTextColor),
                                secondaryInk: UIColor(paperTextColor).withAlphaComponent(0.62),
                                paper: UIColor(paperBgColor),
                                maxLines: cStyle.godCommentMaxLines
                            )
                        }
                        ChapterEndCommentsGlassCard(
                            config: cStyle.chapterBar,
                            totalCount: 2403,
                            previews: ChapterEndCommentsGlassCard.samplePreviews,
                            palette: previewPalette,
                            paperColor: paperBgColor,
                            inkColor: paperTextColor,
                            isDark: isDark
                        )
                        .padding(.top, 10)
                    }
                    .padding(.leading, leftPad)
                    .padding(.trailing, rightPad)
                    .padding(.bottom, 80 + bottomPad)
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
                .padding(.leading, leftPad)
                .padding(.trailing, rightPad)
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
