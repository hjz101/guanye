import PhotosUI
import SwiftUI
import UIKit

// MARK: - Shared Liquid Glass Directory Components

/// Reusable grouped Liquid Glass card container shared across all Theme directory & subpages.
struct ThemeDirectoryGroupCard<Content: View>: View {
    let palette: AppSkinPalette
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .groupedStudyCard(palette)
    }
}

/// Reusable 44pt+ Apple-style directory row with consistent Liquid Glass icon badge & summary.
/// Supports both customizable `ThemeIconSlot` and plain SF Symbol fallback.
struct ThemeDirectoryNavRow: View {
    let palette: AppSkinPalette
    let slot: ThemeIconSlot?
    let systemImage: String
    let title: String
    var summary: String? = nil
    var accentSummary: Bool = false

    init(
        palette: AppSkinPalette,
        slot: ThemeIconSlot,
        title: String,
        summary: String? = nil,
        accentSummary: Bool = false
    ) {
        self.palette = palette
        self.slot = slot
        self.systemImage = slot.defaultSymbol
        self.title = title
        self.summary = summary
        self.accentSummary = accentSummary
    }

    init(
        palette: AppSkinPalette,
        systemImage: String,
        title: String,
        summary: String? = nil,
        accentSummary: Bool = false
    ) {
        self.palette = palette
        self.slot = nil
        self.systemImage = systemImage
        self.title = title
        self.summary = summary
        self.accentSummary = accentSummary
    }

    var body: some View {
        HStack(spacing: 12) {
            if let slot {
                SettingsThemedIconBadge(slot: slot, palette: palette)
            } else {
                ThemedSymbolIconBadge(systemImage: systemImage, palette: palette)
            }

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.settingsTitleColor)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption.weight(accentSummary ? .semibold : .regular))
                    .foregroundStyle(accentSummary ? palette.accent : palette.settingsSubtitleColor)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.settingsSubtitleColor.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// Reusable labeled slider row used uniformly across every theme subpage.
/// Uses local drag state so thumb tracking stays 120Hz while coalescing model updates and flushing on release.
struct ThemeSubpageSliderRow: View {
    let palette: AppSkinPalette
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil

    @State private var draftValue: Double
    @State private var isEditing = false

    init(
        palette: AppSkinPalette,
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self.palette = palette
        self.title = title
        self.valueText = valueText
        self._value = value
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
        let clamped = min(max(value.wrappedValue, range.lowerBound), range.upperBound)
        self._draftValue = State(initialValue: clamped)
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { draftValue },
            set: { newVal in
                draftValue = newVal
                value = newVal
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .contentTransition(.numericText())
                    .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.9), value: valueText)
            }
            if let step {
                Slider(value: sliderBinding, in: range, step: step) { editing in
                    isEditing = editing
                    onEditingChanged?(editing)
                }
                .tint(palette.accent)
            } else {
                Slider(value: sliderBinding, in: range) { editing in
                    isEditing = editing
                    onEditingChanged?(editing)
                }
                .tint(palette.accent)
            }
        }
        .transaction { txn in
            // Prevent parent implicit animations from fighting direct 120Hz slider thumb tracking.
            if isEditing { txn.animation = nil }
        }
        .onChange(of: value) { _, newValue in
            guard !isEditing else { return }
            let clamped = min(max(newValue, range.lowerBound), range.upperBound)
            if abs(draftValue - clamped) > 0.0001 {
                draftValue = clamped
            }
        }
    }
}

