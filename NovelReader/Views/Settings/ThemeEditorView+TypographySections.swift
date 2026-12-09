import SwiftUI
import UIKit

extension ThemeEditorView {

    // MARK: - Level-1 Quick Style Chips & Level-2 Hub Rows

    func editorHubRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(editorChromePalette.accent)
                .frame(width: 34, height: 34)
                .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(editorChromePalette.inkMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 54)
        .studyCard(editorChromePalette, cornerRadius: 16)
    }

    var cssSummarySubtitle: String {
        var active: [String] = []
        if !(session.draft.chapterTitleCSS?.isEmpty ?? true) { active.append("章节标题") }
        if !(session.draft.commentBubbleCSS?.isEmpty ?? true) { active.append("段评气泡") }
        if !(session.draft.godCommentCSS?.isEmpty ?? true) { active.append("神评卡片") }
        return active.isEmpty ? "默认样式 · 点此手写 CSS 或 SVG 装饰" : "已自定义：\(active.joined(separator: " · "))"
    }

    /// Clean, zero-code one-tap style picker shown at Level-1 on the Reader tab.
    var quickReaderStyleChipsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("标题与评论风格（一键切换）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(editorChromePalette.inkMuted)

            quickTemplateRow(
                label: "章节标题",
                templates: ReaderCSSTemplates.chapterTitleTemplates,
                currentCSS: session.draft.chapterTitleCSS
            ) { css in
                session.draft.chapterTitleCSS = css
            }

            quickTemplateRow(
                label: "段评气泡",
                templates: ReaderCSSTemplates.commentBubbleTemplates,
                currentCSS: session.draft.commentBubbleCSS
            ) { css in
                session.draft.commentBubbleCSS = css
            }

            quickTemplateRow(
                label: "神评卡片",
                templates: ReaderCSSTemplates.godCommentTemplates,
                currentCSS: session.draft.godCommentCSS
            ) { css in
                session.draft.godCommentCSS = css
            }
        }
        .padding(14)
        .studyCard(editorChromePalette)
    }

    private func quickTemplateRow(
        label: String,
        templates: [ReaderCSSTemplate],
        currentCSS: String?,
        onSelect: @escaping (String?) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    let isDefault = (currentCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    Button("默认") {
                        withAnimation(.easeInOut(duration: 0.16)) { onSelect(nil) }
                    }
                    .font(.caption.weight(isDefault ? .semibold : .regular))
                    .foregroundStyle(isDefault ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(isDefault ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(isDefault ? editorChromePalette.accent : .clear, lineWidth: 1))
                    .buttonStyle(.plain)

                    ForEach(templates) { tpl in
                        let matched = (currentCSS == tpl.css)
                        Button(tpl.name) {
                            withAnimation(.easeInOut(duration: 0.16)) { onSelect(tpl.css) }
                        }
                        .font(.caption.weight(matched ? .semibold : .regular))
                        .foregroundStyle(matched ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(matched ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(matched ? editorChromePalette.accent : .clear, lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Level-2 Destinations

    /// Level-2 Hub: Glass Tint, Title Font, Density, Corner Radius & All 28 Icon Slots
    var advancedAppearanceDestination: some View {
        let lightBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .light)
        let darkBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .dark)
        return ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("玻璃染色、字体与布局细节")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)

                    optionalColorPickerRow(
                        title: "浅色玻璃染色（可选）",
                        hex: $session.draft.chrome.glassTintHex,
                        fallbackColor: lightBase.accent
                    )
                    optionalColorPickerRow(
                        title: "深色玻璃染色（可选）",
                        hex: $session.draft.chrome.darkGlassTintHex,
                        fallbackColor: darkBase.accent
                    )
                    labeledSlider("玻璃染色强度", valueText: "\(themeSafeInt(session.draft.chrome.glassTintOpacity * 100))%") {
                        Slider(value: $session.draft.chrome.glassTintOpacity, in: 0...0.45, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }

                    Divider().opacity(0.35)

                    HStack {
                        Text("页面标题字体")
                            .font(.subheadline)
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Spacer()
                        Picker("标题字体", selection: $session.draft.chrome.titleFontStyle) {
                            ForEach(ThemeTitleFontStyle.allCases) { fontStyle in
                                Text(fontStyle.displayName).tag(fontStyle)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                    }

                    HStack {
                        Text("列表呼吸密度")
                            .font(.subheadline)
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Spacer()
                        Picker("密度", selection: $session.draft.chrome.listDensity) {
                            ForEach(ThemeListDensity.allCases) { density in
                                Text(density.displayName).tag(density)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                    }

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

                iconSlotControls
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .groupedStudyCanvas(editorChromePalette)
        .navigationTitle("高级外观与图标")
        .navigationBarTitleDisplayMode(.inline)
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
    }

    /// Level-2 Hub: 3-Block CSS + SVG Code Studio with Live Reader Preview
    var cssStudioDestination: some View {
        VStack(spacing: 0) {
            liveReaderPreviewCard
                .environment(\.colorScheme, previewIsDark ? .dark : .light)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

            Divider().opacity(0.22)

            ScrollView {
                VStack(spacing: 12) {
                    cssEditorBlocksOnly
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .groupedStudyCanvas(editorChromePalette)
        .navigationTitle("CSS / SVG 样式代码")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Level-2 Hub: Bundled Typography Preset, Header/Footer Slots & Dialogue/TTS Highlights
    var readerDetailsDestination: some View {
        ScrollView {
            VStack(spacing: 12) {
                bundledTypographyPresetCard
                headerFooterControls
                dialogueAndTTSCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .groupedStudyCanvas(editorChromePalette)
        .navigationTitle("排版预设与页眉")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Section 3: CSS + SVG Blocks & Typography Helpers

    var cssEditorBlocksOnly: some View {
        VStack(spacing: 12) {
            // 1. Chapter Title CSS + SVG Block
            cssEditorCard(
                title: "章节标题样式（CSS / SVG）",
                subtitle: "支持直接写属性或 .chapter-kicker / ::before / .dark / data:image/svg+xml",
                scope: .chapterTitle,
                cssBinding: optionalCSSBinding(\.chapterTitleCSS),
                templates: ReaderCSSTemplates.chapterTitleTemplates,
                quickSnippets: [
                    ("主题色", "color: var(--accent);"),
                    ("居中", "text-align: center;"),
                    ("底双线", "border-bottom: 1.5px double var(--accent);"),
                    ("章号", "\n.chapter-kicker {\n  font-size: 11px;\n  color: var(--accent);\n}"),
                    ("暗色", "\n.dark {\n  color: var(--ink);\n}")
                ]
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("章号与标题自动分行（如「第十二章」独立一行）", isOn: $session.draft.chapterTitle.splitChapterNumber)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .tint(editorChromePalette.accent)
                    Toggle("每章首段首字放大下沉", isOn: $session.draft.chapterTitle.dropCapEnabled)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .tint(editorChromePalette.accent)
                }
            }

            // 2. Paragraph Comment Bubble CSS + SVG Block
            cssEditorCard(
                title: "段评气泡样式（CSS / SVG）",
                subtitle: "支持异形对话气泡 SVG（配合 svg-cap-insets 缩放）、::before/::after 前后缀与 .dark",
                scope: .commentBubble,
                cssBinding: optionalCSSBinding(\.commentBubbleCSS),
                templates: ReaderCSSTemplates.commentBubbleTemplates,
                quickSnippets: [
                    ("胶囊圆角", "border-radius: 999px;"),
                    ("前缀✦", "\n::before { content: \"✦\"; }"),
                    ("括弧", "\n::before { content: \"〔\"; }\n::after { content: \"〕\"; }"),
                    ("边框", "border: 0.8px solid var(--accent);"),
                    ("暗色", "\n.dark {\n  background: rgba(255,255,255,0.12);\n}")
                ]
            ) {
                labeledSlider(
                    "段评显示热度门槛",
                    valueText: session.draft.commentStyle.minHotCommentCount <= 1
                        ? "全部显示"
                        : "≥ \(session.draft.commentStyle.minHotCommentCount) 条"
                ) {
                    Slider(
                        value: Binding(
                            get: { Double(session.draft.commentStyle.minHotCommentCount) },
                            set: { session.draft.commentStyle.minHotCommentCount = Int($0.rounded()) }
                        ),
                        in: 1...50,
                        step: 1
                    )
                    .tint(editorChromePalette.accent)
                }
            }

            // 3. God Comment Card CSS + SVG Block
            cssEditorCard(
                title: "神评卡片样式（CSS / SVG）",
                subtitle: "支持容器样式、SVG 角标水印以及 .god-comment-tag / .god-comment-text 子选择器",
                scope: .godComment,
                cssBinding: optionalCSSBinding(\.godCommentCSS),
                templates: ReaderCSSTemplates.godCommentTemplates,
                quickSnippets: [
                    ("左竖条", "border-left: 3px solid var(--accent);"),
                    ("虚线框", "border: 1px dashed var(--accent);"),
                    ("改标签", "\n.god-comment-tag {\n  content: \"热评\";\n  color: var(--accent);\n}"),
                    ("正文色", "\n.god-comment-text {\n  color: var(--ink-secondary);\n}"),
                    ("阴影", "box-shadow: 0 2px 6px rgba(0,0,0,0.08);")
                ]
            ) {
                EmptyView()
            }
        }
    }

    var bundledTypographyPresetCard: some View {
        DisclosureGroup("内嵌推荐阅读排版（字体 / 间距 / 边距）") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(
                        get: { session.draft.typographyPreset != nil },
                        set: { enabled in
                            session.draft.typographyPreset = enabled ? settings.currentTypographyPreset() : nil
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("绑定排版到本主题")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Text("应用主题或分享 .qtheme 时一并还原字体、间距与页边距")
                                .font(.caption2)
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                    }
                    .tint(editorChromePalette.accent)

                    if let preset = session.draft.typographyPreset {
                        let presetBinding = Binding<ThemeTypographyPreset>(
                            get: { session.draft.typographyPreset ?? preset },
                            set: { session.draft.typographyPreset = $0 }
                        )

                        Divider().opacity(0.3)

                        HStack {
                            Text("排版参数")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.inkMuted)
                            Spacer()
                            Button("采集当前阅读排版") {
                                session.draft.typographyPreset = settings.currentTypographyPreset()
                                feedbackNotice = "已捕获当前阅读排版参数"
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                            .buttonStyle(.plain)
                        }

                        HStack {
                            Text("正文字体")
                                .font(.subheadline)
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Spacer()
                            Picker("正文字体", selection: presetBinding.fontFamily) {
                                ForEach(ReaderFontFamily.allCases) { family in
                                    Text(family.displayName).tag(family)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(editorChromePalette.accent)
                        }

                        HStack {
                            Text("对齐方式")
                                .font(.subheadline)
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Spacer()
                            Picker("对齐方式", selection: presetBinding.textAlignment) {
                                ForEach(ReaderTextAlignmentMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 176)
                        }

                        labeledSlider("正文字号", valueText: "\(themeSafeInt(preset.fontSize)) pt") {
                            Slider(value: presetBinding.fontSize, in: 14...30, step: 1)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("行间距", valueText: "\(themeSafeInt(preset.lineSpacing)) pt") {
                            Slider(value: presetBinding.lineSpacing, in: 4...22, step: 1)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("段落间距", valueText: "\(themeSafeInt(preset.paragraphSpacing)) pt") {
                            Slider(value: presetBinding.paragraphSpacing, in: 6...28, step: 2)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("字间距", valueText: String(format: "%.1f pt", preset.letterSpacing)) {
                            Slider(value: presetBinding.letterSpacing, in: -0.5...4.0, step: 0.5)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("左右页边距", valueText: "\(themeSafeInt(preset.horizontalMargin)) pt") {
                            Slider(value: presetBinding.horizontalMargin, in: 12...40, step: 2)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("顶部留白", valueText: "\(themeSafeInt(preset.verticalMarginTop)) pt") {
                            Slider(value: presetBinding.verticalMarginTop, in: 4...44, step: 2)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("底部留白", valueText: "\(themeSafeInt(preset.verticalMarginBottom)) pt") {
                            Slider(value: presetBinding.verticalMarginBottom, in: 4...44, step: 2)
                                .tint(editorChromePalette.accent)
                        }

                        Toggle("首行缩进两字符", isOn: presetBinding.firstLineIndentEnabled)
                            .font(.subheadline)
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .tint(editorChromePalette.accent)
                    }
                }
                .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
            .tint(editorChromePalette.accent)
            .padding(14)
            .studyCard(editorChromePalette)
    }

    // MARK: - Reusable CSS + SVG Editor Card

    private func optionalCSSBinding(_ keyPath: WritableKeyPath<ThemePack, String?>) -> Binding<String> {
        Binding<String>(
            get: { session.draft[keyPath: keyPath] ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                session.draft[keyPath: keyPath] = trimmed.isEmpty ? nil : newValue
            }
        )
    }

    @ViewBuilder
    private func cssEditorCard<ExtraControls: View>(
        title: String,
        subtitle: String,
        scope: ReaderCSSScope,
        cssBinding: Binding<String>,
        templates: [ReaderCSSTemplate],
        quickSnippets: [(label: String, code: String)],
        @ViewBuilder extraControls: @escaping () -> ExtraControls
    ) -> some View {
        let currentText = cssBinding.wrappedValue
        let hasCustom = !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let parsed = hasCustom ? ReaderCSSStyleSheet.parse(currentText, defaultScope: scope) : nil

        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)

                // One-tap editable CSS + SVG templates
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(templates) { tpl in
                            Button {
                                cssBinding.wrappedValue = tpl.css
                                feedbackNotice = "已填入「\(tpl.name)」模板，可继续自由修改"
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tpl.name)
                                        .font(.caption.weight(.medium))
                                    Text(tpl.badge)
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(tpl.badge == "SVG" ? editorChromePalette.primaryButtonFg : editorChromePalette.accent)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            tpl.badge == "SVG" ? editorChromePalette.accent : editorChromePalette.accent.opacity(0.14),
                                            in: Capsule()
                                        )
                                }
                                .foregroundStyle(editorChromePalette.inkPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(editorChromePalette.cardElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Monospaced CSS / SVG Code Editor
                ZStack(alignment: .topLeading) {
                    TextEditor(text: cssBinding)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .frame(minHeight: 112, maxHeight: 200)
                        .padding(8)
                        .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.8)
                        )

                    if !hasCustom {
                        Text("留空则使用默认样式；点上方模板一键填入，或直接编写 CSS / 内联 SVG…")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(editorChromePalette.inkMuted.opacity(0.85))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

                // Quick CSS snippet insertion strip + Copy / Clear actions
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickSnippets, id: \.label) { snippet in
                            Button("+ \(snippet.label)") {
                                let sep = currentText.isEmpty || currentText.hasSuffix("\n") ? "" : "\n"
                                cssBinding.wrappedValue = currentText + sep + snippet.code
                            }
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(editorChromePalette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(editorChromePalette.accent.opacity(0.10), in: Capsule())
                            .buttonStyle(.plain)
                        }

                        if hasCustom {
                            Button("复制") {
                                UIPasteboard.general.string = currentText
                                feedbackNotice = "已复制「\(title)」CSS"
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(editorChromePalette.cardElevated, in: Capsule())
                            .buttonStyle(.plain)

                            Button("清空") {
                                cssBinding.wrappedValue = ""
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(editorChromePalette.destructiveInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(editorChromePalette.destructiveInk.opacity(0.10), in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Live Parser Diagnostics Bar
                if let parsed {
                    if parsed.diagnostics.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(editorChromePalette.accent)
                            Text("语法正常 · 已解析 \(parsed.rules.count) 组规则（实时生效）")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(parsed.diagnostics.prefix(3)) { diag in
                                HStack(spacing: 5) {
                                    Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(diag.severity == .error ? editorChromePalette.destructiveInk : editorChromePalette.accent)
                                    Text("第 \(diag.line) 行：\(diag.message)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(editorChromePalette.inkPrimary)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(editorChromePalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                extraControls()
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                Spacer(minLength: 4)
                if hasCustom {
                    StudyBadge(text: "已自定义", palette: editorChromePalette)
                }
            }
        }
        .tint(editorChromePalette.accent)
        .padding(14)
        .studyCard(editorChromePalette)
    }

    // MARK: - Section 5: Reader Header & Footer Slot Editor

    var headerFooterControls: some View {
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

                Divider().opacity(0.3)

                HStack {
                    Text("页眉页脚形态")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("页眉形态", selection: $session.draft.headerFooter.chromeStyle) {
                        ForEach(ReaderHeaderFooterStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 176)
                }

                HStack {
                    Text("底部阅读进度条")
                        .font(.subheadline)
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("进度条", selection: $session.draft.headerFooter.progressBarStyle) {
                        ForEach(ReaderProgressBarStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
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

    // MARK: - Section 6: Interactive Icon Slot Customization

    var iconSlotControls: some View {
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

            // Per-slot icon customization grouped by screen region (all 28 live slots)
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
}
