import SwiftUI
import UIKit

extension ThemeEditorView {

    // MARK: - Deck Card 1: Real-Time Reader Typography & 4-Way Margins

    private func typographyBinding<Value>(_ keyPath: WritableKeyPath<ThemeTypographyPreset, Value>) -> Binding<Value> {
        Binding<Value>(
            get: { liveTypographyPreset[keyPath: keyPath] },
            set: { newValue in
                var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                current[keyPath: keyPath] = newValue
                session.draft.typographyPreset = current
            }
        )
    }

    private var leftMarginBinding: Binding<Double> {
        Binding<Double>(
            get: { liveTypographyPreset.resolvedLeftMargin },
            set: { newValue in
                var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                current.leftMargin = newValue
                current.horizontalMargin = (newValue + current.resolvedRightMargin) * 0.5
                session.draft.typographyPreset = current
            }
        )
    }

    private var rightMarginBinding: Binding<Double> {
        Binding<Double>(
            get: { liveTypographyPreset.resolvedRightMargin },
            set: { newValue in
                var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                current.rightMargin = newValue
                current.horizontalMargin = (current.resolvedLeftMargin + newValue) * 0.5
                session.draft.typographyPreset = current
            }
        )
    }

    var liveTypographyDeckControls: some View {
        let twoColumns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            // Font Family Selector
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("正文字体")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                    if session.draft.typographyPreset != nil {
                        Text("已实时绑定到本主题")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(ReaderFontFamily.allCases) { font in
                            let selected = (liveTypographyPreset.customFontPostScriptName == nil && liveTypographyPreset.fontFamily == font)
                            Button(font.displayName) {
                                var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                                current.fontFamily = font
                                current.customFontPostScriptName = nil
                                session.draft.typographyPreset = current
                                didExplicitlyPickBuiltInFont = true
                            }
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                in: Capsule()
                            )
                            .overlay(Capsule().strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1))
                            .buttonStyle(.plain)
                        }

