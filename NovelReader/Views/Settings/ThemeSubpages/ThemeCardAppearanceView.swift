import PhotosUI
import SwiftUI

/// Dedicated Card Background & Glass subpage featuring a live single-card preview,
/// mutually-exclusive 3-way background selector (Solid Glass / Tiled Texture / Nine-Slice .9),
/// glass material, corner ornament SVG, and icon badge style.
struct ThemeCardAppearanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var texturePhotoItem: PhotosPickerItem?
    @State private var showNineSliceEditor = false
    @State private var notice: String?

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
                }

                AnyView(liveCardPreview)
                AnyView(exclusiveModeCard)
                AnyView(glassAndRadiusCard)
                AnyView(ornamentAndBadgeCard)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("卡片背景与九宫格")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: texturePhotoItem) { _, item in importTexture(item) }
        .sheet(isPresented: $showNineSliceEditor) {
            let binding = Binding<CardNineSliceConfig>(
                get: { activePack.chrome.settingsCard.nineSlice ?? CardNineSliceConfig(isEnabled: true) },
                set: { newVal in
                    ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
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
    }

    private var liveCardPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实时卡片预览")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            VStack(spacing: 0) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsTheme,
                    title: "外观与自定义主题",
                    badge: cardConfig.visualBackgroundMode.displayName,
                    accentBadge: true
                )
                Divider().opacity(0.28).padding(.leading, 44)
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsSources,
                    title: "开源书源 3.0",
                    badge: "预览样式"
                )
            }
            .groupedStudyCard(palette)
        }
    }

    private var exclusiveModeCard: some View {
        let modeBinding = Binding<SettingsCardThemeConfig.VisualBackgroundMode>(
            get: { cardConfig.visualBackgroundMode },
            set: { newMode in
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

            switch cardConfig.visualBackgroundMode {
            case .glass:
                Text("使用 iOS 27 原生液态玻璃与语义表面令牌，清晰干净、无图片遮挡。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)

            case .texture:
                HStack(spacing: 10) {
                    PhotosPicker(selection: $texturePhotoItem, matching: .images) {
                        Label(cardConfig.backgroundImageFilename == nil ? "选择底纹图" : "更换底纹图", systemImage: "photo")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if cardConfig.backgroundImageFilename != nil {
                        Button("清除") {
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.backgroundImageFilename = nil
                            }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.destructiveInk)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }

                ThemeSubpageSliderRow(
                    palette: palette,
                    title: "底纹不透明度",
                    valueText: "\(Int((cardConfig.backgroundImageOpacity * 100).rounded()))%",
                    value: Binding(
                        get: { cardConfig.backgroundImageOpacity },
                        set: { val in
                            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                pack.chrome.settingsCard.backgroundImageOpacity = val
                            }
                        }
                    ),
                    range: 0.05...0.75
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
            get: { activePack.chrome.cardCornerRadius },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.cardCornerRadius = val
                }
            }
        )
        let opacityBinding = Binding<Double>(
            get: { activePack.chrome.cardOpacity },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.cardOpacity = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            Text("液态玻璃与几何圆角")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("玻璃材质", selection: glassBinding) {
                ForEach(LiquidGlassMaterialStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)

            ThemeSubpageSliderRow(
                palette: palette,
                title: "卡片圆角",
                valueText: "\(Int(activePack.chrome.cardCornerRadius.rounded())) pt",
                value: radiusBinding,
                range: 8...30,
                step: 1
            )

            ThemeSubpageSliderRow(
                palette: palette,
                title: "卡片不透明度",
                valueText: "\(Int((activePack.chrome.cardOpacity * 100).rounded()))%",
                value: opacityBinding,
                range: 0.45...1.0
            )
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var ornamentAndBadgeCard: some View {
        let badgeBinding = Binding<SettingsIconBadgeStyle>(
            get: { cardConfig.iconBadgeStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.settingsCard.iconBadgeStyle = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("角花纹饰与图标底座")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("图标底座", selection: badgeBinding) {
                ForEach(SettingsIconBadgeStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ornamentPill(title: "无角花", xml: nil)
                    ForEach(SettingsCardThemeConfig.starterCornerSVGs, id: \.name) { item in
                        ornamentPill(title: item.name, xml: item.xml)
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func ornamentPill(title: String, xml: String?) -> some View {
        let isActive = (cardConfig.decorationSVG == xml) || (xml == nil && (cardConfig.decorationSVG?.isEmpty ?? true))
        return Button {
            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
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
