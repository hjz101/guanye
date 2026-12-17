import SwiftUI
import UIKit

/// Dedicated standalone section for 「语境排版」 (Contextual Typesetting) — redesigned per Scheme 3F:
/// Live mini-book preview with Day/Night switcher + native segmented tabs ("对话样式" | "段落与热评"),
/// visual dual-card dialogue style selector with curated ink color swatches, and clean paragraph toggles.
struct ContextualTypesettingView: View {
    private enum EditorTab: String, CaseIterable, Identifiable {
        case dialogue = "对话样式"
        case paragraphs = "段落与热评"

        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    var isSheet: Bool = false

    @State private var store = ContextualTypesettingStore.shared
    @State private var selectedTab: EditorTab = .dialogue
    @State private var previewDarkOverride: Bool? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeThemePaper: ReaderPaperThemeConfig {
        themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
    }

    private var effectiveDialogueStyle: DialogueHighlightStyle {
        store.resolvedDialogueStyle(themePaper: activeThemePaper)
    }

    private var effectiveStripQuotes: Bool {
        store.resolvedStripQuotes(themePaper: activeThemePaper)
    }

    private var effectiveDialogueColorHex: String? {
        store.resolvedDialogueColorHex(themePaper: activeThemePaper)
    }

    private var effectiveEffects: ImmersiveReadingEffectsConfig {
        store.resolvedImmersiveEffects(themePaper: activeThemePaper)
    }

    private var previewIsDark: Bool {
        previewDarkOverride ?? settings.effectiveIsDark
    }

    private var previewPaperColor: Color {
        if let override = previewDarkOverride {
            let pack = themeManager.effectiveReaderPack(for: override ? .dark : .light)
            if let linked = pack.readerPaper.resolvedPaperHexPair(isDark: override),
               let ui = UIColor(hexString: linked.backgroundHex) {
                return Color(uiColor: ui)
            }
            return override ? ReaderTheme.dark.backgroundColor : ReaderTheme.paper.backgroundColor
        }
        return settings.effectiveBackgroundColor
    }

    private var previewInkColor: Color {
        if let override = previewDarkOverride {
            let pack = themeManager.effectiveReaderPack(for: override ? .dark : .light)
            if let linked = pack.readerPaper.resolvedPaperHexPair(isDark: override),
               let ui = UIColor(hexString: linked.textHex) {
                return Color(uiColor: ui)
            }
            return override ? ReaderTheme.dark.textColor : ReaderTheme.paper.textColor
        }
        return settings.effectiveTextColor
    }

    private let curatedSwatches: [(name: String, hex: String)] = [
        ("陶土", "#A84A1E"),
        ("墨褐", "#4A3A2E"),
        ("琥珀", "#B57B3A"),
        ("青瓷", "#3D7E6E"),
        ("黛蓝", "#3A5F8A"),
        ("竹青", "#4D9A55")
    ]

    var body: some View {
        Group {
            if isSheet {
                NavigationStack {
                    mainContent
                }
            } else {
                mainContent
            }
        }
    }

    private var mainContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                livePreviewCard
                tabSegmentedControl

                if selectedTab == .dialogue {
                    dialogueVisualPickerCard
                    dialogueColorSwatchCard
                } else {
                    quickPresetsStrip
                    contextualBlocksCard
                }

                themeSyncFooterCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .studyCanvas(palette)
        .navigationTitle("语境排版")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    // MARK: - 3F Live Book Preview Card with Day/Night Toggle

    private var livePreviewCard: some View {
        let isDark = previewIsDark
        let paperColor = previewPaperColor
        let inkColor = previewInkColor
        let fx = effectiveEffects

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("实时排版预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)

                Text(store.statusBadgeText(themePaper: activeThemePaper))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())

                Spacer()

                // Compact Day / Night preview switcher
                HStack(spacing: 2) {
                    previewModeChip(label: "日", active: !isDark) {
                        withAnimation(AppMotion.snappy) { previewDarkOverride = false }
                    }
                    previewModeChip(label: "夜", active: isDark) {
                        withAnimation(AppMotion.snappy) { previewDarkOverride = true }
                    }
                }
                .padding(2)
                .background(palette.cardElevated, in: Capsule())
            }

