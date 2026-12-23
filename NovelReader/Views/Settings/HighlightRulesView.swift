import SwiftData
import SwiftUI

/// Management UI for automatic prose highlight rules (accessible from both Settings and inside ReaderView).
struct HighlightRulesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    var currentBookID: UUID? = nil
    var currentBookTitle: String = ""
    var sampleTextForScan: String = ""
    var isSheet: Bool = false

    @State private var store = HighlightRuleStore.shared
    @State private var editingRule: HighlightRule?
    @State private var showNewRuleSheet = false
    @State private var showCharacterScanner = false
    @State private var showImportAlert = false
    @State private var importCodeInput = ""
    @State private var bannerMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Group {
            if isSheet {
                NavigationStack {
                    contentBody
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("完成") { dismiss() }
                                    .foregroundStyle(palette.accent)
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    showNewRuleSheet = true
                                } label: {
                                    Image(systemName: "plus")
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                }
            } else {
                contentBody
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showNewRuleSheet = true
                            } label: {
                                Label("新增", systemImage: "plus")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .hidesMainDock()
            }
        }
        .sheet(isPresented: $showNewRuleSheet) {
            HighlightRuleEditorSheet(
                initialRule: HighlightRule(
                    name: "",
                    pattern: "",
                    isRegex: false,
                    colorHex: HighlightInkColor.cinnabar.hex,
                    style: .textColor,
                    isEnabled: true,
                    scope: ""
                ),
                currentBookTitle: currentBookTitle,
                isNew: true
            ) { saved in
                store.add(saved)
            }
        }
        .sheet(item: $editingRule) { rule in
            HighlightRuleEditorSheet(
                initialRule: rule,
                currentBookTitle: currentBookTitle,
                isNew: false
            ) { saved in
                store.update(saved)
            }
        }
        .sheet(isPresented: $showCharacterScanner) {
            CharacterNameScannerSheet(
                initialText: sampleTextForScan,
                currentBookTitle: currentBookTitle,
                currentBookID: currentBookID
            ) { newRules in
                var added = 0
                for rule in newRules {
                    if !store.rules.contains(where: { $0.pattern == rule.pattern && $0.scope == rule.scope }) {
                        store.add(rule)
                        added += 1
                    }
                }
                showBanner(added > 0 ? "已生成 \(added) 条人物高亮规则" : "所选人物规则已存在")
            }
        }
        .alert("导入高亮规则口令 / JSON", isPresented: $showImportAlert) {
            TextField("粘贴 guanye-hl://... 或 JSON", text: $importCodeInput)
            Button("取消", role: .cancel) { importCodeInput = "" }
            Button("导入") {
                importFromRawString(importCodeInput)
                importCodeInput = ""
            }
        } message: {
            Text("支持导入他人分享的高亮规则口令或 JSON，重复规则会自动去重。")
        }
    }

    private func showBanner(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            bannerMessage = text
        }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            await MainActor.run {
                if bannerMessage == text {
                    withAnimation(.easeInOut(duration: 0.2)) { bannerMessage = nil }
                }
            }
        }
    }

    private func applyGenrePack(_ pack: HighlightRulePack) {
        var added = 0
        for tpl in pack.rules {
            if !store.rules.contains(where: { $0.pattern == tpl.pattern && $0.style == tpl.style }) {
                let copy = HighlightRule(
                    name: tpl.name,
                    pattern: tpl.pattern,
                    isRegex: tpl.isRegex,
                    colorHex: tpl.colorHex,
                    style: tpl.style,
                    isEnabled: true,
                    scope: ""
                )
                store.add(copy)
                added += 1
            }
        }
        showBanner(added > 0 ? "已套用「\(pack.name)」（新增 \(added) 条）" : "「\(pack.name)」规则均已存在")
    }

    private func exportRulesToClipboard() {
        guard let code = HighlightRulePack.exportShareCode(from: store.rules) else {
            showBanner("暂无可导出的高亮规则")
            return
        }
        UIPasteboard.general.string = code
        showBanner("已复制 \(store.rules.count) 条高亮规则分享口令")
    }

    private func importFromRawString(_ raw: String) {
        guard let imported = HighlightRulePack.importRules(from: raw) else {
            showBanner("未识别到有效的高亮规则口令或 JSON")
            return
        }
        var added = 0
        for rule in imported {
            if !store.rules.contains(where: { $0.pattern == rule.pattern && $0.style == rule.style && $0.scope == rule.scope }) {
                store.add(rule)
                added += 1
            }
        }
        showBanner(added > 0 ? "已导入 \(added) 条高亮规则" : "规则均已存在，未重复添加")
    }

    private var contentBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let bannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(bannerMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .studyCard(palette, cornerRadius: 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // 0. Quick Toolbox: Offline Character Scanner + AI Archive Import + Share/Import
                HStack(spacing: 8) {
                    Button {
                        showCharacterScanner = true
                    } label: {
                        Label("扫描高频人名", systemImage: "person.crop.rectangle.stack")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if let bookID = currentBookID, !currentBookTitle.isEmpty {
                        Button {
                            let chars = BookCharacterStore.entries(
                                bookID: bookID,
                                throughChapterIndex: Int.max,
                                in: modelContext
                            ).map(\.name)
                            let codex = WorldbuildingCodexStore.shared.entries(for: bookID).map(\.name)
                            let count = store.importFromAIArchive(
                                characterNames: chars,
                                codexNames: codex,
                                bookTitle: currentBookTitle
                            )
                            if chars.isEmpty && codex.isEmpty {
                                showBanner("本书暂无 AI 伴读档案，请先在伴读页收集")
                            } else {
                                showBanner(count > 0 ? "已同步 \(count) 组 AI 人物/设定高亮规则" : "AI 档案高亮规则已是最新")
                            }
                        } label: {
                            Label("AI 档案导入", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .studyCard(palette, cornerRadius: 12)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        exportRulesToClipboard()
                    } label: {
                        Label("分享口令", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .studyCard(palette, cornerRadius: 12)
                    }
                    .buttonStyle(.plain)

                    Button {
                        if let clip = UIPasteboard.general.string, clip.hasPrefix(HighlightRulePack.sharePrefix) {
                            importFromRawString(clip)
                        } else {
                            importCodeInput = UIPasteboard.general.string ?? ""
                            showImportAlert = true
                        }
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .studyCard(palette, cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                }

                // 0b. Curated Genre Rule Packs
                VStack(alignment: .leading, spacing: 10) {
                    Text("流派规则套装（一键配齐）")
                        .font(.bookSerif(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.leading, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(HighlightRulePack.curatedGenrePacks) { pack in
                                let packColor = UIColor(hexString: pack.accentHex).map { Color(uiColor: $0) } ?? palette.accent
                                Button {
                                    applyGenrePack(pack)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: pack.systemImage)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(packColor)
                                            Text(pack.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                        }
                                        Text(pack.subtitle)
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // 1. Starter Templates Quick Strip (2-row horizontal gallery)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("常用高亮模板（一键添加）")
                            .font(.bookSerif(size: 15, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("共 \(HighlightRule.starterTemplates.count) 套")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(
                            rows: [GridItem(.fixed(36), spacing: 8), GridItem(.fixed(36), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(HighlightRule.starterTemplates) { tpl in
                                let dotColor = UIColor(hexString: tpl.colorHex).map { Color(uiColor: $0) } ?? palette.accent
                                let alreadyAdded = store.rules.contains(where: { $0.pattern == tpl.pattern && $0.style == tpl.style })
                                Button {
                                    guard !alreadyAdded else { return }
                                    let copy = HighlightRule(
                                        name: tpl.name,
                                        pattern: tpl.pattern,
                                        isRegex: tpl.isRegex,
                                        colorHex: tpl.colorHex,
                                        style: tpl.style,
                                        isEnabled: true,
                                        scope: ""
                                    )
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        store.add(copy)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(dotColor)
                                            .frame(width: 8, height: 8)
                                        Text(tpl.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(alreadyAdded ? palette.inkMuted : palette.inkPrimary)
                                        Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.caption2)
                                            .foregroundStyle(alreadyAdded ? palette.inkMuted : palette.accent)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .studyCard(palette, cornerRadius: 999)
                                    .opacity(alreadyAdded ? 0.72 : 1.0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                // 2. Active Rules List
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("我的高亮规则（\(store.rules.count)）")
                            .font(.bookSerif(size: 15, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("\(store.enabledCount) 条已启用")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 4)

                    if store.rules.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "highlighter")
                                .font(.system(size: 32))
                                .foregroundStyle(palette.accent.opacity(0.75))
                            Text("尚未添加正文高亮规则")
                                .font(.bookSerif(size: 16, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("支持高亮主角/人物名、中文对话、系统提示框【】或任意正则表达式，在翻页与滚动阅读模式中均实时生效。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .multilineTextAlignment(.center)
                            Button {
                                showNewRuleSheet = true
                            } label: {
                                Label("新建高亮规则", systemImage: "plus")
                            }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 18)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(store.rules) { rule in
                                ruleRowCard(rule)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .studyCanvas(palette)
        .navigationTitle("正文高亮规则")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ruleRowCard(_ rule: HighlightRule) -> some View {
        let swatch = UIColor(hexString: rule.colorHex).map { Color(uiColor: $0) } ?? palette.accent
        return HStack(spacing: 12) {
            Button {
                editingRule = rule
            } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(swatch.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: rule.style.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(swatch)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(rule.name.isEmpty ? "未命名规则" : rule.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)

                            Text(rule.style.displayName)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(swatch)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(swatch.opacity(0.12), in: Capsule())

                            if rule.isRegex {
                                Text("正则")
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(palette.cardElevated, in: Capsule())
                            }
                        }

                        Text(rule.pattern)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)

                        if !rule.scope.isEmpty {
                            Text("仅限《\(rule.scope)》")
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { _ in store.toggle(rule.id) }
            ))
            .labelsHidden()
            .tint(palette.accent)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    store.delete(rule.id)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除规则")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .studyCard(palette, cornerRadius: 16)
    }
}

// MARK: - Add / Edit Highlight Rule Sheet

private struct HighlightRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var draft: HighlightRule
    let currentBookTitle: String
    let isNew: Bool
    let onSave: (HighlightRule) -> Void

    init(
        initialRule: HighlightRule,
        currentBookTitle: String,
        isNew: Bool,
        onSave: @escaping (HighlightRule) -> Void
    ) {
        _draft = State(initialValue: initialRule)
        self.currentBookTitle = currentBookTitle
        self.isNew = isNew
        self.onSave = onSave
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var swatchColor: Color {
        UIColor(hexString: draft.colorHex).map { Color(uiColor: $0) } ?? palette.accent
    }

    private var canSave: Bool {
        !draft.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    previewCard
                    namePatternCard
                    styleColorCard
                    scopeCard
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle(isNew ? "新建高亮规则" : "编辑高亮规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        var toSave = draft
                        if toSave.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            toSave.name = String(toSave.pattern.prefix(12))
                        }
                        onSave(toSave)
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(canSave ? palette.accent : palette.inkMuted)
                    .disabled(!canSave)
                }
            }
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("实时预览")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
            Text(previewAttributedSample)
                .font(.bookSerif(size: 15, weight: .regular))
                .lineSpacing(6)
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .studyCard(palette, cornerRadius: 14)
        }
    }

    private var namePatternCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("规则名称")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField("例如：主角名 / 重要法宝 / 对话染色", text: $draft.name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(draft.isRegex ? "正则表达式" : "关键词（多个词可用 、 , | 隔开）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                TextField(
                    draft.isRegex ? #"[“「][^”」\n]+[”」]"# : "例如：沈清秋、铜鱼符、长安",
                    text: $draft.pattern
                )
                .font(.system(size: 14, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            Toggle("启用正则表达式模式", isOn: $draft.isRegex)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var styleColorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("高亮呈现方式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(HighlightRuleStyle.allCases) { style in
                    let selected = (draft.style == style)
                    Button {
                        draft.style = style
                    } label: {
                        Label(style.displayName, systemImage: style.systemImage)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.3)

            HStack(spacing: 10) {
                Text("高亮颜色")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)

                Spacer()

                ForEach(HighlightInkColor.allCases) { ink in
                    let selected = draft.colorHex.caseInsensitiveCompare(ink.hex) == .orderedSame
                    let inkColor = UIColor(hexString: ink.hex).map { Color(uiColor: $0) } ?? palette.accent
                    Button {
                        draft.colorHex = ink.hex
                    } label: {
                        Circle()
                            .fill(inkColor)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle().strokeBorder(palette.inkPrimary, lineWidth: selected ? 2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ink.displayName)
                }

                ColorPicker("", selection: Binding(
                    get: { swatchColor },
                    set: { newColor in
                        draft.colorHex = UIColor(newColor).hexString
                    }
                ), supportsOpacity: false)
                .labelsHidden()
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var scopeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("生效范围（留空则全部书籍生效）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if !currentBookTitle.isEmpty {
                    Button(draft.scope == currentBookTitle ? "改为全局" : "仅限本书") {
                        draft.scope = (draft.scope == currentBookTitle) ? "" : currentBookTitle
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }

            TextField("留空 = 全局生效，或输入书名关键字", text: $draft.scope)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var previewAttributedSample: AttributedString {
        let sample = "次日破晓，沈清秋翻开《太虚剑典》笑道：“筑基圆满，灵力+500点，怎会如此？！”轰然间［瞬步］发动（握紧铜鱼符），【系统提示：获得1000上品灵石】〈SCP-07〉"
        var attr = AttributedString(sample)
        var previewRule = draft
        previewRule.isEnabled = true
        let nsRanges = previewRule.matchRanges(in: sample)
        for ns in nsRanges {
            if let r = Range(ns, in: sample),
               let s = AttributedString.Index(r.lowerBound, within: attr),
               let e = AttributedString.Index(r.upperBound, within: attr) {
                switch previewRule.style {
                case .textColor:
                    attr[s..<e].foregroundColor = swatchColor
                case .backgroundTint:
                    attr[s..<e].backgroundColor = swatchColor.opacity(0.22)
                case .underline:
                    attr[s..<e].underlineStyle = .single
                    attr[s..<e].underlineColor = UIColor(swatchColor)
                case .liquidGlassPill:
                    attr[s..<e].backgroundColor = swatchColor.opacity(0.18)
                    attr[s..<e].foregroundColor = swatchColor
                case .highlighterStroke:
                    attr[s..<e].backgroundColor = swatchColor.opacity(0.32)
                case .boldEmphasis:
                    attr[s..<e].foregroundColor = swatchColor
                    attr[s..<e].font = .bookSerif(size: 15, weight: .semibold)
                }
            }
        }
        return attr
    }
}
