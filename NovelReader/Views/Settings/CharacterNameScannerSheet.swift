import SwiftUI

/// Offline character-name scanner sheet that extracts frequent character names from
/// chapter text (via `CharacterNameScanner`) and batch-creates book-scoped highlight rules,
/// plus 1-tap gender-aware syncing to the book's multi-character TTS voice cast.
struct CharacterNameScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let initialText: String
    let currentBookTitle: String
    var currentBookID: UUID? = nil
    let onCommitRules: ([HighlightRule]) -> Void

    @State private var inputText: String
    @State private var candidates: [DiscoveredCharacterCandidate] = []
    @State private var selectedNames: Set<String> = []
    @State private var separateColorPerCharacter = true
    @State private var selectedStyle: HighlightRuleStyle = .liquidGlassPill
    @State private var scopeToCurrentBook = true
    @State private var hasScanned = false
    @State private var syncedCastPreview: [(character: String, voiceID: String, gender: TTSMultiCharacterCastStore.GenderHint)] = []

    init(
        initialText: String,
        currentBookTitle: String,
        currentBookID: UUID? = nil,
        onCommitRules: @escaping ([HighlightRule]) -> Void
    ) {
        self.initialText = initialText
        self.currentBookTitle = currentBookTitle
        self.currentBookID = currentBookID
        self.onCommitRules = onCommitRules
        _inputText = State(initialValue: initialText)
        _scopeToCurrentBook = State(initialValue: !currentBookTitle.isEmpty)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var selectedCandidates: [DiscoveredCharacterCandidate] {
        candidates.filter { selectedNames.contains($0.name) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if initialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pasteSourceCard
                    }

                    if hasScanned && candidates.isEmpty {
                        emptyResultCard
                    } else if !candidates.isEmpty {
                        discoveredListCard
                        optionsCard
                        if currentBookID != nil {
                            ttsCastSyncCard
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("扫描高频人名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("生成规则（\(selectedNames.count)）") {
                        commitSelected()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selectedNames.isEmpty ? palette.inkMuted : palette.accent)
                    .disabled(selectedNames.isEmpty)
                }
            }
            .onAppear {
                if !initialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasScanned {
                    runScan()
                }
            }
        }
    }

    private var pasteSourceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("粘贴任意章节正文以离线识别人物")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Button("粘贴剪贴板") {
                    if let clip = UIPasteboard.general.string {
                        inputText = clip
                        runScan()
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }

            TextEditor(text: $inputText)
                .font(.caption)
                .frame(minHeight: 96, maxHeight: 140)
                .padding(8)
                .scrollContentBackground(.hidden)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                runScan()
            } label: {
                Label("离线扫描高频人名", systemImage: "person.crop.rectangle.stack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var emptyResultCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.slash")
                .font(.title2)
                .foregroundStyle(palette.inkMuted)
            Text("未在当前文本中识别到高频人物名")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("建议在阅读器内打开包含对话的正文章节，或粘贴更长的章节片段后重试。")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 16)
    }

    private var discoveredListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("识别到 \(candidates.count) 位高频人物")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Button(selectedNames.count == candidates.count ? "取消全选" : "全选") {
                    if selectedNames.count == candidates.count {
                        selectedNames.removeAll()
                    } else {
                        selectedNames = Set(candidates.map(\.name))
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(candidates) { item in
                    let isSelected = selectedNames.contains(item.name)
                    let tint = UIColor(hexString: item.suggestedColorHex).map { Color(uiColor: $0) } ?? palette.accent
                    Button {
                        if isSelected {
                            selectedNames.remove(item.name)
                        } else {
                            selectedNames.insert(item.name)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tint)
                                .frame(width: 7, height: 7)
                            Text(item.name)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? tint : palette.inkPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(item.occurrences)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? tint.opacity(0.14) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? tint : .clear, lineWidth: 1.2)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .lightweightStudySurface(palette, cornerRadius: 16)
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("生成方式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("高亮样式", selection: $selectedStyle) {
                ForEach(HighlightRuleStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.menu)
            .tint(palette.accent)

            Toggle("按角色自动分配独立颜色", isOn: $separateColorPerCharacter)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            if !currentBookTitle.isEmpty {
                Toggle("仅对《\(currentBookTitle)》生效", isOn: $scopeToCurrentBook)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var ttsCastSyncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.badge.mic")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("多角色听书声优库联动")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
            }

            Text("一键将已选角色按上下文性别线索分配 Edge / OpenAI 音色并同步至本书多角色听书配音表。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            Button {
                syncSelectedToTTSCast()
            } label: {
                Label("同步至多角色听书配音表（\(selectedNames.count) 位）", systemImage: "person.wave.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(selectedNames.isEmpty)

            if !syncedCastPreview.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已同步配音预览")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    ForEach(syncedCastPreview, id: \.character) { item in
                        HStack(spacing: 8) {
                            Text(item.character)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text(item.gender == .female ? "女声" : (item.gender == .male ? "男声" : "默认"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.inkMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.cardElevated, in: Capsule())
                            Text(item.voiceID)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                }
                .padding(10)
                .background(palette.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func syncSelectedToTTSCast() {
        guard let bookID = currentBookID else { return }
        let names = selectedCandidates.map(\.name)
        guard !names.isEmpty else { return }
        let store = TTSMultiCharacterCastStore.shared
        store.isEnabled = true
        let engine = TTSEngineConfigStore().activeEngine
        let assigned = store.autoCastCharacters(
            names,
            contextText: inputText,
            for: bookID,
            engine: engine
        )
        withAnimation(.easeInOut(duration: 0.2)) {
            syncedCastPreview = assigned
        }
    }

    private func runScan() {
        let found = CharacterNameScanner.scan(text: inputText)
        candidates = found
        selectedNames = Set(found.prefix(6).map(\.name))
        hasScanned = true
    }

    private func commitSelected() {
        let chosen = selectedCandidates
        guard !chosen.isEmpty else { return }
        let scope = scopeToCurrentBook ? currentBookTitle : ""
        let rules: [HighlightRule]
        if separateColorPerCharacter {
            rules = chosen.map { item in
                HighlightRule(
                    name: "人物 · \(item.name)",
                    pattern: item.name,
                    isRegex: false,
                    colorHex: item.suggestedColorHex,
                    style: selectedStyle,
                    isEnabled: true,
                    scope: scope
                )
            }
        } else {
            let joined = chosen.map(\.name).joined(separator: "、")
            let titlePrefix = currentBookTitle.isEmpty ? "群像人名" : "\(currentBookTitle) · 人物"
            rules = [
                HighlightRule(
                    name: titlePrefix,
                    pattern: joined,
                    isRegex: false,
                    colorHex: HighlightInkColor.indigo.hex,
                    style: selectedStyle,
                    isEnabled: true,
                    scope: scope
                )
            ]
        }
        onCommitRules(rules)
        dismiss()
    }
}