            VStack(alignment: .leading, spacing: 8) {
                if fx.sceneTransitionDividersEnabled {
                    ReaderSceneTransitionPillView(
                        label: "三日后 · 临安行在",
                        isDark: isDark,
                        accent: palette.accent,
                        inkColor: inkColor
                    )
                }

                if effectiveDialogueStyle == .liquidGlassBubbles {
                    ReaderDialogueGlassBubbleView(
                        side: .right,
                        tintHex: effectiveDialogueColorHex,
                        isDark: isDark,
                        compact: true
                    ) {
                        Text(effectiveStripQuotes ? "此事关乎大局，还望三思。" : "“此事关乎大局，还望三思。”")
                            .font(.bookSerif(size: 13))
                            .foregroundStyle(inkColor)
                    }
                    ReaderDialogueGlassBubbleView(
                        side: .left,
                        tintHex: effectiveDialogueColorHex,
                        isDark: isDark,
                        compact: true
                    ) {
                        Text(effectiveStripQuotes ? "心意已决，不必多言。" : "“心意已决，不必多言。”")
                            .font(.bookSerif(size: 13))
                            .foregroundStyle(inkColor)
                    }
                } else {
                    Text("“此事关乎大局，还望三思。”")
                        .font(.bookSerif(size: 13.5))
                        .foregroundStyle(
                            effectiveDialogueColorHex.flatMap { UIColor(hexString: $0) }.map(Color.init(uiColor:)) ?? palette.accent
                        )
                }

                if fx.thoughtBubblesEnabled {
                    ReaderThoughtGlassBubbleView(isDark: isDark, accent: palette.accent) {
                        Text(effectiveStripQuotes ? "他眼神微沉，看来此事早已另有安排。" : "（他眼神微沉，看来此事早已另有安排。）")
                            .font(.bookSerif(size: 12.5))
                            .foregroundStyle(inkColor)
                    }
                }

                if fx.systemAndLetterCardsEnabled {
                    ReaderSystemHUDGlassCardView(isDark: isDark, accent: palette.accent) {
                        Text("【系统提示】领悟新词条「观微」，洞察力 +2")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(inkColor)
                    }
                }

                if fx.poetryCardsEnabled {
                    ReaderPoetryGlassCardView(isDark: isDark, accent: palette.accent) {
                        Text("山雨欲来风满楼，孤灯夜话长安秋。")
                            .font(.bookSerif(size: 13))
                            .foregroundStyle(inkColor)
                    }
                }

                Text("檐外细雨渐密，案上残烛摇曳不定。")
                    .font(.bookSerif(size: 13))
                    .foregroundStyle(inkColor)
                    .modifier(
                        ReaderHotParagraphGlowBarModifier(
                            intensity: fx.hotParagraphGlowBarEnabled ? 0.85 : 0,
                            accent: palette.accent,
                            isDark: isDark
                        )
                    )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(paperColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.8)
            )
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private func previewModeChip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? palette.primaryButtonBg : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Segmented Control

