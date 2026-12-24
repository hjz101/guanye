import SwiftUI

struct EyeCareSettingsView: View {
    var isEmbeddedInSheet: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @State private var eyeCare = EyeCareSettingsStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        @Bindable var eyeCare = eyeCare

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Live WYSIWYG Preview Card
                livePreviewCard

                // 2. One-Tap Quick Presets
                presetStrip

                // 3. Master Toggle & Effective Scope
                VStack(spacing: 0) {
                    Toggle(isOn: $eyeCare.isEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启护眼模式")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("统一管理冷暖色温滤镜与墨水屏显示效果")
                                .font(.caption)
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }
                    }
                    .tint(palette.accent)
                    .padding(.vertical, 8)

                    Divider().opacity(0.28)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("生效范围")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text(eyeCare.scope == .global ? "书架、发现、设置与阅读器同步生效" : "仅在正文与漫画阅读界面生效")
                                .font(.caption2)
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }

                        Spacer(minLength: 8)

                        Picker("生效范围", selection: $eyeCare.scope) {
                            ForEach(EyeCareScope.allCases) { scope in
                                Text(scope.displayName).tag(scope)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 176)
                    }
                    .padding(.vertical, 10)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .groupedStudyCard(palette)

                // 4. Color Temperature (Cool <-> Warm) & Intensity
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("冷暖色温调节")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("\(eyeCare.resolvedKelvin)K · \(eyeCare.temperatureToneLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.accent)
                        }
                        Spacer()
                        if abs(eyeCare.colorTemperature) > 0.02 {
                            Button("中性 6500K") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    eyeCare.colorTemperature = 0.0
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(spacing: 6) {
                        // Visual cool-to-warm spectrum rail
                        LinearGradient(
                            colors: [
                                Color(red: 0.62, green: 0.82, blue: 1.0),
                                Color(red: 0.96, green: 0.96, blue: 0.96),
                                Color(red: 1.0, green: 0.80, blue: 0.48),
                                Color(red: 1.0, green: 0.62, blue: 0.22)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 6)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(palette.cardBorder, lineWidth: 0.5)
                        )

                        Slider(value: $eyeCare.colorTemperature, in: -1.0...1.0, step: 0.02)
                            .tint(palette.accent)
                            .onChange(of: eyeCare.colorTemperature) { _, _ in
                                if !eyeCare.isEnabled { eyeCare.isEnabled = true }
                            }

                        HStack {
                            Text("冷白 7800K")
                            Spacer()
                            Text("自然 6500K")
                            Spacer()
                            Text("暖黄 2700K")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.settingsSubtitleColor)
                    }

                    Divider().opacity(0.28)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("滤镜浓度")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.settingsTitleColor)
                            Spacer()
                            Text("\(Int((eyeCare.tintIntensity * 100).rounded()))%")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }

                        Slider(value: $eyeCare.tintIntensity, in: 0.0...0.45, step: 0.01)
                            .tint(palette.accent)
                            .onChange(of: eyeCare.tintIntensity) { _, _ in
                                if !eyeCare.isEnabled { eyeCare.isEnabled = true }
                            }
                    }
                }
                .padding(14)
                .groupedStudyCard(palette)

                // 5. E-Ink Mode Options
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $eyeCare.eInkEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("墨水屏模式")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("全灰阶高对比渲染，模拟电子纸阅读观感")
                                .font(.caption)
                                .foregroundStyle(palette.settingsSubtitleColor)
                        }
                    }
                    .tint(palette.accent)

                    if eyeCare.eInkEnabled {
                        Divider().opacity(0.28)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("文字对比度增强")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.settingsTitleColor)
                                Spacer()
                                Text("\(Int((eyeCare.eInkContrast * 100).rounded()))%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(palette.settingsSubtitleColor)
                            }
                            Slider(value: $eyeCare.eInkContrast, in: 1.0...1.30, step: 0.02)
                                .tint(palette.accent)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))

                        Divider().opacity(0.28)

                        Toggle(isOn: $eyeCare.eInkHighContrastPaper) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("电子纸高对比正文")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.settingsTitleColor)
                                Text("正文自动切换纯哑光电子纸底与深碳墨字，屏蔽花哨壁纸")
                                    .font(.caption2)
                                    .foregroundStyle(palette.settingsSubtitleColor)
                            }
                        }
                        .tint(palette.accent)
                        .transition(.opacity.combined(with: .move(edge: .top)))

                        Divider().opacity(0.28)

                        Toggle(isOn: $eyeCare.eInkAutoFlashTransition) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("墨水屏快刷翻页")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.settingsTitleColor)
                                Text("阅读时自动使用无残影极短刷新切页，关闭后恢复原翻页方式")
                                    .font(.caption2)
                                    .foregroundStyle(palette.settingsSubtitleColor)
                            }
                        }
                        .tint(palette.accent)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(14)
                .groupedStudyCard(palette)
                .animation(AppMotion.snappy, value: eyeCare.eInkEnabled)

                // 6. Reset Action
                if eyeCare.isEnabled || eyeCare.eInkEnabled || abs(eyeCare.colorTemperature - 0.35) > 0.02 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            eyeCare.resetToDefault()
                        }
                    } label: {
                        Text("恢复默认护眼设置")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.destructiveInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .groupedStudyCard(palette)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(AppMotion.snappy, value: eyeCare.isEnabled)
            .animation(AppMotion.snappy, value: eyeCare.eInkEnabled)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .modifier(EyeCareStandaloneChromeModifier(palette: palette, isEmbeddedInSheet: isEmbeddedInSheet))
    }

    // MARK: - Subviews

    private var livePreviewCard: some View {
        let isEInkPaper = eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkHighContrastPaper
        let paperBg: Color = {
            if isEInkPaper {
                return colorScheme == .dark
                    ? Color(uiColor: UIColor(hexString: EyeCareSettingsStore.eInkDarkPaperHex) ?? .black)
                    : Color(uiColor: UIColor(hexString: EyeCareSettingsStore.eInkLightPaperHex) ?? .white)
            }
            return palette.cardSurface
        }()
        let inkColor: Color = {
            if isEInkPaper {
                return colorScheme == .dark
                    ? Color(uiColor: UIColor(hexString: EyeCareSettingsStore.eInkDarkInkHex) ?? .white)
                    : Color(uiColor: UIColor(hexString: EyeCareSettingsStore.eInkLightInkHex) ?? .black)
            }
            return palette.inkPrimary
        }()

        // Avoid double-filtering the preview when global scope already filters the whole view hierarchy.
        let needsLocalPreviewFilter = eyeCare.isEnabled && eyeCare.scope == .readerOnly

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实时阅读观感预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(inkColor.opacity(0.68))
                Spacer()
                Text(eyeCare.statusBadgeText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent, in: Capsule())
            }

            Text("第十二章 秋夜灯火")
                .font(.bookSerif(size: 17, weight: .bold))
                .foregroundStyle(inkColor)

            Text("　　长街初静，檐下纸灯轻轻摇曳。他合上手中书卷，窗外风声掠过竹影，墨字在柔和的纸面上清晰沉静，久读亦不觉刺目。")
                .font(.bookSerif(size: 14, weight: .regular))
                .foregroundStyle(inkColor.opacity(0.92))
                .lineSpacing(5)

            HStack(spacing: 8) {
                Circle().fill(palette.accent).frame(width: 10, height: 10)
                Circle().fill(Color.orange).frame(width: 10, height: 10)
                Circle().fill(Color.green).frame(width: 10, height: 10)
                Text(eyeCare.eInkEnabled ? "墨水屏已转为高对比灰阶" : "冷暖色温与滤镜浓度实时生效")
                    .font(.caption2)
                    .foregroundStyle(inkColor.opacity(0.62))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paperBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modifier(ConditionalReaderPreviewFilter(eyeCare: eyeCare, applyLocalFilter: needsLocalPreviewFilter))
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(EyeCarePreset.allCases) { preset in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            eyeCare.applyPreset(preset)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: preset.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                            Text(preset.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

private struct EyeCareStandaloneChromeModifier: ViewModifier {
    let palette: AppSkinPalette
    let isEmbeddedInSheet: Bool

    func body(content: Content) -> some View {
        if isEmbeddedInSheet {
            content
        } else {
            content
                .groupedStudyCanvas(palette)
                .navigationTitle("护眼模式")
                .navigationBarTitleDisplayMode(.inline)
                .hidesMainDock()
        }
    }
}

private struct ConditionalReaderPreviewFilter: ViewModifier {
    let eyeCare: EyeCareSettingsStore
    let applyLocalFilter: Bool

    func body(content: Content) -> some View {
        if applyLocalFilter {
            content.eyeCareDisplay(eyeCare, surface: .reader)
        } else {
            content
        }
    }
}
