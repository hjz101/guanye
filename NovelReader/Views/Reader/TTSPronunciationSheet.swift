import SwiftUI

/// Entry card embedded inside `audioEnhancementsSheet` so users can inspect active rules
/// and jump straight into the TTS pronunciation dictionary without polluting parent state.
struct TTSPronunciationEntryCard: View {
    let palette: AppSkinPalette
    let bookID: UUID?
    let bookTitle: String?
    var onRulesChanged: () -> Void = {}

    @State private var store = TTSPronunciationStore.shared
    @State private var showSheet = false

    var body: some View {
        let activeCount = store.activeRuleCount(for: bookID)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("多音字 / 专有名词纠音词典")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text(activeCount > 0 ? "已生效 \(activeCount) 条 · 仅改朗读发音，不改正文与导出" : "仅改朗读读音（如 单于→蝉于），不污染正文")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 8)
                Button {
                    showSheet = true
                } label: {
                    Text("管理")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
        .sheet(isPresented: $showSheet) {
            TTSPronunciationDictionarySheet(
                palette: palette,
                bookID: bookID,
                bookTitle: bookTitle,
                onRulesChanged: onRulesChanged
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// Interactive editor for global and per-book TTS-only pronunciation rules.
struct TTSPronunciationDictionarySheet: View {
    @Environment(\.dismiss) private var dismiss

    let palette: AppSkinPalette
    let bookID: UUID?
    let bookTitle: String?
    var initialExcerpt: String? = nil
    var onRulesChanged: () -> Void = {}

    @State private var store = TTSPronunciationStore.shared
    @State private var sourceInput: String = ""
    @State private var spokenInput: String = ""
    @State private var noteInput: String = ""
    @State private var scopeToCurrentBook: Bool = false
    @State private var feedbackText: String? = nil

    private var bookRules: [TTSPronunciationRule] {
        guard let bookID else { return [] }
        return store.rules.filter { $0.bookID == bookID }
    }

    private var globalRules: [TTSPronunciationRule] {
        store.rules.filter { $0.bookID == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Master toggle + built-in classic preset pack
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { store.isEnabled },
                            set: { newVal in
                                store.isEnabled = newVal
                                onRulesChanged()
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用 TTS 专属纠音")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("仅在语音合成前替换读音，正文排版与 EPUB 导出保持原字不变")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)

                        Divider().opacity(0.35)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("古风 / 历史常用多音字预设")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("单于、龟兹、长孙、阿房宫、吐蕃、重瞳等 \(TTSPronunciationStore.builtInClassicPresets.count) 组")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer(minLength: 8)
                            Button {
                                let added = store.installClassicPresets()
                                feedbackText = added > 0 ? "已导入 \(added) 条常用多音字预设" : "常用多音字预设均已存在"
                                if added > 0 { onRulesChanged() }
                            } label: {
                                Text("一键导入")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(palette.primaryButtonBg, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // Optional paragraph reference when invoked from transcript long-press
                    if let excerpt = initialExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines), !excerpt.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("当前段落原文（可长按复制其中生僻词填入下方）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                            Text(excerpt)
                                .font(.footnote)
                                .foregroundStyle(palette.inkSecondary)
                                .textSelection(.enabled)
                                .lineLimit(4)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                    }

                    // Quick add form
                    VStack(alignment: .leading, spacing: 10) {
                        Text("添加纠音规则")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)

                        HStack(spacing: 10) {
                            TextField("原词（如 单于）", text: $sourceInput)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 42)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(palette.inkPrimary)

                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.inkMuted)

                            TextField("改读为（如 蝉于）", text: $spokenInput)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 42)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(palette.inkPrimary)
                        }

                        TextField("备注（可选，例如 匈奴君主）", text: $noteInput)
                            .textFieldStyle(.plain)
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 38)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(palette.inkPrimary)

                        if let bookTitle, bookID != nil {
                            Picker("作用域", selection: $scopeToCurrentBook) {
                                Text("全部书籍").tag(false)
                                Text("仅《\(String(bookTitle.prefix(10)))》").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }

                        Button {
                            let ok = store.upsertRule(
                                source: sourceInput,
                                spoken: spokenInput,
                                bookID: scopeToCurrentBook ? bookID : nil,
                                note: noteInput
                            )
                            if ok {
                                feedbackText = "已保存「\(sourceInput.trimmingCharacters(in: .whitespacesAndNewlines)) → \(spokenInput.trimmingCharacters(in: .whitespacesAndNewlines))」"
                                sourceInput = ""
                                spokenInput = ""
                                noteInput = ""
                                onRulesChanged()
                            } else {
                                feedbackText = "请填写不同的原词与读音"
                            }
                        } label: {
                            Label("保存规则", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(
                            sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || spokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    if let feedbackText {
                        Text(feedbackText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }

                    if !bookRules.isEmpty {
                        rulesSection(title: "本书专属（优先匹配）", rules: bookRules)
                    }

                    if !globalRules.isEmpty {
                        rulesSection(title: "全局纠音词典（\(globalRules.count) 条）", rules: globalRules)
                    } else if bookRules.isEmpty {
                        Text("还没有纠音规则。可点击上方「一键导入」载入常见历史/古风多音字，或手动添加专属人名地名。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .studyCanvas(palette)
            .navigationTitle("TTS 纠音词典")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                if initialExcerpt != nil && bookID != nil {
                    scopeToCurrentBook = true
                }
            }
        }
    }

    @ViewBuilder
    private func rulesSection(title: String, rules: [TTSPronunciationRule]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(rules.enumerated()), id: \.element.id) { idx, rule in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rule.source)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(rule.isEnabled ? palette.inkPrimary : palette.inkMuted)
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Text(rule.spoken)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(rule.isEnabled ? palette.accent : palette.inkMuted)
                            }
                            if !rule.note.isEmpty {
                                Text(rule.note)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        Spacer(minLength: 8)
                        Button {
                            store.toggleRule(id: rule.id)
                            onRulesChanged()
                        } label: {
                            Image(systemName: rule.isEnabled ? "checkmark.circle.fill" : "circle")
                                .font(.body)
                                .foregroundStyle(rule.isEnabled ? palette.accent : palette.inkMuted)
                                .frame(minWidth: 36, minHeight: 36)
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            store.deleteRule(id: rule.id)
                            onRulesChanged()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .frame(minWidth: 36, minHeight: 36)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    if idx < rules.count - 1 {
                        Divider().opacity(0.3).padding(.leading, 12)
                    }
                }
            }
            .studyCard(palette, cornerRadius: 16)
        }
    }
}