                        ForEach(settings.importedFonts) { imported in
                            let selected = (liveTypographyPreset.customFontPostScriptName == imported.postScriptName)
                            Button {
                                var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                                current.customFontPostScriptName = imported.postScriptName
                                session.draft.typographyPreset = current
                                didExplicitlyPickBuiltInFont = false
                            } label: {
                                HStack(spacing: 4) {
                                    Text(imported.displayName)
                                        .font(Font(UIFont(name: imported.postScriptName, size: 12) ?? .systemFont(ofSize: 12, weight: selected ? .semibold : .regular)))
                                    Text("外部")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkMuted)
                                }
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: Capsule()
                                )
                                .overlay(Capsule().strokeBorder(selected ? editorChromePalette.accent : editorChromePalette.cardBorder, lineWidth: selected ? 1 : 0.6))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                                guard let url = urls.first else { return }
                                do {
                                    let imported = try CustomFontManager.importFont(from: url)
                                    settings.refreshImportedFonts()
                                    var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                                    current.customFontPostScriptName = imported.postScriptName
                                    session.draft.typographyPreset = current
                                    feedbackNotice = "已导入并应用字体「\(imported.displayName)」"
                                } catch {
                                    feedbackNotice = error.localizedDescription
                                }
                            }
                        } label: {
                            Label("导入字体", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(editorChromePalette.accent.opacity(0.10), in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(
                                        editorChromePalette.accent.opacity(0.45),
                                        style: StrokeStyle(lineWidth: 0.9, dash: [4, 3])
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 2-Column Compact Steppers: Font Size, Line Spacing, Paragraph Spacing, Letter Spacing
            LazyVGrid(columns: twoColumns, spacing: 10) {
                typographyStepperCell(title: "字号") {
                    CapsuleNumericStepper(
                        value: typographyBinding(\.fontSize),
                        range: 14...32,
                        step: 1,
                        unit: "pt",
                        palette: editorChromePalette,
                        gridCompact: true
                    )
                }
                typographyStepperCell(title: "行距") {
                    CapsuleNumericStepper(
                        value: typographyBinding(\.lineSpacing),
                        range: 4...24,
                        step: 1,
                        unit: "pt",
                        palette: editorChromePalette,
                        gridCompact: true
                    )
                }
                typographyStepperCell(title: "段距") {
                    CapsuleNumericStepper(
                        value: typographyBinding(\.paragraphSpacing),
                        range: 4...28,
                        step: 2,
                        unit: "pt",
                        palette: editorChromePalette,
                        gridCompact: true
                    )
                }
                typographyStepperCell(title: "字距") {
                    CapsuleNumericStepper(
                        value: typographyBinding(\.letterSpacing),
                        range: -1...6,
                        step: 0.5,
                        unit: "pt",
                        decimals: 1,
                        palette: editorChromePalette,
                        gridCompact: true
                    )
                }
            }

            // 2-Column Compact Steppers: 4-Way Independent Margins
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("四向独立边距")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    Spacer()
                    Button("重置默认") {
                        var current = session.draft.typographyPreset ?? settings.currentTypographyPreset()
                        current.verticalMarginTop = 14
                        current.verticalMarginBottom = 14
                        current.leftMargin = 22
                        current.rightMargin = 22
                        current.horizontalMargin = 22
                        session.draft.typographyPreset = current
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(editorChromePalette.accent)
                    .buttonStyle(.plain)
                }

                LazyVGrid(columns: twoColumns, spacing: 10) {
                    typographyStepperCell(title: "上边距") {
                        CapsuleNumericStepper(
                            value: typographyBinding(\.verticalMarginTop),
                            range: 0...60,
                            step: 2,
                            unit: "pt",
                            palette: editorChromePalette,
                            gridCompact: true
                        )
                    }
                    typographyStepperCell(title: "下边距") {
                        CapsuleNumericStepper(
                            value: typographyBinding(\.verticalMarginBottom),
                            range: 0...60,
                            step: 2,
                            unit: "pt",
                            palette: editorChromePalette,
                            gridCompact: true
                        )
                    }
                    typographyStepperCell(title: "左边距") {
                        CapsuleNumericStepper(
                            value: leftMarginBinding,
                            range: 8...60,
                            step: 2,
                            unit: "pt",
                            palette: editorChromePalette,
                            gridCompact: true
                        )
                    }
                    typographyStepperCell(title: "右边距") {
                        CapsuleNumericStepper(
                            value: rightMarginBinding,
                            range: 8...60,
                            step: 2,
                            unit: "pt",
                            palette: editorChromePalette,
                            gridCompact: true
                        )
                    }
                }
            }

            // Indent + Alignment + Optional Unbind
            VStack(spacing: 10) {
                Toggle("段首缩进两字符", isOn: typographyBinding(\.firstLineIndentEnabled))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .tint(editorChromePalette.accent)

                HStack {
                    Text("对齐方式")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Picker("对齐", selection: typographyBinding(\.textAlignment)) {
                        Text("两端对齐").tag(ReaderTextAlignmentMode.justified)
                        Text("左对齐").tag(ReaderTextAlignmentMode.leading)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 164)
                }

                if session.draft.typographyPreset != nil {
                    Button {
                        session.draft.typographyPreset = nil
                        feedbackNotice = "已解除排版绑定，切换主题时保持当前阅读排版"
                    } label: {
                        Text("恢复跟随阅读器默认排版")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(editorChromePalette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func typographyStepperCell<Stepper: View>(
        title: String,
        @ViewBuilder stepper: () -> Stepper
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(editorChromePalette.inkSecondary)
            stepper()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(editorChromePalette.cardElevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Deck Cards 2, 3, 4: Chapter Title, Comment Bubble & God Comment CSS/SVG Editors

    var chapterTitleCSSDeckControls: some View {
        inlineCSSEditorPanel(
            title: "章节标题样式",
            subtitle: "支持 .chapter-kicker / ::before / .dark / data:image/svg+xml",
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
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showChapterTitleDesigner = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 13, weight: .semibold))
                        Text("打开可视化章节标题设计器（所见即所得 · 编译为原生 CSS）")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(editorChromePalette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(editorChromePalette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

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
    }

    var commentBubbleCSSDeckControls: some View {
        inlineCSSEditorPanel(
            title: "段评气泡样式",
            subtitle: "支持自由调节气泡大小、文字大小与位置，以及 SVG/CSS 自定义",
            scope: .commentBubble,
            cssBinding: optionalCSSBinding(\.commentBubbleCSS),
            templates: ReaderCSSTemplates.commentBubbleTemplates,
            quickSnippets: [
                ("胶囊圆角", "border-radius: 999px;"),
                ("固定尺寸", "width: 32px;\nheight: 24px;"),
                ("文字偏移", "text-offset-x: 0px;\ntext-offset-y: -2px;"),
                ("前缀✦", "\n::before { content: \"✦\"; }"),
                ("边框", "border: 0.8px solid var(--accent);"),
                ("暗色", "\n.dark {\n  background: rgba(255,255,255,0.12);\n}")
            ]
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("气泡尺寸与文字位置")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                    Spacer()
                    if session.draft.commentStyle.hasCustomBubbleGeometry {
                        Button("恢复默认") {
                            session.draft.commentStyle.bubbleScale = 1.0
                            session.draft.commentStyle.bubbleWidth = 0
                            session.draft.commentStyle.bubbleHeight = 0
                            session.draft.commentStyle.bubbleTextSize = 0
                            session.draft.commentStyle.bubbleTextOffsetX = 0
                            session.draft.commentStyle.bubbleTextOffsetY = 0
                            session.draft.commentStyle.bubbleBaselineOffset = 0
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                    }
                }

                labeledSlider(
                    "气泡整体大小",
                    valueText: "\(Int((session.draft.commentStyle.bubbleScale * 100).rounded()))%"
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleScale,
                        in: 0.5...2.5,
                        step: 0.05
                    )
                    .tint(editorChromePalette.accent)
                }

                labeledSlider(
                    "气泡宽度",
                    valueText: session.draft.commentStyle.bubbleWidth < 1
                        ? "自动"
                        : "\(max(12, Int(session.draft.commentStyle.bubbleWidth.rounded()))) pt"
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleWidth,
                        in: 0...100,
                        step: 1
                    )
                    .tint(editorChromePalette.accent)
                }

                labeledSlider(
                    "气泡高度",
                    valueText: session.draft.commentStyle.bubbleHeight < 1
                        ? "自动"
                        : "\(max(12, Int(session.draft.commentStyle.bubbleHeight.rounded()))) pt"
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleHeight,
                        in: 0...80,
                        step: 1
                    )
                    .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.2)

                labeledSlider(
                    "气泡内文字大小",
                    valueText: session.draft.commentStyle.bubbleTextSize < 1
                        ? "跟随主题"
                        : String(format: "%.1f pt", max(6.0, session.draft.commentStyle.bubbleTextSize))
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleTextSize,
                        in: 0...32,
                        step: 0.5
                    )
                    .tint(editorChromePalette.accent)
                }

                labeledSlider(
                    "文字左右位置",
                    valueText: formatSignedPt(session.draft.commentStyle.bubbleTextOffsetX)
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleTextOffsetX,
                        in: -24...24,
                        step: 0.5
                    )
                    .tint(editorChromePalette.accent)
                }

                labeledSlider(
                    "文字上下位置",
                    valueText: formatSignedPt(session.draft.commentStyle.bubbleTextOffsetY)
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleTextOffsetY,
                        in: -24...24,
                        step: 0.5
                    )
                    .tint(editorChromePalette.accent)
                }

                labeledSlider(
                    "气泡相对正文上下",
                    valueText: formatSignedPt(session.draft.commentStyle.bubbleBaselineOffset)
                ) {
                    Slider(
                        value: $session.draft.commentStyle.bubbleBaselineOffset,
                        in: -12...12,
                        step: 0.5
                    )
                    .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.2)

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
        }
    }

    private func formatSignedPt(_ value: Double) -> String {
        if abs(value) < 0.05 { return "居中 (0)" }
        let prefix = value > 0 ? "+" : ""
        return "\(prefix)\(String(format: "%.1f", value)) pt"
    }

    var godCommentCSSDeckControls: some View {
        inlineCSSEditorPanel(
            title: "神评卡片样式",
            subtitle: "支持容器样式、SVG 水印与 .god-comment-tag / .god-comment-text",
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
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("每段神评显示条数")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Spacer()
                        Text(session.draft.commentStyle.godCommentMaxCount <= 1
                             ? "默认 1 条"
                             : "最多 \(session.draft.commentStyle.godCommentMaxCount) 条（自动补齐热评）")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(editorChromePalette.accent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([1, 2, 3, 4, 5], id: \.self) { count in
                                let selected = (session.draft.commentStyle.godCommentMaxCount == count)
                                Button("\(count) 条") {
                                    withAnimation(AppMotion.snappy) {
                                        session.draft.commentStyle.godCommentMaxCount = count
                                    }
                                }
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? editorChromePalette.primaryButtonFg : editorChromePalette.inkPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? editorChromePalette.accent : editorChromePalette.cardElevated,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        selected ? editorChromePalette.accent : editorChromePalette.cardBorder,
                                        lineWidth: selected ? 1.0 : 0.6
                                    )
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Divider().opacity(0.2)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("神评最多显示行数")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Spacer()
                        Text(session.draft.commentStyle.godCommentMaxLines == 0
                             ? "不限行数（全文展开）"
                             : "最多 \(session.draft.commentStyle.godCommentMaxLines) 行")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(editorChromePalette.accent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([0, 1, 2, 3, 4, 5, 6], id: \.self) { lines in
                                let selected = (session.draft.commentStyle.godCommentMaxLines == lines)
                                Button(lines == 0 ? "不限" : "\(lines) 行") {
                                    withAnimation(AppMotion.snappy) {
                                        session.draft.commentStyle.godCommentMaxLines = lines
                                    }
                                }
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? editorChromePalette.primaryButtonFg : editorChromePalette.inkPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? editorChromePalette.accent : editorChromePalette.cardElevated,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        selected ? editorChromePalette.accent : editorChromePalette.cardBorder,
                                        lineWidth: selected ? 1.0 : 0.6
                                    )
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    var chapterBarDeckControls: some View {
        let bar = session.draft.commentStyle.chapterBar
        let p = previewPalette

        return VStack(alignment: .leading, spacing: 12) {
            // 1. Toggle + Style Material
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $session.draft.commentStyle.chapterBar.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("章末玻璃热评栏")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("关闭后恢复为极简「〔 本章说 〕」单行提示")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)

                if bar.isEnabled {
                    Divider().opacity(0.22)

                    Text("玻璃材质风格")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)

                    HStack(spacing: 6) {
                        ForEach(ChapterCommentBarStyle.allCases) { style in
                            let selected = (bar.style == style)
                            Button {
                                withAnimation(AppMotion.snappy) {
                                    session.draft.commentStyle.chapterBar.style = style
                                }
                            } label: {
                                Text(style.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? editorChromePalette.primaryButtonFg : editorChromePalette.inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(
                                        selected ? editorChromePalette.accent : editorChromePalette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    labeledSlider(
                        "展示热评条数",
                        valueText: bar.previewCount == 0 ? "仅显示标题" : "\(bar.previewCount) 条"
                    ) {
                        Slider(
                            value: Binding(
                                get: { Double(session.draft.commentStyle.chapterBar.previewCount) },
                                set: { session.draft.commentStyle.chapterBar.previewCount = Int($0.rounded()) }
                            ),
                            in: 0...5,
                            step: 1
                        )
                        .tint(editorChromePalette.accent)
                    }

                    Toggle(isOn: $session.draft.commentStyle.chapterBar.showAuthorAndLikes) {
                        Text("显示作者/神评标签与点赞数")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                    }
                    .tint(editorChromePalette.accent)
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if bar.isEnabled {
                // 2. Geometry, Transparency & Colors
                VStack(alignment: .leading, spacing: 10) {
                    Text("圆角、通透度与配色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)

                    labeledSlider("玻璃圆角", valueText: "\(Int(bar.cornerRadius)) pt") {
                        Slider(value: $session.draft.commentStyle.chapterBar.cornerRadius, in: 6...28, step: 1)
                            .tint(editorChromePalette.accent)
                    }

                    labeledSlider("玻璃填充透明度", valueText: "\(Int((bar.fillOpacity * 100).rounded()))%") {
                        Slider(value: $session.draft.commentStyle.chapterBar.fillOpacity, in: 0.10...1.0, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }

                    labeledSlider("边框线宽", valueText: String(format: "%.1f pt", bar.borderWidth)) {
                        Slider(value: $session.draft.commentStyle.chapterBar.borderWidth, in: 0...2.5, step: 0.2)
                            .tint(editorChromePalette.accent)
                    }

                    optionalColorPickerRow(
                        title: "玻璃染色底色",
                        hex: $session.draft.commentStyle.chapterBar.fillColorHex,
                        fallbackColor: p.cardSurface
                    )
                    optionalColorPickerRow(
                        title: "玻璃边框色",
                        hex: $session.draft.commentStyle.chapterBar.borderColorHex,
                        fallbackColor: p.cardBorder
                    )
                    optionalColorPickerRow(
                        title: "标题与热评强调色",
                        hex: $session.draft.commentStyle.chapterBar.accentColorHex,
                        fallbackColor: p.accent
                    )
                    optionalColorPickerRow(
                        title: "热评文字色",
                        hex: $session.draft.commentStyle.chapterBar.textColorHex,
                        fallbackColor: p.inkPrimary
                    )
                }
                .padding(12)
                .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 3. Header Title, SVG Ornament & Reset
                VStack(alignment: .leading, spacing: 10) {
                    Text("栏目标题与 SVG 装饰")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)

                    HStack(spacing: 8) {
                        Text("标题文字")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        TextField("默认：本章说", text: Binding(
                            get: { session.draft.commentStyle.chapterBar.headerTitle ?? "" },
                            set: { val in
                                let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                                session.draft.commentStyle.chapterBar.headerTitle = trimmed.isEmpty ? nil : String(trimmed.prefix(16))
                            }
                        ))
                        .font(.caption)
                        .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 8) {
                        Button {
                            assetPickerRequest = AssetPickerRequest(
                                kind: .svg,
                                title: "选择本章说玻璃栏角花 SVG",
                                selectedFilename: nil
                            ) { asset in
                                if let xml = asset.svgContent, !xml.isEmpty {
                                    session.draft.commentStyle.chapterBar.decorationSVG = xml
                                    feedbackNotice = "已为本章说栏套用角花「\(asset.name)」"
                                }
                            }
                        } label: {
                            Label(
                                bar.decorationSVG == nil ? "从素材库选 SVG 装饰" : "更换 SVG 装饰",
                                systemImage: "scribble.variable"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        if bar.decorationSVG != nil {
                            Button("清除角花") {
                                session.draft.commentStyle.chapterBar.decorationSVG = nil
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.destructiveInk)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        withAnimation(AppMotion.snappy) {
                            session.draft.commentStyle.chapterBar = .default
                            feedbackNotice = "已恢复本章说玻璃栏默认样式"
                        }
                    } label: {
                        Text("恢复默认玻璃栏样式")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkSecondary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(editorChromePalette.cardElevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: - Reusable Inline CSS + SVG Editor Panel (Auto-Expands Deck on Focus + Asset Library Call)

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
    private func inlineCSSEditorPanel<ExtraControls: View>(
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

        VStack(alignment: .leading, spacing: 10) {
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(editorChromePalette.inkMuted)

            // One-tap editable presets (Default + Templates)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    Button("默认") {
                        cssBinding.wrappedValue = ""
                        feedbackNotice = "已恢复默认\(title)"
                    }
                    .font(.caption.weight(!hasCustom ? .semibold : .regular))
                    .foregroundStyle(!hasCustom ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(!hasCustom ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(!hasCustom ? editorChromePalette.accent : editorChromePalette.cardBorder, lineWidth: !hasCustom ? 1.1 : 0.6))
                    .buttonStyle(.plain)

                    ForEach(templates) { tpl in
                        let matched = (currentText == tpl.css)
                        Button {
                            cssBinding.wrappedValue = tpl.css
                            feedbackNotice = "已填入「\(tpl.name)」模板，可继续修改"
                        } label: {
                            HStack(spacing: 4) {
                                Text(tpl.name)
                                    .font(.caption.weight(matched ? .semibold : .medium))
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
                            .foregroundStyle(matched ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(matched ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(matched ? editorChromePalette.accent : editorChromePalette.cardBorder, lineWidth: matched ? 1.1 : 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Direct Import (.css / .styles file) + Theme Asset Library Calls (CSS & SVG)
            HStack(spacing: 8) {
                Button {
                    SystemFilePicker.present(
                        contentTypes: ExternalStylesImporter.supportedStyleTypes,
                        allowsMultipleSelection: false
                    ) { urls in
                        guard let url = urls.first else { return }
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        do {
                            let data = try Data(contentsOf: url)
                            let baseName = url.deletingPathExtension().lastPathComponent
                            let entries = try ExternalStylesImporter.parse(data: data, defaultName: baseName)
                            let chosen = ExternalStylesImporter.pickBestCSS(from: entries, for: scope)
                            cssBinding.wrappedValue = chosen
                            feedbackNotice = entries.count > 1
                                ? "已解析「\(url.lastPathComponent)」（共 \(entries.count) 组规则）并匹配填入\(title)"
                                : "已导入「\(url.lastPathComponent)」至\(title)"
                        } catch {
                            feedbackNotice = error.localizedDescription
                        }
                    }
                } label: {
                    Label("导入样式", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(editorChromePalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    assetPickerRequest = AssetPickerRequest(
                        kind: .css,
                        title: "从素材库调用 CSS 样式",
                        selectedFilename: nil,
                        preferredCSSScope: scope
                    ) { asset in
                        if let css = asset.cssContent, !css.isEmpty {
                            cssBinding.wrappedValue = css
                            feedbackNotice = "已套用素材库 CSS「\(asset.name)」"
                        }
                    }
                } label: {
                    Label("素材库 CSS", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(editorChromePalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    assetPickerRequest = AssetPickerRequest(
                        kind: .svg,
                        title: "从素材库调用 SVG 装饰",
                        selectedFilename: nil
                    ) { asset in
                        let snippet = asset.cssSnippet(for: scope)
                        if !snippet.isEmpty {
                            cssBinding.wrappedValue = snippet
                            feedbackNotice = "已套用素材库 SVG「\(asset.name)」"
                        }
                    }
                } label: {
                    Label("素材库 SVG", systemImage: "scribble.variable")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            // Monospaced CSS / SVG Code Editor (auto-expands deck on focus!)
            ZStack(alignment: .topLeading) {
                TextEditor(text: cssBinding)
                    .focused($isCodeEditorFocused)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .frame(minHeight: isDeckExpanded ? 160 : 96, maxHeight: isDeckExpanded ? 260 : 140)
                    .padding(8)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isCodeEditorFocused ? editorChromePalette.accent : editorChromePalette.cardBorder, lineWidth: isCodeEditorFocused ? 1.2 : 0.8)
                    )

                if !hasCustom {
                    Text("留空使用默认样式；点上方模板/素材库一键填入，或直接编写 CSS / SVG…")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(editorChromePalette.inkMuted.opacity(0.85))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }

            // Quick CSS snippets + Format / Strip Comments + Copy / Clear + Done Keyboard Button
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if isCodeEditorFocused {
                        Button("收起键盘") {
                            isCodeEditorFocused = false
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.primaryButtonFg)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(editorChromePalette.accent, in: Capsule())
                        .buttonStyle(.plain)
                    }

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
                        Button("格式化") {
                            cssBinding.wrappedValue = ReaderCSSStyleSheet.formatCSS(currentText)
                            feedbackNotice = "已自动缩进并格式化 CSS"
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(editorChromePalette.cardElevated, in: Capsule())
                        .buttonStyle(.plain)

                        Button("去注释") {
                            cssBinding.wrappedValue = ReaderCSSStyleSheet.stripCommentsAndCompact(currentText)
                            feedbackNotice = "已移除注释并整理 CSS"
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(editorChromePalette.cardElevated, in: Capsule())
                        .buttonStyle(.plain)

                        Button("存入素材库") {
                            let themeName = session.draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            let assetName = themeName.isEmpty ? title : "\(themeName) · \(title)"
                            do {
                                _ = try themeManager.assetStore.saveLibraryCSS(
                                    name: assetName,
                                    rawCSS: currentText,
                                    scope: scope,
                                    sourcePackID: session.draft.id,
                                    groupName: themeName.isEmpty ? nil : themeName
                                )
                                themeManager.bumpAssetLibraryRevision()
                                feedbackNotice = "已将「\(title)」存入 CSS 素材库"
                            } catch {
                                feedbackNotice = error.localizedDescription
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(editorChromePalette.accent.opacity(0.10), in: Capsule())
                        .buttonStyle(.plain)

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

            // CSS Variable Quick Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    Text("变量")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(editorChromePalette.inkMuted)
                    ForEach(ReaderCSSStyleSheet.commonVariableChips, id: \.label) { chip in
                        Button(chip.label) {
                            let sep = currentText.isEmpty || currentText.hasSuffix("\n") || currentText.hasSuffix(" ") ? "" : " "
                            cssBinding.wrappedValue = currentText + sep + chip.code
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(editorChromePalette.cardElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.5))
                        .buttonStyle(.plain)
                    }
                }
            }

            // Live Parser Diagnostics Bar with Line Excerpts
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
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(parsed.diagnostics.prefix(4)) { diag in
                            let excerpt = ReaderCSSStyleSheet.lineExcerpt(in: currentText, line: diag.line)
                            Button {
                                if let excerpt {
                                    UIPasteboard.general.string = excerpt
                                    feedbackNotice = "已复制第 \(diag.line) 行源码以便定位修改"
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(diag.severity == .error ? editorChromePalette.destructiveInk : editorChromePalette.accent)
                                        Text("第 \(diag.line) 行：\(diag.message)")
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(editorChromePalette.inkPrimary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    if let excerpt {
                                        Text(excerpt)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(editorChromePalette.inkMuted)
                                            .lineLimit(1)
                                            .padding(.leading, 18)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(editorChromePalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            extraControls()
        }
    }

    // MARK: - Deck Card 8: Reader Free-Drag Header & Footer Editor

    var headerFooterControls: some View {
        let hf = session.draft.headerFooter
        let bodyWidgets = hf.layoutMode == .freeCanvas ? hf.freeWidgets : hf.seededFreeWidgetsFromClassic()
        let firstCount = (hf.layoutMode == .freeCanvas && hf.useSeparateFirstPageLayout)
            ? hf.firstPageWidgets.count
            : bodyWidgets.count

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("全屏自由拖拽页眉页脚")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    Button("恢复默认") {
                        var reset = ReaderHeaderFooterConfig.default
                        reset.layoutMode = .freeCanvas
                        reset.freeWidgets = reset.seededFreeWidgetsFromClassic()
                        reset.firstPageWidgets = reset.seededFirstPageWidgetsFromClassic()
                        session.draft.headerFooter = reset
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.accent)
                    .buttonStyle(.plain)
                }

                Button {
                    showFreeMarginCanvasEditor = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "rectangle.topthird.inset.filled")
                            .font(.subheadline.weight(.semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("进入全屏自由拖拽画布")
                                .font(.subheadline.weight(.semibold))
                            Text("添加时间/电量/进度等 21 类组件，自由拖动与首页/正文独立配置")
                                .font(.caption2)
                                .opacity(0.86)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(editorChromePalette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)
                    .background(editorChromePalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Text("首页 \(firstCount) 项 · 正文 \(bodyWidgets.count) 项")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                    Spacer()
                    Text("页眉 \(Int(hf.headerHeight.rounded()))pt · 页脚 \(Int(hf.footerHeight.rounded()))pt")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(editorChromePalette.inkMuted)
                }

                if !bodyWidgets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(bodyWidgets) { w in
                                HStack(spacing: 4) {
                                    Image(systemName: w.kind.systemImage)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(editorChromePalette.accent)
                                    Text(w.kind.displayName)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(editorChromePalette.inkPrimary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(editorChromePalette.cardSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.6))
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 12) {
                labeledSlider("页眉区域高度", valueText: "\(Int(session.draft.headerFooter.headerHeight.rounded())) pt") {
                    Slider(value: $session.draft.headerFooter.headerHeight, in: 14...72, step: 1)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("页脚区域高度", valueText: "\(Int(session.draft.headerFooter.footerHeight.rounded())) pt") {
                    Slider(value: $session.draft.headerFooter.footerHeight, in: 14...72, step: 1)
                        .tint(editorChromePalette.accent)
                }

                Divider().opacity(0.3)

                labeledSlider("默认字号", valueText: String(format: "%.1f pt", session.draft.headerFooter.fontSize)) {
                    Slider(value: $session.draft.headerFooter.fontSize, in: 9...15, step: 0.5)
                        .tint(editorChromePalette.accent)
                }

                labeledSlider("默认淡隐透明度", valueText: "\(themeSafeInt(session.draft.headerFooter.opacity * 100))%") {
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

                VStack(alignment: .leading, spacing: 10) {
                    Text("底部阅读进度条")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)

                    Picker("进度条", selection: $session.draft.headerFooter.progressBarStyle) {
                        ForEach(ReaderProgressBarStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    if session.draft.headerFooter.progressBarStyle != .hidden {
                        labeledSlider(
                            "进度条高度",
                            valueText: String(format: "%.1f pt", session.draft.headerFooter.progressBarHeight)
                        ) {
                            Slider(value: $session.draft.headerFooter.progressBarHeight, in: 1.0...8.0, step: 0.5)
                                .tint(editorChromePalette.accent)
                        }

                        labeledSlider(
                            "进度条圆角",
                            valueText: String(format: "%.1f pt", session.draft.headerFooter.progressBarCornerRadius)
                        ) {
                            Slider(value: $session.draft.headerFooter.progressBarCornerRadius, in: 0.0...4.0, step: 0.5)
                                .tint(editorChromePalette.accent)
                        }

                        labeledSlider(
                            "进度条宽度比例",
                            valueText: "\(themeSafeInt(session.draft.headerFooter.progressBarWidthRatio * 100))%"
                        ) {
                            Slider(value: $session.draft.headerFooter.progressBarWidthRatio, in: 0.20...1.0, step: 0.05)
                                .tint(editorChromePalette.accent)
                        }

                        optionalColorPickerRow(
                            title: "进度填充色",
                            hex: $session.draft.headerFooter.progressBarFillColorHex,
                            fallbackColor: previewPalette.accent
                        )

                        optionalColorPickerRow(
                            title: "进度轨道底色",
                            hex: $session.draft.headerFooter.progressBarTrackColorHex,
                            fallbackColor: previewPalette.cardBorder
                        )
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Deck Card 7: Interactive 28-Slot Icon Customization

    var iconSlotControls: some View {
        VStack(spacing: 12) {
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
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            savedIconPacksCard

            ForEach(ThemeIconGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.rawValue)
                        .font(.caption.weight(.semibold))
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
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)

                            if idx < slots.count - 1 {
                                Divider().opacity(0.3).padding(.leading, 46)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private var savedIconPacksCard: some View {
        let packStore = ThemeIconPackStore.shared
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("全局图标套装（保存 / 套用 / ZIP 导入）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                Spacer()
            }

            HStack(spacing: 8) {
                Button {
                    guard !session.draft.iconOverrides.isEmpty else {
                        feedbackNotice = "当前尚未自定义任何图标，请先修改或导入后再保存套装"
                        return
                    }
                    let themeName = session.draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let saved = packStore.savePack(
                        name: themeName.isEmpty ? "我的图标套装" : "\(themeName) 图标组",
                        overrides: session.draft.iconOverrides
                    )
                    feedbackNotice = "已保存图标套装「\(saved.name)」（含 \(saved.overrides.count) 枚图标）"
                } label: {
                    Label("存为套装", systemImage: "tray.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    SystemFilePicker.present(
                        contentTypes: ThemeIconPackStore.supportedZipTypes,
                        allowsMultipleSelection: false
                    ) { urls in
                        guard let url = urls.first else { return }
                        do {
                            let summary = try packStore.importZipIconPack(from: url, assetStore: themeManager.assetStore)
                            for (k, v) in summary.pack.overrides {
                                session.draft.iconOverrides[k] = v
                            }
                            feedbackNotice = "已从 ZIP 匹配导入 \(summary.matchedCount) 枚图标并存为「\(summary.pack.name)」"
                        } catch {
                            feedbackNotice = error.localizedDescription
                        }
                    }
                } label: {
                    Label("ZIP 批量导入", systemImage: "doc.zipper")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.7)
                        )
                }
                .buttonStyle(.plain)
            }

            if !packStore.packs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(packStore.packs) { savedPack in
                            Button {
                                session.draft.iconOverrides = savedPack.overrides
                                feedbackNotice = "已套用图标套装「\(savedPack.name)」（\(savedPack.overrides.count) 枚）"
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "square.grid.2x2.fill")
                                        .font(.caption2)
                                        .foregroundStyle(editorChromePalette.accent)
                                    Text(savedPack.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(editorChromePalette.inkPrimary)
                                        .lineLimit(1)
                                    Text("\(savedPack.overrides.count)")
                                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(editorChromePalette.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(editorChromePalette.cardElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    packStore.deletePack(id: savedPack.id)
                                    feedbackNotice = "已删除图标套装「\(savedPack.name)」"
                                } label: {
                                    Label("删除套装", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func iconOverrideSubtitle(for slot: ThemeIconSlot) -> String {
        guard let ov = session.draft.iconOverrides[slot.rawValue] else {
            return "默认图标（\(slot.defaultSymbol)）"
        }
        if ov.imageFilename != nil {
            return ov.useOriginalColors ? "素材库/相册图片（原色）" : "素材库/相册图片（主题着色）"
        }
        if let sym = ov.symbolName, !sym.isEmpty {
            return "SF Symbol：\(sym)"
        }
        return "默认图标"
    }
}
