import PhotosUI
import SwiftUI

struct ThemeEditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var draft: ThemePack
    @State private var previewMode: PreviewMode = .reader
    @State private var activeSection: EditorSection = .chrome
    @State private var globalPhotoItem: PhotosPickerItem?
    @State private var readerPhotoItem: PhotosPickerItem?
    @State private var editingIconSlot: ThemeIconSlot?
    @State private var photoError: String?

    private enum PreviewMode: String, CaseIterable, Identifiable {
        case reader = "阅读正文预览"
        case chrome = "书房界面预览"
        var id: String { rawValue }
    }

    private enum EditorSection: String, CaseIterable, Identifiable {
        case chrome = "全局"
        case paper = "壁纸"
        case title = "标题"
        case comments = "段评"
        case icons = "图标"
        var id: String { rawValue }
    }

    init(pack: ThemePack) {
        _draft = State(initialValue: pack)
    }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: draft, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sticky Live Dual Preview Header
            VStack(spacing: 10) {
                Picker("预览模式", selection: $previewMode) {
                    ForEach(PreviewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if previewMode == .reader {
                    liveReaderPreviewCard
                } else {
                    liveChromePreviewCard
                }

                // 4-Tab Section Bar
                HStack(spacing: 6) {
                    ForEach(EditorSection.allCases) { sec in
                        let selected = (activeSection == sec)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                activeSection = sec
                            }
                        } label: {
                            Text(sec.rawValue)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? previewPalette.accent : previewPalette.inkMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? previewPalette.cardSurface : .clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? previewPalette.cardBorder : .clear, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(previewPalette.cardElevated, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)

            // Active Editor Controls
            ScrollView {
                VStack(spacing: 14) {
                    if let photoError {
                        Text(photoError)
                            .font(.caption)
                            .foregroundStyle(previewPalette.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
                    case .icons:
                        iconSlotControls
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .studyCanvas(previewPalette)
        .navigationTitle(draft.name.isEmpty ? "定制主题" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onChange(of: draft) { _, newValue in
            themeManager.updatePack(newValue)
            if themeManager.activePackID == newValue.id {
                settings.appSkin = newValue.baseSkin
            }
        }
        .onChange(of: globalPhotoItem) { _, item in
            Task { await importPhoto(item, forReader: false) }
        }
        .onChange(of: readerPhotoItem) { _, item in
            Task { await importPhoto(item, forReader: true) }
        }
        .sheet(item: $editingIconSlot) { slot in
            IconSlotPickerSheet(
                slot: slot,
                palette: previewPalette,
                currentOverride: draft.iconOverrides[slot.rawValue]
            ) { newOverride in
                if let newOverride {
                    draft.iconOverrides[slot.rawValue] = newOverride
                } else {
                    if let oldImg = draft.iconOverrides[slot.rawValue]?.imageFilename {
                        ThemeAssetStore.shared.deleteImage(named: oldImg)
                    }
                    draft.iconOverrides.removeValue(forKey: slot.rawValue)
                }
            }
        }
    }

    // MARK: - Live Previews

    private var liveReaderPreviewCard: some View {
        let cfg = settings.typographyConfig
        let titleStyle = draft.chapterTitle
        let cStyle = draft.commentStyle
        let defaultAccent = settings.effectiveIsDark
            ? Color(red: 0.88, green: 0.44, blue: 0.36)
            : Color(red: 0.72, green: 0.24, blue: 0.17)
        let titleColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? settings.effectiveTextColor
        let bubbleText = cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
        let bubbleFill = cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.14)
        let bubbleBorder = cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? bubbleText.opacity(0.55)
        let radius = CGFloat(min(max(cStyle.bubbleCornerRadius, 3), 12))

        return ZStack {
            settings.effectiveBackgroundColor
            if let img = ThemeAssetStore.shared.image(named: draft.readerPaper.backgroundImageFilename) {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
                settings.effectiveBackgroundColor.opacity(min(max(draft.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
            }

            VStack(alignment: .leading, spacing: 8) {
                // Title preview
                VStack(alignment: titleStyle.alignment == .center ? .center : .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        if titleStyle.decoration == .cinnabarStamp {
                            RoundedRectangle(cornerRadius: 2).fill(defaultAccent).frame(width: 3.5, height: 18)
                        }
                        Text("第一章 朱雀街的灯笼")
                            .font(Font(cfg.resolvedUIFont(size: min(24, 14 + CGFloat(titleStyle.sizeDelta)), weight: .semibold)))
                            .foregroundStyle(titleColor)
                    }
                    if titleStyle.decoration == .thinLine {
                        Rectangle().fill(defaultAccent.opacity(0.55)).frame(width: 90, height: 1.2)
                    } else if titleStyle.decoration == .doubleBookLine {
                        VStack(spacing: 2.5) {
                            Rectangle().fill(defaultAccent.opacity(0.55)).frame(height: 1.1)
                            Rectangle().fill(defaultAccent.opacity(0.28)).frame(height: 0.6)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: titleStyle.alignment == .center ? .center : .leading)

                // Prose + live comment bubble
                HStack(alignment: .bottom, spacing: 6) {
                    Text("　　立秋后的长安城，暮色比往日来得更早些。")
                        .font(Font(cfg.resolvedUIFont(size: 14.5, weight: .regular)))
                        .foregroundStyle(settings.effectiveTextColor)
                        .lineLimit(2)

                    Group {
                        switch cStyle.bubbleStyle {
                        case .brackets:
                            Text("〔28〕")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(bubbleText)
                        case .capsule:
                            Text("28")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(bubbleFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(bubbleBorder, lineWidth: 0.8))
                        case .stamp:
                            Text("28")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(bubbleText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(bubbleFill.opacity(0.4), in: RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous).strokeBorder(bubbleBorder, lineWidth: 1.1))
                        case .minimal:
                            Text("28")
                                .font(.caption2.monospacedDigit().weight(.medium))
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
                        .foregroundStyle(settings.effectiveTextColor.opacity(0.75))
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

    private var liveChromePreviewCard: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: previewPalette)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(draft.name.isEmpty ? "我的书房" : draft.name)
                        .font(.bookSerif(size: 18, weight: .bold))
                        .foregroundStyle(previewPalette.inkPrimary)
                    Spacer()
                    StudyBadge(text: "强调色预览", palette: previewPalette)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("卡片圆角 \(Int(draft.chrome.cardCornerRadius))pt")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(previewPalette.inkPrimary)
                        Text("不透明度 \(Int(draft.chrome.cardOpacity * 100))% · 图标 \(draft.iconOverrides.count) 处定制")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(previewPalette.inkMuted)
                    }
                    Spacer()
                    HStack(spacing: 12) {
                        ThemeSlotIconView(slot: .tabBookshelf, size: 15, explicitPack: draft)
                        ThemeSlotIconView(slot: .tabDiscover, size: 15, explicitPack: draft)
                        ThemeSlotIconView(slot: .readerComments, size: 15, explicitPack: draft)
                        ThemeSlotIconView(slot: .tabSettings, size: 15, explicitPack: draft)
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
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("基础信息与基底皮肤")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(previewPalette.inkMuted)

                TextField("主题名称", text: $draft.name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(previewPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("基底风格", selection: $draft.baseSkin) {
                    ForEach(AppSkinKind.allCases) { skin in
                        Text(skin.displayName).tag(skin)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(14)
            .studyCard(previewPalette)

            VStack(spacing: 10) {
                optionalColorPickerRow(
                    title: "全局强调色",
                    hex: $draft.chrome.accentHex,
                    fallbackColor: AppSkinPalette.palette(for: draft.baseSkin, colorScheme: colorScheme).accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "画布底色",
                    hex: $draft.chrome.canvasTintHex,
                    fallbackColor: AppSkinPalette.palette(for: draft.baseSkin, colorScheme: colorScheme).canvasTop
                )
            }
            .padding(14)
            .studyCard(previewPalette)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("全局背景壁纸")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(previewPalette.inkPrimary)
                    Spacer()
                    if draft.chrome.backgroundImageFilename != nil {
                        Button("清除") {
                            ThemeAssetStore.shared.deleteImage(named: draft.chrome.backgroundImageFilename)
                            draft.chrome.backgroundImageFilename = nil
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(previewPalette.accent)
                    }
                }

                PhotosPicker(selection: $globalPhotoItem, matching: .images) {
                    Label(
                        draft.chrome.backgroundImageFilename == nil ? "从相册选择全局背景图" : "更换全局背景图",
                        systemImage: "photo.on.rectangle.angled"
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(previewPalette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(previewPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if draft.chrome.backgroundImageFilename != nil {
                    labeledSlider("背景模糊", valueText: "\(Int(draft.chrome.backgroundBlur)) pt") {
                        Slider(value: $draft.chrome.backgroundBlur, in: 0...24, step: 1)
                            .tint(previewPalette.accent)
                    }
                    labeledSlider("蒙层压暗（保可读性）", valueText: "\(Int(draft.chrome.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $draft.chrome.backgroundOverlayOpacity, in: 0.15...0.90, step: 0.05)
                            .tint(previewPalette.accent)
                    }
                }

                Divider().opacity(0.35)

                labeledSlider("卡片圆角", valueText: "\(Int(draft.chrome.cardCornerRadius)) pt") {
                    Slider(value: $draft.chrome.cardCornerRadius, in: 8...26, step: 2)
                        .tint(previewPalette.accent)
                }

                labeledSlider("卡片不透明度", valueText: "\(Int(draft.chrome.cardOpacity * 100))%") {
                    Slider(value: $draft.chrome.cardOpacity, in: 0.55...1.0, step: 0.05)
                        .tint(previewPalette.accent)
                }
            }
            .padding(14)
            .studyCard(previewPalette)
        }
    }

    // MARK: - Section 2: Reader Paper Wallpaper

    private var paperControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("阅读器正文壁纸")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(previewPalette.inkPrimary)
                Spacer()
                if draft.readerPaper.backgroundImageFilename != nil {
                    Button("清除壁纸") {
                        ThemeAssetStore.shared.deleteImage(named: draft.readerPaper.backgroundImageFilename)
                        draft.readerPaper.backgroundImageFilename = nil
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(previewPalette.accent)
                }
            }

            Text("导入时会自动压缩至 1600px 以内并常驻内存缓存，确保仿真翻页 120Hz 流畅不掉帧。")
                .font(.caption2)
                .foregroundStyle(previewPalette.inkMuted)

            PhotosPicker(selection: $readerPhotoItem, matching: .images) {
                Label(
                    draft.readerPaper.backgroundImageFilename == nil ? "从相册选择阅读纸张背景图" : "更换阅读纸张背景图",
                    systemImage: "photo.badge.plus"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(previewPalette.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(previewPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if draft.readerPaper.backgroundImageFilename != nil {
                labeledSlider("护眼蒙层浓度", valueText: "\(Int(draft.readerPaper.backgroundOverlayOpacity * 100))%") {
                    Slider(value: $draft.readerPaper.backgroundOverlayOpacity, in: 0.15...0.92, step: 0.05)
                        .tint(previewPalette.accent)
                }

                if draft.readerPaper.backgroundOverlayOpacity < 0.35 {
                    Label("蒙层过低可能影响复杂图片上的正文对比度，建议保持 45% 以上。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(previewPalette.accent)
                }
            }
        }
        .padding(14)
        .studyCard(previewPalette)
    }

    // MARK: - Section 3: Chapter Title Customization

    private var chapterTitleControls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("对齐方式")
                        .font(.subheadline)
                        .foregroundStyle(previewPalette.inkPrimary)
                    Spacer()
                    Picker("对齐", selection: $draft.chapterTitle.alignment) {
                        ForEach(ChapterTitleAlignment.allCases) { align in
                            Text(align.displayName).tag(align)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                Divider().opacity(0.35)

                Text("标题装饰风格")
                    .font(.subheadline)
                    .foregroundStyle(previewPalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(ChapterTitleDecoration.allCases) { dec in
                        let selected = (draft.chapterTitle.decoration == dec)
                        Button {
                            draft.chapterTitle.decoration = dec
                        } label: {
                            Text(dec.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? previewPalette.accent : previewPalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? previewPalette.accent.opacity(0.12) : previewPalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? previewPalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(previewPalette)

            VStack(spacing: 12) {
                labeledSlider("标题相对正文字号", valueText: "+\(Int(draft.chapterTitle.sizeDelta)) pt") {
                    Slider(value: $draft.chapterTitle.sizeDelta, in: 2...12, step: 1)
                        .tint(previewPalette.accent)
                }

                labeledSlider("标题下方留白", valueText: "\(Int(draft.chapterTitle.bottomSpacing)) pt") {
                    Slider(value: $draft.chapterTitle.bottomSpacing, in: 10...32, step: 2)
                        .tint(previewPalette.accent)
                }

                Divider().opacity(0.35)

                optionalColorPickerRow(
                    title: "标题独立文字色",
                    hex: $draft.chapterTitle.colorHex,
                    fallbackColor: settings.effectiveTextColor
                )
            }
            .padding(14)
            .studyCard(previewPalette)
        }
    }

    // MARK: - Section 4: Comment Bubble & God Comment Customization

    private var commentStyleControls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("段评气泡形态")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(previewPalette.inkPrimary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(CommentBubbleStyle.allCases) { style in
                        let selected = (draft.commentStyle.bubbleStyle == style)
                        Button {
                            draft.commentStyle.bubbleStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? previewPalette.accent : previewPalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? previewPalette.accent.opacity(0.12) : previewPalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? previewPalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if draft.commentStyle.bubbleStyle == .capsule || draft.commentStyle.bubbleStyle == .stamp {
                    labeledSlider("气泡圆角", valueText: "\(Int(draft.commentStyle.bubbleCornerRadius)) pt") {
                        Slider(value: $draft.commentStyle.bubbleCornerRadius, in: 3...12, step: 1)
                            .tint(previewPalette.accent)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(14)
            .studyCard(previewPalette)

            VStack(spacing: 10) {
                optionalColorPickerRow(
                    title: "气泡文字色",
                    hex: $draft.commentStyle.bubbleTextHex,
                    fallbackColor: previewPalette.accent
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "气泡底色",
                    hex: $draft.commentStyle.bubbleFillHex,
                    fallbackColor: previewPalette.accent.opacity(0.14)
                )
                Divider().opacity(0.35)
                optionalColorPickerRow(
                    title: "气泡边框色",
                    hex: $draft.commentStyle.bubbleBorderHex,
                    fallbackColor: previewPalette.accent.opacity(0.55)
                )
            }
            .padding(14)
            .studyCard(previewPalette)

            VStack(alignment: .leading, spacing: 10) {
                Text("神评卡片样式")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(previewPalette.inkPrimary)

                HStack(spacing: 8) {
                    ForEach(GodCommentCardStyle.allCases) { gStyle in
                        let selected = (draft.commentStyle.godCommentStyle == gStyle)
                        Button {
                            draft.commentStyle.godCommentStyle = gStyle
                        } label: {
                            Text(gStyle.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? previewPalette.accent : previewPalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? previewPalette.accent.opacity(0.12) : previewPalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? previewPalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(previewPalette)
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
                        .foregroundStyle(previewPalette.inkPrimary)
                    Spacer()
                    if !draft.iconOverrides.isEmpty {
                        Button("重置全部") {
                            for ov in draft.iconOverrides.values {
                                ThemeAssetStore.shared.deleteImage(named: ov.imageFilename)
                            }
                            draft.iconOverrides = [:]
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(previewPalette.accent)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(ThemeIconPackPreset.allCases) { preset in
                        Button {
                            draft.iconOverrides = preset.overrides()
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(previewPalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(previewPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(previewPalette.cardBorder, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .studyCard(previewPalette)

            // Per-slot icon customization grouped by screen region
            ForEach(ThemeIconGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.rawValue)
                        .font(.bookSerif(size: 14.5, weight: .semibold))
                        .foregroundStyle(previewPalette.inkSecondary)
                        .padding(.leading, 4)

                    VStack(spacing: 0) {
                        let slots = ThemeIconSlot.slots(in: group)
                        ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                            let isCustomized = (draft.iconOverrides[slot.rawValue] != nil)
                            Button {
                                editingIconSlot = slot
                            } label: {
                                HStack(spacing: 12) {
                                    ThemeSlotIconView(slot: slot, size: 16, weight: .semibold, explicitPack: draft)
                                        .foregroundStyle(previewPalette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(previewPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(slot.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(previewPalette.inkPrimary)
                                        Text(iconOverrideSubtitle(for: slot))
                                            .font(.caption2)
                                            .foregroundStyle(previewPalette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if isCustomized {
                                        StudyBadge(text: "已定制", palette: previewPalette)
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(previewPalette.inkMuted)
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
                    .studyCard(previewPalette)
                }
            }
        }
    }

    private func iconOverrideSubtitle(for slot: ThemeIconSlot) -> String {
        guard let ov = draft.iconOverrides[slot.rawValue] else {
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
                    .foregroundStyle(previewPalette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(previewPalette.inkSecondary)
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
                .foregroundStyle(previewPalette.inkPrimary)

            if hex.wrappedValue != nil {
                Button("还原") {
                    hex.wrappedValue = nil
                }
                .font(.caption)
                .foregroundStyle(previewPalette.accent)
                .buttonStyle(.plain)
            }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem?, forReader: Bool) async {
        guard let item else { return }
        photoError = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let filename = try ThemeAssetStore.shared.saveImage(from: data)
            if forReader {
                ThemeAssetStore.shared.deleteImage(named: draft.readerPaper.backgroundImageFilename)
                draft.readerPaper.backgroundImageFilename = filename
            } else {
                ThemeAssetStore.shared.deleteImage(named: draft.chrome.backgroundImageFilename)
                draft.chrome.backgroundImageFilename = filename
            }
        } catch {
            photoError = "背景图处理失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Per-Slot Icon Picker Sheet

private struct IconSlotPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let slot: ThemeIconSlot
    let palette: AppSkinPalette
    let currentOverride: ThemeIconOverride?
    let onApply: (ThemeIconOverride?) -> Void

    @State private var selectedSymbol: String
    @State private var customImageFilename: String?
    @State private var useOriginalColors: Bool
    @State private var photoItem: PhotosPickerItem?
    @State private var errorMsg: String?

    init(
        slot: ThemeIconSlot,
        palette: AppSkinPalette,
        currentOverride: ThemeIconOverride?,
        onApply: @escaping (ThemeIconOverride?) -> Void
    ) {
        self.slot = slot
        self.palette = palette
        self.currentOverride = currentOverride
        self.onApply = onApply
        _selectedSymbol = State(initialValue: currentOverride?.symbolName ?? slot.defaultSymbol)
        _customImageFilename = State(initialValue: currentOverride?.imageFilename)
        _useOriginalColors = State(initialValue: currentOverride?.useOriginalColors ?? false)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Live Preview Tile
                    HStack(spacing: 14) {
                        Group {
                            if let img = ThemeAssetStore.shared.image(named: customImageFilename) {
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
                                customImageFilename == nil ? "选择自定义图标图片" : "更换图标图片",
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
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onChange(of: photoItem) { _, item in
                Task { await loadIconPhoto(item) }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func applyCurrent() {
        if let customImageFilename {
            onApply(ThemeIconOverride(symbolName: nil, imageFilename: customImageFilename, useOriginalColors: useOriginalColors))
        } else if selectedSymbol == slot.defaultSymbol {
            onApply(nil)
        } else {
            onApply(ThemeIconOverride(symbolName: selectedSymbol, imageFilename: nil, useOriginalColors: false))
        }
    }

    private func loadIconPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        errorMsg = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let saved = try ThemeAssetStore.shared.saveIconImage(from: data)
            customImageFilename = saved
            useOriginalColors = true
            applyCurrent()
        } catch {
            errorMsg = "图标保存失败：\(error.localizedDescription)"
        }
    }
}
