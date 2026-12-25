import PhotosUI
import SwiftUI

/// Dedicated Card Background & Glass subpage featuring a live single-card preview,
/// mutually-exclusive 3-way background selector (Solid Glass / Tiled Texture / Nine-Slice .9),
/// glass material, corner ornament SVG, and icon badge style.
struct ThemeCardAppearanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private enum CSSEditorTarget: String, Identifiable {
        case ornament
        case iconBadge
        var id: String { rawValue }
    }

    private struct LibraryPickerTarget: Identifiable {
        let id = UUID()
        let kind: ThemeAssetKind
        let title: String
        let apply: (ThemeLibraryAsset) -> Void
    }

    @State private var texturePhotoItem: PhotosPickerItem?
    @State private var selectedMode: SettingsCardThemeConfig.VisualBackgroundMode?
    @State private var showNineSliceEditor = false
    @State private var cssEditorTarget: CSSEditorTarget?
    @State private var libraryPickerTarget: LibraryPickerTarget?
    @State private var notice: String?
    // Local drag drafts keep slider tracking at locked 120Hz by previewing locally without
    // invalidating global `ThemeManager` on every drag tick; committed once on release.
    @State private var dragCornerRadius: Double?
    @State private var dragCardOpacity: Double?
    @State private var dragTextureOpacity: Double?

    private var displayedBackgroundMode: SettingsCardThemeConfig.VisualBackgroundMode {
        selectedMode ?? cardConfig.visualBackgroundMode
    }

    private var effectiveCornerRadius: Double {
        dragCornerRadius ?? activePack.chrome.cardCornerRadius
    }

    private var effectiveCardOpacity: Double {
        dragCardOpacity ?? activePack.chrome.cardOpacity
    }

    private var effectiveTextureOpacity: Double {
        dragTextureOpacity ?? cardConfig.backgroundImageOpacity
    }

    private var previewPalette: AppSkinPalette {
        guard dragCornerRadius != nil || dragCardOpacity != nil || dragTextureOpacity != nil else {
            return palette
        }
        var draftPack = activePack
        draftPack.chrome.cardCornerRadius = effectiveCornerRadius
        draftPack.chrome.cardOpacity = effectiveCardOpacity
        draftPack.chrome.settingsCard.backgroundImageOpacity = effectiveTextureOpacity
        return AppSkinPalette.palette(for: draftPack, colorScheme: colorScheme)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var cardConfig: SettingsCardThemeConfig {
        activePack.chrome.settingsCard
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice {
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .groupedStudyCard(palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                AnyView(liveCardPreview)
                AnyView(exclusiveModeCard)
                AnyView(glassAndRadiusCard)
                AnyView(ornamentAndBadgeCard)
            }
            .animation(AppMotion.snappy, value: notice)
            .animation(AppMotion.snappy, value: displayedBackgroundMode)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 44)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("卡片背景与九宫格")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onChange(of: activePack.id) { _, _ in
            selectedMode = nil
            dragCornerRadius = nil
            dragCardOpacity = nil
            dragTextureOpacity = nil
        }
        .onDisappear {
            commitDragDraftsIfNeeded()
            ThemeSubpagePackMutator.flush(themeManager: themeManager)
        }
        .onChange(of: texturePhotoItem) { _, item in importTexture(item) }
        .sheet(isPresented: $showNineSliceEditor) {
            let binding = Binding<CardNineSliceConfig>(
                get: { activePack.chrome.settingsCard.nineSlice ?? CardNineSliceConfig(isEnabled: true) },
                set: { newVal in
                    ThemeSubpagePackMutator.mutateEffectivePack(
                        themeManager: themeManager,
                        colorScheme: colorScheme,
                        deferDiskWrite: true
                    ) { pack in
                        pack.chrome.settingsCard.nineSlice = newVal.hasAnyImage || newVal.isEnabled ? newVal : nil
                        if newVal.isEnabled {
                            pack.chrome.settingsCard.backgroundImageFilename = nil
                        }
                    }
                }
            )
            CardNineSliceEditorSheet(
                config: binding,
                palette: palette,
                assetStore: themeManager.assetStore
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $cssEditorTarget) { target in
            CardElementCSSEditorSheet(
                title: target == .ornament ? "角花纹饰 CSS" : "图标底座 CSS",
                placeholder: target == .ornament
                    ? ".card-ornament { width: 20px; height: 20px; border-top: 2px solid var(--accent); border-right: 2px solid var(--accent); }"
                    : ".icon-badge { background: linear-gradient(135deg, var(--accent), transparent); border-radius: 10px; color: #FFFFFF; }",
                initialCSS: target == .ornament ? (cardConfig.ornamentCSS ?? "") : (cardConfig.iconBadgeCSS ?? ""),
                presets: target == .ornament ? SettingsCardThemeConfig.starterOrnamentCSS : SettingsCardThemeConfig.starterIconBadgeCSS,
                palette: palette,
                themeName: activePack.name,
                onApply: { newCSS in
                    let trimmed = newCSS.trimmingCharacters(in: .whitespacesAndNewlines)
                    ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                        if target == .ornament {
                            pack.chrome.settingsCard.ornamentCSS = trimmed.isEmpty ? nil : trimmed
                        } else {
                            pack.chrome.settingsCard.iconBadgeCSS = trimmed.isEmpty ? nil : trimmed
                        }
                    }
                    notice = trimmed.isEmpty
                        ? (target == .ornament ? "已清除角花纹饰 CSS" : "已清除图标底座 CSS")
                        : (target == .ornament ? "已应用角花纹饰 CSS" : "已应用图标底座 CSS")
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $libraryPickerTarget) { target in
            ThemeAssetLibraryPickerSheet(
                kind: target.kind,
                palette: palette,
                title: target.title,
                preferredCSSScope: .godComment,
                onSelect: target.apply
            )
        }
    }

    private var liveCardPreview: some View {
        let livePalette = previewPalette
        return VStack(alignment: .leading, spacing: 10) {
            Text("实时卡片预览（Bento 与分组卡片联动）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 10) {
                PorcelainHubTileLabel(
                    palette: livePalette,
                    glaze: .parchmentAmber,
                    title: "阅读与排版",
                    subtitle: displayedBackgroundMode.displayName,
                    slot: .settingsTypography,
                    trailingSymbol: "chevron.right"
                )
                PorcelainHubTileLabel(
                    palette: livePalette,
                    glaze: .celadonJade,
                    title: "书源与书库",
                    subtitle: "Bento 实时预览",
                    slot: .settingsSources,
                    trailingSymbol: "chevron.right"
                )
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                SettingsCompactRow(
                    palette: livePalette,
                    slot: .settingsTheme,
                    title: "外观与自定义主题",
                    badge: displayedBackgroundMode.displayName,
                    accentBadge: true
                )
                Divider().opacity(0.28).padding(.leading, 44)
                SettingsCompactRow(
                    palette: livePalette,
                    slot: .settingsSources,
                    title: "开源书源 3.0",
                    badge: "分组卡片样式"
                )
            }
            .groupedStudyCard(livePalette)
        }
    }

    private var exclusiveModeCard: some View {
        let modeBinding = Binding<SettingsCardThemeConfig.VisualBackgroundMode>(
            get: { displayedBackgroundMode },
            set: { newMode in
                selectedMode = newMode
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.settingsCard.setVisualBackgroundMode(newMode)
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("卡片底图模式（互斥单生效）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("不互相覆盖")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Picker("卡片底图模式", selection: modeBinding) {
                ForEach(SettingsCardThemeConfig.VisualBackgroundMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch displayedBackgroundMode {
            case .glass:
                Text("使用 iOS 27 原生液态玻璃与语义表面令牌，清晰干净、无图片遮挡。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)

            case .texture:
                let textureLabel = cardConfig.backgroundImageFilename == nil ? "相册选图" : "相册换图"
                let inkPrimary = palette.inkPrimary
                let cardElevated = palette.cardElevated
                HStack(spacing: 8) {
                    PhotosPicker(selection: $texturePhotoItem, matching: .images) {
                        Label(textureLabel, systemImage: "photo")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    Button {
                        libraryPickerTarget = LibraryPickerTarget(kind: .texture, title: "选择卡片底纹图") { asset in
                            guard let filename = asset.filename, !filename.isEmpty else { return }
                            selectedMode = .texture
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.setVisualBackgroundMode(.texture)
                                pack.chrome.settingsCard.backgroundImageFilename = filename
                            }
                            notice = "已应用底纹「\(asset.name)」"
                        }
                    } label: {
                        Label("素材库", systemImage: "square.stack.3d.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    if cardConfig.backgroundImageFilename != nil {
                        Button("清除") {
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.backgroundImageFilename = nil
                            }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.destructiveInk)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }
                if cardConfig.backgroundImageFilename == nil {
                    Text("请选择一张底纹图片后生效（未选图前暂保持液态玻璃底面）。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                ThemeSubpageSliderRow(
                    palette: palette,
                    title: "底纹不透明度",
                    valueText: "\(Int((effectiveTextureOpacity * 100).rounded()))%",
                    value: Binding(
                        get: { effectiveTextureOpacity },
                        set: { dragTextureOpacity = $0 }
                    ),
                    range: 0.05...0.75,
                    onEditingChanged: { editing in
                        if !editing { commitDragDraftsIfNeeded() }
                    }
                )

            case .nineSlice:
                Button {
                    showNineSliceEditor = true
                } label: {
                    HStack {
                        Label("配置九宫格底图与 4 向拉伸保护边", systemImage: "rectangle.split.3x3")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.primaryButtonFg.opacity(0.85))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var glassAndRadiusCard: some View {
        let glassBinding = Binding<LiquidGlassMaterialStyle>(
            get: { activePack.chrome.glassStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.glassStyle = val
                }
            }
        )
        let radiusBinding = Binding<Double>(
            get: { effectiveCornerRadius },
            set: { dragCornerRadius = $0 }
        )
        let opacityBinding = Binding<Double>(
            get: { effectiveCardOpacity },
            set: { dragCardOpacity = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            Text("液态玻璃与几何圆角")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ThemeCardGeometryControls(
                palette: palette,
                glassStyle: glassBinding,
                cardCornerRadius: radiusBinding,
                cardOpacity: opacityBinding,
                onEditingChanged: { editing in
                    if !editing { commitDragDraftsIfNeeded() }
                }
            )
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func commitDragDraftsIfNeeded() {
        guard dragCornerRadius != nil || dragCardOpacity != nil || dragTextureOpacity != nil else { return }
        let radius = dragCornerRadius
        let opacity = dragCardOpacity
        let texOpacity = dragTextureOpacity
        dragCornerRadius = nil
        dragCardOpacity = nil
        dragTextureOpacity = nil
        ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
            if let radius { pack.chrome.cardCornerRadius = radius }
            if let opacity { pack.chrome.cardOpacity = opacity }
            if let texOpacity { pack.chrome.settingsCard.backgroundImageOpacity = texOpacity }
        }
    }

    private var ornamentAndBadgeCard: some View {
        let hasBadgeCSS = !(cardConfig.iconBadgeCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasOrnamentCSS = !(cardConfig.ornamentCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasOrnamentSVG = !(cardConfig.decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        let badgeBinding = Binding<SettingsIconBadgeStyle>(
            get: { cardConfig.iconBadgeStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.settingsCard.iconBadgeStyle = val
                    pack.chrome.settingsCard.iconBadgeCSS = nil
                }
            }
        )
        let positionBinding = Binding<SettingsCardDecorationPosition>(
            get: { cardConfig.decorationPosition },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.settingsCard.decorationPosition = val
                }
            }
        )
        let displayModeBinding = Binding<SettingsCardOrnamentDisplayMode>(
            get: { cardConfig.ornamentDisplayMode },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.settingsCard.ornamentDisplayMode = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("图标底座")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if hasBadgeCSS {
                    Text("CSS 生效中")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
            }

            Picker("图标底座", selection: badgeBinding) {
                ForEach(SettingsIconBadgeStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                cssActionChip(
                    title: hasBadgeCSS ? "编辑底座 CSS" : "编写底座 CSS",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    highlighted: hasBadgeCSS
                ) {
                    cssEditorTarget = .iconBadge
                }

                cssActionChip(
                    title: "素材库 CSS",
                    systemImage: "square.stack.3d.up",
                    highlighted: false
                ) {
                    libraryPickerTarget = LibraryPickerTarget(kind: .css, title: "选择图标底座 CSS") { asset in
                        guard let css = asset.cssContent, !css.isEmpty else { return }
                        ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                            pack.chrome.settingsCard.iconBadgeCSS = css
                        }
                        notice = "已将「\(asset.name)」套用到图标底座"
                    }
                }

                if hasBadgeCSS {
                    Button("清除") {
                        ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                            pack.chrome.settingsCard.iconBadgeCSS = nil
                        }
                        notice = "已恢复默认图标底座"
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.destructiveInk)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(palette.cardElevated, in: Capsule())
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.28)

            HStack {
                Text("角花纹饰")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if hasOrnamentCSS {
                    Text("CSS 生效中")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ornamentPill(title: "无角花", xml: nil, hasOrnamentCSS: hasOrnamentCSS)
                    ForEach(SettingsCardThemeConfig.starterCornerSVGs, id: \.name) { item in
                        ornamentPill(title: item.name, xml: item.xml, hasOrnamentCSS: hasOrnamentCSS)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    cssActionChip(
                        title: hasOrnamentCSS ? "编辑角花 CSS" : "编写角花 CSS",
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        highlighted: hasOrnamentCSS
                    ) {
                        cssEditorTarget = .ornament
                    }

                    cssActionChip(
                        title: "素材库 CSS",
                        systemImage: "square.stack.3d.up",
                        highlighted: false
                    ) {
                        libraryPickerTarget = LibraryPickerTarget(kind: .css, title: "选择角花纹饰 CSS") { asset in
                            guard let css = asset.cssContent, !css.isEmpty else { return }
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.ornamentCSS = css
                            }
                            notice = "已将「\(asset.name)」套用到角花纹饰"
                        }
                    }

                    cssActionChip(
                        title: "素材库 SVG",
                        systemImage: "sparkles",
                        highlighted: false
                    ) {
                        libraryPickerTarget = LibraryPickerTarget(kind: .svg, title: "选择角花纹饰 SVG") { asset in
                            guard let xml = asset.svgContent, !xml.isEmpty else { return }
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.ornamentCSS = nil
                                pack.chrome.settingsCard.decorationSVG = xml
                            }
                            notice = "已将 SVG「\(asset.name)」套用到角花纹饰"
                        }
                    }

                    if hasOrnamentCSS {
                        Button("清除 CSS") {
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.ornamentCSS = nil
                            }
                            notice = "已清除角花纹饰 CSS"
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.destructiveInk)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(palette.cardElevated, in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }

            if hasOrnamentCSS || hasOrnamentSVG {
                Picker("角花位置", selection: positionBinding) {
                    ForEach(SettingsCardDecorationPosition.allCases) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 6) {
                    Text("角花避让模式（始终位于文字下层，不遮挡按钮与文案）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Picker("角花避让模式", selection: displayModeBinding) {
                        ForEach(SettingsCardOrnamentDisplayMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func cssActionChip(title: String, systemImage: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(highlighted ? palette.primaryButtonFg : palette.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(
                    highlighted ? palette.accent : palette.accent.opacity(0.11),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func ornamentPill(title: String, xml: String?, hasOrnamentCSS: Bool) -> some View {
        let isActive = !hasOrnamentCSS && ((cardConfig.decorationSVG == xml) || (xml == nil && (cardConfig.decorationSVG?.isEmpty ?? true)))
        return Button {
            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                pack.chrome.settingsCard.ornamentCSS = nil
                pack.chrome.settingsCard.decorationSVG = xml
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isActive ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(
                    isActive ? palette.accent : palette.cardElevated,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func importTexture(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            defer { texturePhotoItem = nil }
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty,
                  let saved = try? themeManager.assetStore.saveImage(from: data) else { return }
            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                pack.chrome.settingsCard.setVisualBackgroundMode(.texture)
                pack.chrome.settingsCard.backgroundImageFilename = saved
            }
            notice = "已应用新的卡片底纹"
        }
    }
}

/// Lightweight focused CSS editor sheet for card corner ornaments and icon badges,
/// supporting starter presets, CSS asset-library lookup, and saving back to the library.
private struct CardElementCSSEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let title: String
    let placeholder: String
    let initialCSS: String
    let presets: [(name: String, css: String)]
    let palette: AppSkinPalette
    let themeName: String
    let onApply: (String) -> Void

    @State private var draftCSS: String
    @State private var showLibraryPicker = false
    @State private var feedback: String?

    init(
        title: String,
        placeholder: String,
        initialCSS: String,
        presets: [(name: String, css: String)],
        palette: AppSkinPalette,
        themeName: String,
        onApply: @escaping (String) -> Void
    ) {
        self.title = title
        self.placeholder = placeholder
        self.initialCSS = initialCSS
        self.presets = presets
        self.palette = palette
        self.themeName = themeName
        self.onApply = onApply
        _draftCSS = State(initialValue: initialCSS)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let feedback {
                        Text(feedback)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("预设模板与素材库")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button {
                                    showLibraryPicker = true
                                } label: {
                                    Label("从素材库调用 CSS", systemImage: "square.stack.3d.up")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: 34)
                                        .background(palette.accent, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                ForEach(presets, id: \.name) { preset in
                                    Button(preset.name) {
                                        draftCSS = preset.css
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .padding(.horizontal, 11)
                                    .frame(minHeight: 34)
                                    .background(palette.cardElevated, in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("CSS 样式代码")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            if !draftCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button("存入素材库") {
                                    saveToLibrary()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)

                                Button("清空") {
                                    draftCSS = ""
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.destructiveInk)
                                .buttonStyle(.plain)
                            }
                        }

                        TextEditor(text: $draftCSS)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 150)
                            .padding(8)
                            .scrollContentBackground(.hidden)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                            )

                        Text("支持 var(--accent) / linear-gradient / border / border-radius / box-shadow / url(\"data:image/svg+xml,...\") 与 @media (prefers-color-scheme: dark)。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                        Text("示例：\(placeholder)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(18)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        onApply(draftCSS)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showLibraryPicker) {
                ThemeAssetLibraryPickerSheet(
                    kind: .css,
                    palette: palette,
                    title: "从素材库调用 CSS",
                    preferredCSSScope: .godComment
                ) { asset in
                    if let css = asset.cssContent, !css.isEmpty {
                        draftCSS = css
                        feedback = "已载入「\(asset.name)」"
                    }
                }
            }
        }
    }

    private func saveToLibrary() {
        let cleaned = draftCSS.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        do {
            let label = "\(themeName.isEmpty ? "主题" : themeName) · \(title)"
            _ = try themeManager.assetStore.saveLibraryCSS(name: label, rawCSS: cleaned, scope: .godComment)
            themeManager.bumpAssetLibraryRevision()
            feedback = "已存入素材库「\(label)」"
        } catch {
            feedback = error.localizedDescription
        }
    }
}