/// Unified mutation helper for dedicated theme subpages: edits the active custom pack in place,
/// or transparently forks a built-in pack into an editable custom copy on first customization.
@MainActor
enum ThemeSubpagePackMutator {
    @discardableResult
    static func mutateEffectivePack(
        themeManager: ThemeManager,
        colorScheme: ColorScheme,
        deferDiskWrite: Bool = false,
        _ edit: (inout ThemePack) -> Void
    ) -> ThemePack? {
        var target = themeManager.effectivePack(for: colorScheme)
        if target.isBuiltIn {
            guard let forked = try? themeManager.duplicatePack(
                target,
                name: "\(target.name) · 自定义",
                activateGlobal: false
            ) else { return nil }
            if themeManager.autoSwitchDayNightPacks {
                let isNight = (colorScheme == .dark)
                if isNight {
                    themeManager.nightPackID = forked.id
                } else {
                    themeManager.dayPackID = forked.id
                }
            } else {
                themeManager.selectPack(forked.id)
            }
            target = forked
        }
        edit(&target)
        _ = themeManager.updatePack(target, pruneOrphans: false, deferDiskWrite: deferDiskWrite)
        return target
    }

    /// Mutates the effective *reader* pack (respecting a dedicated reader theme if active,
    /// otherwise falling back to `mutateEffectivePack`), transparently forking built-in packs.
    @discardableResult
    static func mutateEffectiveReaderPack(
        themeManager: ThemeManager,
        colorScheme: ColorScheme,
        deferDiskWrite: Bool = false,
        _ edit: (inout ThemePack) -> Void
    ) -> ThemePack? {
        guard themeManager.readerPackID != nil else {
            return mutateEffectivePack(
                themeManager: themeManager,
                colorScheme: colorScheme,
                deferDiskWrite: deferDiskWrite,
                edit
            )
        }
        var target = themeManager.effectiveReaderPack(for: colorScheme)
        if target.isBuiltIn {
            guard let forked = try? themeManager.duplicatePack(
                target,
                name: "\(target.name) · 自定义",
                activateGlobal: false
            ) else { return nil }
            themeManager.selectReaderPack(forked.id)
            target = forked
        }
        edit(&target)
        _ = themeManager.updatePack(target, pruneOrphans: false, deferDiskWrite: deferDiskWrite)
        return target
    }

    static func flush(themeManager: ThemeManager) {
        themeManager.flushPendingPackPersistence()
    }
}

// MARK: - Top Live Dual-Screen Hero Card (Entry Point into Scheme D Canvas)

struct ThemeDirectoryHeroCard: View {
    let pack: ThemePack
    let palette: AppSkinPalette
    let isDark: Bool
    let isDualDayNightEnabled: Bool
    let hasDedicatedReaderPack: Bool
    let onOpenCanvas: () -> Void
    let onOpenFullscreenPreview: () -> Void