    private var tabSegmentedControl: some View {
        HStack(spacing: 6) {
            ForEach(EditorTab.allCases) { tab in
                let selected = (selectedTab == tab)
                Button {
                    withAnimation(AppMotion.snappy) {
                        selectedTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            selected ? palette.primaryButtonBg : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Tab 1: Visual Dual-Card Dialogue Picker + Ink Swatches

    private var dialogueVisualPickerCard: some View {
        let isGlassBubbles = (effectiveDialogueStyle == .liquidGlassBubbles)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ForEach(DialogueHighlightStyle.allCases) { style in
                    let selected = (effectiveDialogueStyle == style)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            store.beginOverrideIfNeeded(from: activeThemePaper)
                            store.dialogueHighlightStyle = style
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            // Miniature visual schematic
                            dialogueStyleThumbnail(style: style)
                                .frame(height: 68)
                                .frame(maxWidth: .infinity)
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(style.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                                Text(style == .liquidGlassBubbles ? "左右气泡 · 剧场对话" : "高亮着色 · 沉浸纯读")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .padding(12)
                        .background(
                            selected ? palette.accent.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 1.5 : 0.8)
                        )
                    }
                    .buttonStyle(StudyCardPressStyle())
                }
            }

            if isGlassBubbles {
                Divider().opacity(0.25)
                Toggle("气泡内隐藏首尾引号", isOn: Binding(
                    get: { effectiveStripQuotes },
                    set: { newVal in
                        store.beginOverrideIfNeeded(from: activeThemePaper)
                        store.dialogueBubbleStripQuotes = newVal
                    }
                ))
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    @ViewBuilder
    private func dialogueStyleThumbnail(style: DialogueHighlightStyle) -> some View {
        let tint = effectiveDialogueColorHex.flatMap { UIColor(hexString: $0) }.map(Color.init(uiColor:)) ?? palette.accent
        if style == .liquidGlassBubbles {
            VStack(spacing: 7) {
                HStack {
                    Spacer(minLength: 20)
                    Capsule()
                        .fill(tint.opacity(0.85))
                        .frame(height: 15)
                }
                HStack {
                    Capsule()
                        .fill(palette.inkMuted.opacity(0.28))
                        .frame(height: 15)
                    Spacer(minLength: 24)
                }
                HStack {
                    Spacer(minLength: 30)
                    Capsule()
                        .fill(tint.opacity(0.65))
                        .frame(height: 15)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Capsule()
                    .fill(tint.opacity(0.88))
                    .frame(width: 96, height: 8)
                Capsule()
                    .fill(palette.inkMuted.opacity(0.32))
                    .frame(maxWidth: .infinity)
                    .frame(height: 7)
                Capsule()
                    .fill(tint.opacity(0.65))
                    .frame(width: 78, height: 8)
                Capsule()
                    .fill(palette.inkMuted.opacity(0.24))
                    .frame(width: 110, height: 7)
            }
        }
    }

    private var dialogueColorSwatchCard: some View {
        let isGlassBubbles = (effectiveDialogueStyle == .liquidGlassBubbles)
        let colorBinding = Binding<Color>(
            get: {
                if let hex = effectiveDialogueColorHex, let ui = UIColor(hexString: hex) {
                    return Color(uiColor: ui)
                }
                return palette.accent
            },
            set: { newColor in
                store.beginOverrideIfNeeded(from: activeThemePaper)
                store.dialogueColorHex = UIColor(newColor).hexString
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isGlassBubbles ? "右侧气泡玻璃染色" : "对话高亮颜色")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if effectiveDialogueColorHex != nil {
                    Button("恢复默认") {
                        withAnimation(AppMotion.snappy) {
                            store.beginOverrideIfNeeded(from: activeThemePaper)
                            store.dialogueColorHex = nil
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                ForEach(curatedSwatches, id: \.hex) { swatch in
                    let isSelected = effectiveDialogueColorHex?.uppercased() == swatch.hex.uppercased()
                    let swatchColor = UIColor(hexString: swatch.hex).map(Color.init(uiColor:)) ?? palette.accent
                    Button {
                        withAnimation(AppMotion.snappy) {
                            store.beginOverrideIfNeeded(from: activeThemePaper)
                            store.dialogueColorHex = swatch.hex
                        }
                    } label: {
                        Circle()
                            .fill(swatchColor)
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.9), lineWidth: isSelected ? 2.2 : 0)
                                    .padding(2)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(swatchColor, lineWidth: isSelected ? 2 : 0)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                }

                Spacer(minLength: 4)

                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    // MARK: - Tab 2: Quick Presets & Contextual Paragraph Toggles

    private var quickPresetsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                presetPill(title: "一键全开", icon: "sparkles", accent: true) {
                    applyPreset(dialogue: .liquidGlassBubbles, effects: .allOn)
                }
                presetPill(title: "对话剧场", icon: "bubble.left.and.bubble.right") {
                    applyPreset(
                        dialogue: .liquidGlassBubbles,
                        effects: ImmersiveReadingEffectsConfig(
                            thoughtBubblesEnabled: true,
                            systemAndLetterCardsEnabled: false,
                            poetryCardsEnabled: false,
                            sceneTransitionDividersEnabled: true,
                            hotParagraphGlowBarEnabled: true
                        )
                    )
                }
                presetPill(title: "古典雅读", icon: "scroll") {
                    applyPreset(
                        dialogue: .textColor,
                        effects: ImmersiveReadingEffectsConfig(
                            thoughtBubblesEnabled: false,
                            systemAndLetterCardsEnabled: true,
                            poetryCardsEnabled: true,
                            sceneTransitionDividersEnabled: true,
                            hotParagraphGlowBarEnabled: false
                        )
                    )
                }
                presetPill(title: "全部关闭", icon: "nosign") {
                    applyPreset(dialogue: .textColor, effects: .default)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func presetPill(
        title: String,
        icon: String,
        accent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    accent ? palette.accent : palette.cardSurface,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(accent ? .clear : palette.cardBorder, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func applyPreset(dialogue: DialogueHighlightStyle, effects: ImmersiveReadingEffectsConfig) {
        withAnimation(.easeInOut(duration: 0.18)) {
            store.beginOverrideIfNeeded(from: activeThemePaper)
            store.dialogueHighlightStyle = dialogue
            store.immersiveEffects = effects
        }
    }

    private var contextualBlocksCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("段落文体与热评视觉")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            effectToggleRow(
                icon: "cloud",
                title: "心理独白 / 传音柔雾轻气泡",
                subtitle: "识别独立 （…）、(…)、‘…’、〈…〉 独白段",
                isOn: effectBinding(\.thoughtBubblesEnabled)
            )

            Divider().opacity(0.22).padding(.leading, 42)

            effectToggleRow(
                icon: "rectangle.inset.filled.and.person.filled",
                title: "系统提示 / 书信圣旨玻璃卡片",
                subtitle: "识别 【…】 系统面板及圣旨、书信、告示段落",
                isOn: effectBinding(\.systemAndLetterCardsEnabled)
            )

            Divider().opacity(0.22).padding(.leading, 42)

            effectToggleRow(
                icon: "scroll",
                title: "诗词 / 碑文居中雅笺卡",
                subtitle: "识别四、五、七言古诗词与对仗铭文",
                isOn: effectBinding(\.poetryCardsEnabled)
            )

            Divider().opacity(0.22).padding(.leading, 42)

            effectToggleRow(
                icon: "film",
                title: "场景与时间转场分隔胶囊",
                subtitle: "识别 *** 分隔符及「三日后」「临安，行在」转场行",
                isOn: effectBinding(\.sceneTransitionDividersEnabled)
            )

            Divider().opacity(0.22).padding(.leading, 42)

            effectToggleRow(
                icon: "flame",
                title: "名场面热评段落侧边流光条",
                subtitle: "根据本章段评热度在段落左侧显示渐变流光",
                isOn: effectBinding(\.hotParagraphGlowBarEnabled)
            )
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private func effectBinding(_ keyPath: WritableKeyPath<ImmersiveReadingEffectsConfig, Bool>) -> Binding<Bool> {
        Binding(
            get: { effectiveEffects[keyPath: keyPath] },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.16)) {
                    store.beginOverrideIfNeeded(from: activeThemePaper)
                    store.immersiveEffects[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private func effectToggleRow(
        icon: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? palette.accent : palette.inkMuted)
                .frame(width: 32, height: 32)
                .background(
                    (isOn.wrappedValue ? palette.accent : palette.inkMuted).opacity(0.11),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(palette.accent)
        }
    }

    // MARK: - Theme Sync Footer

    private var themeSyncFooterCard: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.overrideTheme ? "当前已独立覆盖主题默认设置" : "当前跟随阅读主题的默认语境配置")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Text("分页与竖向滚动模式实时生效；群像人名微胶囊请在「正文高亮规则」中配置。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 8)
            if store.overrideTheme {
                Button("跟随主题") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.resetToFollowTheme()
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.accent.opacity(0.12), in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }
}
