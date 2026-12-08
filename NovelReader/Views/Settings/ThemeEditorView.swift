import PhotosUI
import SwiftUI

struct ThemeEditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(ThemeManager.self) var themeManager

    private let initialSnapshot: ThemePack
    @State var session: ThemeEditingSession
    @State private var previewMode: PreviewMode = .reader
    @State private var previewAppearance: ColorScheme?
    @State private var activeSection: EditorSection
    @State var globalPhotoItem: PhotosPickerItem?
    @State var globalDarkPhotoItem: PhotosPickerItem?
    @State var readerPhotoItem: PhotosPickerItem?
    @State var readerDarkPhotoItem: PhotosPickerItem?
    @State var editingIconSlot: ThemeIconSlot?
    @State private var photoError: String?
    @State var feedbackNotice: String?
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

    var previewIsDark: Bool {
        effectivePreviewScheme == .dark
    }

    var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: session.draft, colorScheme: effectivePreviewScheme)
    }

    var editorChromePalette: AppSkinPalette {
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
        .onChange(of: globalDarkPhotoItem) { _, item in
            importPhoto(item, target: .globalDark)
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