    var body: some View {
        let previewPalette = AppSkinPalette.palette(for: pack, colorScheme: isDark ? .dark : .light)
        let paperBg = pack.readerPaper.linkPaperColors
            ? (isDark ? (pack.readerPaper.darkBackgroundHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? previewPalette.canvasTop)
                      : (pack.readerPaper.lightBackgroundHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? previewPalette.canvasTop))
            : previewPalette.canvasTop
        let paperInk = pack.readerPaper.linkPaperColors
            ? (isDark ? (pack.readerPaper.darkTextHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? previewPalette.inkPrimary)
                      : (pack.readerPaper.lightTextHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? previewPalette.inkPrimary))
            : previewPalette.inkPrimary

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(pack.name)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text(isDark ? "夜间" : "日间")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                    }
                    Text(
                        isDualDayNightEnabled
                        ? "日/夜独立双主题已启用\(hasDedicatedReaderPack ? " · 阅读独立中" : "")"
                        : (pack.tagline.isEmpty ? "点按下方画布进入「点哪改哪」直觉工坊" : pack.tagline)
                    )
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: onOpenCanvas) {
                    Label("画布直改", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(StudyCardPressStyle())
            }

            // Dual Mini Specimen (Reader + Bookshelf) — tapping directly enters Scheme D Canvas
            HStack(spacing: 10) {
                // Reader mini card
                VStack(alignment: .leading, spacing: 6) {
                    Text("第十二章 · 暮色")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(paperInk)
                        .lineLimit(1)
                    Rectangle()
                        .fill(previewPalette.accent.opacity(0.65))
                        .frame(width: 28, height: 2)
                    Text("立秋后的长安城，檐下风灯轻晃，翻开书页即是另一个世界。")
                        .font(.system(size: 11))
                        .foregroundStyle(paperInk.opacity(0.86))
                        .lineLimit(3)
                    Spacer(minLength: 0)
                    HStack {
                        Text("本章说")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(previewPalette.accent)
                        Spacer()
                        Text("18")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(previewPalette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(previewPalette.accent.opacity(0.15), in: Capsule())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(previewPalette.cardSurface.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 116, maxHeight: 116, alignment: .topLeading)
                .background(paperBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(previewPalette.cardBorder, lineWidth: 0.7)
                )

                // Bookshelf mini card
                VStack(alignment: .leading, spacing: 6) {
                    Text("书架")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(previewPalette.inkPrimary)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                        ForEach(0..<4, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(idx == 0 ? previewPalette.accent.opacity(0.72) : previewPalette.cardSurface.opacity(0.92))
                                .frame(height: 28)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(previewPalette.cardBorder, lineWidth: 0.5)
                                )
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        ForEach([ThemeIconSlot.tabBookshelf, .tabDiscover, .tabAICompanion, .tabJournal, .tabSettings], id: \.rawValue) { slot in
                            ThemeSlotIconView(slot: slot, size: 10, explicitPack: pack)
                                .foregroundStyle(slot == .tabBookshelf ? previewPalette.accent : previewPalette.inkMuted)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(previewPalette.cardSurface.opacity(0.85), in: Capsule())
                }
                .padding(9)
                .frame(width: 112, height: 116, alignment: .topLeading)
                .background {
                    ZStack {
                        previewPalette.canvasTop
                        if pack.chrome.canvasGlowIntensity > 0.01 {
                            RadialGradient(
                                colors: [previewPalette.accent.opacity(pack.chrome.canvasGlowIntensity * 0.35), Color.clear],
                                center: .topTrailing,
                                startRadius: 4,
                                endRadius: 90
                            )
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(previewPalette.cardBorder, lineWidth: 0.7)
                )
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenCanvas)
            .contextMenu {
                Button("进入直觉画布编辑", systemImage: "sparkles", action: onOpenCanvas)
                Button("全屏阅读实景预览", systemImage: "arrow.up.left.and.arrow.down.right", action: onOpenFullscreenPreview)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}

// MARK: - Shared Theme Editor Sections (Unified for ThemeSubpages & ThemeEditorView)

/// Unified blur / readability overlay / optional top-glow sliders so subpages and canvas editor share exact ranges.
struct ThemeBackdropBlurAndOverlaySection: View {
    let palette: AppSkinPalette
    var glowIntensity: Binding<Double>? = nil
    @Binding var blur: Double
    @Binding var overlayOpacity: Double
    var onEditingChanged: ((Bool) -> Void)? = nil

    static let blurRange: ClosedRange<Double> = 0...32
    static let overlayRange: ClosedRange<Double> = 0...0.95

    var body: some View {
        VStack(spacing: 14) {
            if let glowIntensity {
                ThemeSubpageSliderRow(
                    palette: palette,
                    title: "顶部混色光晕（零图也通透）",
                    valueText: "\(Int((glowIntensity.wrappedValue * 100).rounded()))%",
                    value: glowIntensity,
                    range: 0...1,
                    onEditingChanged: onEditingChanged
                )
                Divider().opacity(0.28)
            }
            ThemeSubpageSliderRow(
                palette: palette,
                title: "壁纸高斯模糊",
                valueText: "\(Int(blur.rounded())) pt",
                value: $blur,
                range: Self.blurRange,
                step: 1,
                onEditingChanged: onEditingChanged
            )
            Divider().opacity(0.28)
            ThemeSubpageSliderRow(
                palette: palette,
                title: "可读性遮罩浓度",
                valueText: "\(Int((overlayOpacity * 100).rounded()))%",
                value: $overlayOpacity,
                range: Self.overlayRange,
                onEditingChanged: onEditingChanged
            )
        }
    }
}

/// Unified card geometry sliders (and optional Liquid Glass material picker) with single source-of-truth ranges.
struct ThemeCardGeometryControls: View {
    let palette: AppSkinPalette
    var glassStyle: Binding<LiquidGlassMaterialStyle>? = nil
    @Binding var cardCornerRadius: Double
    @Binding var cardOpacity: Double
    var onEditingChanged: ((Bool) -> Void)? = nil

    static let cornerRadiusRange: ClosedRange<Double> = 8...30
    static let opacityRange: ClosedRange<Double> = 0.0...1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let glassStyle {
                Picker("玻璃材质", selection: glassStyle) {
                    ForEach(LiquidGlassMaterialStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            ThemeSubpageSliderRow(
                palette: palette,
                title: "卡片圆角",
                valueText: "\(Int(cardCornerRadius.rounded())) pt",
                value: $cardCornerRadius,
                range: Self.cornerRadiusRange,
                step: 1,
                onEditingChanged: onEditingChanged
            )

            ThemeSubpageSliderRow(
                palette: palette,
                title: "卡片不透明度",
                valueText: "\(Int((cardOpacity * 100).rounded()))%",
                value: $cardOpacity,
                range: Self.opacityRange,
                onEditingChanged: onEditingChanged
            )
        }
    }
}

/// Unified interface title font & list density pickers shared by Bookshelf subpage and Canvas editor.
struct ThemeTitleAndDensityControls: View {
    let palette: AppSkinPalette
    @Binding var titleFontStyle: ThemeTitleFontStyle
    @Binding var listDensity: ThemeListDensity

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("界面标题字体风格")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Picker("标题字体", selection: $titleFontStyle) {
                    ForEach(ThemeTitleFontStyle.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("列表行高密度")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Picker("列表密度", selection: $listDensity) {
                    ForEach(ThemeListDensity.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

/// Unified default cover pool editor with async thumbnail decoding (eliminates sync UIImage reads in ThemeEditorView).
struct ThemeDefaultCoverPoolControls: View {
    let palette: AppSkinPalette
    let assetStore: ThemeAssetStore
    let lightFilenames: [String]
    let darkFilenames: [String]
    @Binding var forceDefaultCover: Bool
    @Binding var lightPhotoItem: PhotosPickerItem?
    @Binding var darkPhotoItem: PhotosPickerItem?
    let onClearAll: () -> Void
    let onRemove: (_ index: Int, _ isDark: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("默认封面池（按书名稳定分配）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Text("支持浅/深色独立封面池，自动按书名哈希分配")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                if !lightFilenames.isEmpty || !darkFilenames.isEmpty {
                    Button("清空", action: onClearAll)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.destructiveInk)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $lightPhotoItem, matching: .images) {
                    Label("添加浅色封面 (\(lightFilenames.count))", systemImage: "sun.max")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                PhotosPicker(selection: $darkPhotoItem, matching: .images) {
                    Label("添加深色封面 (\(darkFilenames.count))", systemImage: "moon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }

            if !lightFilenames.isEmpty {
                thumbnailStrip(title: "浅色封面池", filenames: lightFilenames, isDark: false)
            }
            if !darkFilenames.isEmpty {
                thumbnailStrip(title: "深色封面池", filenames: darkFilenames, isDark: true)
            }

            Divider().opacity(0.28)

            Toggle(isOn: $forceDefaultCover) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("强制覆盖已有封面")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("关闭时仅用于无封面的本地/在线书籍")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)
        }
    }

    private func thumbnailStrip(title: String, filenames: [String], isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(filenames.enumerated()), id: \.offset) { idx, name in
                        ZStack(alignment: .topTrailing) {
                            ThemeAssetThumbnailView(
                                filename: name,
                                assetStore: assetStore,
                                maxPixelSize: 160,
                                contentMode: .fill,
                                placeholderColor: palette.cardElevated
                            )
                            .frame(width: 48, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Button {
                                onRemove(idx, isDark)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.destructiveInk)
                                    .background(Circle().fill(palette.cardSurface))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.trailing, 6)
            }
        }
    }
}
