import SwiftUI

extension ThemeEditorView {

    // MARK: - Section 3: Unified Reader Typography, Title, Comments & Margins

    var typographyBundleSection: some View {
        VStack(spacing: 12) {
            // 1. Optional Bundled Typography Preset (including letterSpacing, vertical margins & alignment)
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { session.draft.typographyPreset != nil },
                    set: { enabled in
                        session.draft.typographyPreset = enabled ? settings.currentTypographyPreset() : nil
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("内嵌推荐阅读排版")
                            .font(.subheadline.weight(.semibold))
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
            .padding(14)
            .studyCard(editorChromePalette)

            // 2. Collapsible Secondary Groups (Shallow Level 1, Deep Level 2)
            DisclosureGroup("章节标题样式") {
                chapterTitleControls
                    .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
            .tint(editorChromePalette.accent)
            .padding(14)
            .studyCard(editorChromePalette)

            DisclosureGroup("段评与神评样式") {
                commentStyleControls
                    .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
            .tint(editorChromePalette.accent)
            .padding(14)
            .studyCard(editorChromePalette)

            DisclosureGroup("页眉页脚与进度条") {
                headerFooterControls
                    .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
            .tint(editorChromePalette.accent)
            .padding(14)
            .studyCard(editorChromePalette)
        }
    }

    // MARK: - Chapter Title Customization

    var chapterTitleControls: some View {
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

    var commentStyleControls: some View {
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
}
