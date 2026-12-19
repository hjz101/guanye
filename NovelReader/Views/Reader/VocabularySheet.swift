import SwiftUI
import Translation

/// Instant translation & vocabulary notebook sheet ("划词即译与外文生词本").
/// Uses Apple's native offline-capable `Translation` presentation alongside optional AI contextual translation.
struct VocabularySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    var initialText: String = ""
    var contextSentence: String = ""
    var bookTitle: String = ""
    var chapterTitle: String = ""

    @State private var store = VocabularyStore.shared
    @State private var queryWord: String = ""
    @State private var translationText: String = ""
    @State private var showSystemTranslation = false
    @State private var isAITranslating = false
    @State private var aiError: String? = nil
    @State private var filterMode: FilterMode = .unmastered
    @State private var searchText: String = ""
    @State private var isFlashcardMode = false
    @State private var flashcardIndex = 0
    @State private var showFlashcardAnswer = false
    @State private var exportURL: URL? = nil
    @State private var showSpacedRepetition = false

    private enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部"
        case unmastered = "待复习"
        case mastered = "已掌握"
        var id: String { rawValue }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var filteredEntries: [VocabularyEntry] {
        store.entries.filter { entry in
            switch filterMode {
            case .all: break
            case .unmastered: if entry.isMastered { return false }
            case .mastered: if !entry.isMastered { return false }
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return true }
            return entry.word.localizedCaseInsensitiveContains(q) ||
                entry.translation.localizedCaseInsensitiveContains(q) ||
                entry.bookTitle.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    translatorCard
                    if isFlashcardMode {
                        flashcardReviewSection
                    } else {
                        vocabularyListSection
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("即译与生词本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            isFlashcardMode.toggle()
                            flashcardIndex = 0
                            showFlashcardAnswer = false
                        }
                    } label: {
                        Label(isFlashcardMode ? "列表" : "词卡复习", systemImage: isFlashcardMode ? "list.bullet" : "rectangle.on.rectangle.angled")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showSpacedRepetition = true
                    } label: {
                        Image(systemName: "brain.head.profile")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("艾宾浩斯记忆曲线复习")
                    if !store.entries.isEmpty {
                        Button {
                            exportVocabularyMarkdown()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .accessibilityLabel("导出 Markdown 生词本")
                    }
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .translationPresentation(isPresented: $showSystemTranslation, text: queryWord)
            .sheet(isPresented: $showSpacedRepetition) {
                SpacedRepetitionReviewSheet()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let url = exportURL {
                    ShareActivitySheet(activityItems: [url]) {
                        exportURL = nil
                    }
                }
            }
            .onAppear {
                if !initialText.isEmpty && queryWord.isEmpty {
                    queryWord = initialText
                }
            }
        }
    }

    private var translatorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("即时查词与翻译", systemImage: "character.book.closed")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if !bookTitle.isEmpty {
                    Text("《\(bookTitle)》")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }

            TextField("输入或粘贴外文单词、短语或句子…", text: $queryWord, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Button {
                    showSystemTranslation = true
                } label: {
                    Label("系统离线翻译", systemImage: "translate")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(queryWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    runAITranslation()
                } label: {
                    HStack(spacing: 4) {
                        if isAITranslating {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text("AI 语境精译")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isAITranslating || queryWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let aiError {
                Text(aiError)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            TextField("释义 / 笔记（可填入或由 AI 自动填充）", text: $translationText, axis: .vertical)
                .font(.caption)
                .lineLimit(1...3)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                store.add(
                    word: queryWord,
                    translation: translationText,
                    contextSentence: contextSentence,
                    bookTitle: bookTitle,
                    chapterTitle: chapterTitle
                )
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                queryWord = ""
                translationText = ""
            } label: {
                Label("收入生词本", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(queryWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var vocabularyListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("筛选", selection: $filterMode) {
                    ForEach(FilterMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            if filteredEntries.isEmpty {
                Text("还没有收录生词。长按正文段落或上方输入单词即可快速翻译并收藏。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
            } else {
                ForEach(filteredEntries) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(entry.word)
                                .font(.bookSerif(size: 16, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Button {
                                store.toggleMastered(id: entry.id)
                            } label: {
                                Label(entry.isMastered ? "已掌握" : "标记掌握", systemImage: entry.isMastered ? "checkmark.circle.fill" : "circle")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(entry.isMastered ? palette.accent : palette.inkSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        if !entry.translation.isEmpty {
                            Text(entry.translation)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        if !entry.contextSentence.isEmpty {
                            Text("“\(entry.contextSentence)”")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                        }
                        HStack {
                            if !entry.bookTitle.isEmpty {
                                Text("《\(entry.bookTitle)》")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.remove(id: entry.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)
                }
            }
        }
    }

    private var flashcardReviewSection: some View {
        let deck = store.entries.filter { !$0.isMastered }
        let safeIdx = deck.isEmpty ? 0 : min(flashcardIndex, deck.count - 1)

        return VStack(spacing: 14) {
            if deck.isEmpty {
                Text("所有生词都已掌握，继续去书海里探索吧。")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .studyCard(palette, cornerRadius: 20)
            } else {
                let card = deck[safeIdx]
                VStack(spacing: 14) {
                    Text("\(safeIdx + 1) / \(deck.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)

                    Text(card.word)
                        .font(.bookSerif(size: 26, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .multilineTextAlignment(.center)

                    if showFlashcardAnswer {
                        Divider().opacity(0.35)
                        Text(card.translation.isEmpty ? "暂无释义" : card.translation)
                            .font(.subheadline)
                            .foregroundStyle(palette.accent)
                            .multilineTextAlignment(.center)
                        if !card.contextSentence.isEmpty {
                            Text(card.contextSentence)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                        }
                    } else {
                        Text("轻点卡片查看释义与原句")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 220)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
                .onTapGesture {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        showFlashcardAnswer.toggle()
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        showFlashcardAnswer = false
                        flashcardIndex = (safeIdx + 1) % deck.count
                    } label: {
                        Text("稍后再看")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.toggleMastered(id: card.id)
                        showFlashcardAnswer = false
                    } label: {
                        Text("记住了 ✓")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func runAITranslation() {
        let word = queryWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        let aiStore = AIReadingCompanionStore.shared
        do {
            let cfg = try aiStore.captureRequestConfiguration()
            isAITranslating = true
            aiError = nil
            let ctx = contextSentence
            Task { @MainActor in
                defer { isAITranslating = false }
                do {
                    let userPrompt = ctx.isEmpty
                        ? "请简洁精准地翻译并解释以下词句（中文回复，不超过 80 字）：\n\(word)"
                        : "请结合例句简洁精准地翻译以下词句（中文回复，不超过 80 字）：\n词句：\(word)\n原句：\(ctx)"
                    let reply = try await aiStore.askWithPrompt(
                        systemPrompt: "你是精炼的文学翻译助手，只输出直接释义和语境含义，不加多余客套。",
                        userPrompt: userPrompt,
                        configuration: cfg
                    )
                    translationText = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                } catch {
                    aiError = error.localizedDescription
                }
            }
        } catch {
            aiError = "未配置 AI 接口，可直接使用左侧「系统离线翻译」。"
        }
    }

    private func exportVocabularyMarkdown() {
        let md = store.exportMarkdown()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("观页生词本.md")
        try? md.write(to: url, atomically: true, encoding: .utf8)
        exportURL = url
    }
}
