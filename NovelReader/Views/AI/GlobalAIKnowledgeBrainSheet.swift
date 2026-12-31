import SwiftData
import SwiftUI

/// Cross-book on-device semantic search & cited AI Knowledge Brain sheet.
/// Indexes spoiler-bounded characters, worldbuilding, clues, notes, plot digests, and cached chapters.
struct GlobalAIKnowledgeBrainSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let characters: [BookCharacterEntry]
    let notes: [LocalReaderNote]
    let onSelectBook: (UUID) -> Void

    @State private var query = ""
    @State private var selectedSource: KnowledgeBrainSourceKind? = nil
    @State private var strictSpoilerFree = true
    @State private var indexedDocuments: [KnowledgeBrainDocument] = []
    @State private var hits: [KnowledgeBrainHit] = []
    @State private var isIndexing = true
    @State private var isSearching = false
    @State private var aiAnswer = ""
    @State private var aiError: String? = nil
    @State private var isAskingAI = false
    @State private var searchTask: Task<Void, Never>?
    @State private var askTask: Task<Void, Never>?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            KnowledgeBrainBodyContent(
                query: $query,
                selectedSource: $selectedSource,
                strictSpoilerFree: $strictSpoilerFree,
                indexedCount: indexedDocuments.count,
                hits: hits,
                isIndexing: isIndexing,
                isSearching: isSearching,
                aiAnswer: aiAnswer,
                aiError: aiError,
                isAskingAI: isAskingAI,
                palette: palette,
                onAskAI: { triggerAIQuestion() },
                onSelectBook: { bookID in
                    dismiss()
                    onSelectBook(bookID)
                }
            )
            .studyCanvas(palette)
            .navigationTitle("AI 知识大脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .task(id: strictSpoilerFree) {
                await rebuildIndex()
            }
            .onChange(of: query) { _, _ in
                triggerLocalSearch()
            }
            .onChange(of: selectedSource) { _, _ in
                triggerLocalSearch()
            }
            .onDisappear {
                searchTask?.cancel()
                askTask?.cancel()
            }
        }
    }

    private func rebuildIndex() async {
        isIndexing = true
        let visibleBooks = books.filter { !PrivateBookshelfStore.shared.isPrivate($0.id) }
        let bookInputs: [GlobalKnowledgeBrainService.BookInput] = visibleBooks.map { book in
            let ceiling = max(0, book.currentChapterIndex)
            let candidateChapters = book.chapters
                .filter { !strictSpoilerFree || $0.index <= ceiling }
                .sorted { $0.index < $1.index }
                .suffix(45)
            var cached: [LocalSemanticSearchEngine.ChapterInput] = []
            cached.reserveCapacity(30)
            for ch in candidateChapters.reversed() {
                guard let text = ch.cachedContent, !text.isEmpty else { continue }
                cached.append(LocalSemanticSearchEngine.ChapterInput(index: ch.index, title: ch.title, content: text))
                if cached.count >= 30 { break }
            }
            cached.reverse()
            return GlobalKnowledgeBrainService.BookInput(
                id: book.id,
                title: book.title,
                currentChapterIndex: book.currentChapterIndex,
                cachedChapters: cached
            )
        }
        let noteInputs = notes
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
            .map {
                GlobalKnowledgeBrainService.NoteInput(
                    id: $0.id,
                    bookID: $0.bookID,
                    chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle,
                    excerpt: $0.paragraphExcerpt,
                    content: $0.content
                )
            }
        let charInputs = characters
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
            .map {
                GlobalKnowledgeBrainService.CharacterInput(
                    id: $0.id,
                    bookID: $0.bookID,
                    name: $0.name,
                    aliases: $0.aliases,
                    summary: $0.summary,
                    firstSeenChapterIndex: $0.firstSeenChapterIndex,
                    lastSeenChapterIndex: $0.lastSeenChapterIndex
                )
            }
        let codex = WorldbuildingCodexStore.shared.allEntries
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        let clues = ForeshadowingStore.shared.clues
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        let memories = AICompanionMemoryStore.shared.exportAllMemories()
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        let spoilerFlag = strictSpoilerFree

        let docs = await Task.detached(priority: .userInitiated) {
            GlobalKnowledgeBrainService.collectDocuments(
                books: bookInputs,
                notes: noteInputs,
                characters: charInputs,
                worldbuilding: codex,
                clues: clues,
                memories: memories,
                strictSpoilerFree: spoilerFlag,
                includeCachedChapters: true
            )
        }.value

        guard !Task.isCancelled else { return }
        indexedDocuments = docs
        isIndexing = false
        triggerLocalSearch()
    }

    private func triggerLocalSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            hits = []
            isSearching = false
            return
        }
        let docs = indexedDocuments
        let filter = selectedSource
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                GlobalKnowledgeBrainService.search(
                    query: q,
                    documents: docs,
                    sourceFilter: filter,
                    limit: 24
                )
            }.value
            guard !Task.isCancelled else { return }
            hits = result
            isSearching = false
        }
    }

    private func triggerAIQuestion() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !hits.isEmpty else { return }
        askTask?.cancel()
        aiAnswer = ""
        aiError = nil
        isAskingAI = true

        let topHits = Array(hits.prefix(10))
        askTask = Task {
            do {
                let store = AIReadingCompanionStore.shared
                let config = try store.captureRequestConfiguration(tier: .strong)
                let prompt = GlobalKnowledgeBrainService.buildKnowledgeQAPrompt(
                    query: q,
                    hits: topHits,
                    customInstruction: config.customInstruction
                )
                let usageContext = AICompanionUsageContext(
                    bookID: topHits.first?.document.bookID,
                    bookTitle: "全库知识大脑",
                    taskTag: "知识大脑问答"
                )
                let reply = try await store.streamMessages(
                    systemPrompt: prompt.system,
                    messages: [(role: "user", content: prompt.user)],
                    configuration: config,
                    usageContext: usageContext,
                    onDelta: { delta in
                        aiAnswer += delta
                    },
                    onThinking: { _ in }
                )
                if aiAnswer.isEmpty {
                    aiAnswer = reply
                }
                isAskingAI = false
            } catch {
                if !Task.isCancelled {
                    aiError = error.localizedDescription
                    isAskingAI = false
                }
            }
        }
    }
}

private struct KnowledgeBrainBodyContent: View {
    @Binding var query: String
    @Binding var selectedSource: KnowledgeBrainSourceKind?
    @Binding var strictSpoilerFree: Bool
    let indexedCount: Int
    let hits: [KnowledgeBrainHit]
    let isIndexing: Bool
    let isSearching: Bool
    let aiAnswer: String
    let aiError: String?
    let isAskingAI: Bool
    let palette: AppSkinPalette
    let onAskAI: () -> Void
    let onSelectBook: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchHeaderCard
                filterRow
                if !aiAnswer.isEmpty || isAskingAI || aiError != nil {
                    aiAnswerCard
                }
                resultsSection
            }
            .padding(16)
        }
    }

    private var searchHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "brain.head.profile")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                TextField("搜人物、设定、伏笔、笔记，或直接向全库提问…", text: $query)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 10) {
                Toggle(isOn: $strictSpoilerFree) {
                    Text("严守防剧透（仅已读进度）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
                .toggleStyle(.switch)
                .tint(palette.accent)
            }

            HStack(spacing: 8) {
                Text(isIndexing ? "正在构建端侧语义索引…" : "已索引 \(indexedCount) 条知识片段（离线 BM25 + 语义重排）")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                if !hits.isEmpty {
                    Button(action: onAskAI) {
                        Label(isAskingAI ? "总结中…" : "AI 带引用回答", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isAskingAI)
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "全部", isSelected: selectedSource == nil) {
                    selectedSource = nil
                }
                ForEach(KnowledgeBrainSourceKind.allCases) { kind in
                    filterPill(title: kind.displayName, isSelected: selectedSource == kind) {
                        selectedSource = kind
                    }
                }
            }
        }
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(
                    isSelected ? palette.accent : palette.cardElevated,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private var aiAnswerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(palette.accent)
                Text("AI 知识大脑 · 跨书带引用回答")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if isAskingAI {
                    ProgressView().scaleEffect(0.8).tint(palette.accent)
                }
            }

            if let aiError {
                Text(aiError)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            } else if !aiAnswer.isEmpty {
                Text(aiAnswer)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
            }

            let citedBooks = uniqueCitedBooks
            if !citedBooks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(citedBooks, id: \.id) { item in
                            Button {
                                onSelectBook(item.id)
                            } label: {
                                Label("《\(item.title)》档案", systemImage: "arrow.up.right.square")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 32)
                                    .background(palette.accent.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var uniqueCitedBooks: [(id: UUID, title: String)] {
        var seen = Set<UUID>()
        var out: [(UUID, String)] = []
        for hit in hits.prefix(8) {
            if seen.insert(hit.document.bookID).inserted {
                out.append((hit.document.bookID, hit.document.bookTitle))
            }
        }
        return out
    }

    @ViewBuilder
    private var resultsSection: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("跨书端侧语义检索")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("输入模糊印象（如「那枚玉佩」「阵法境界」「主角身世伏笔」），即时在全书库人物志、世界观、伏笔、划线笔记与已缓存正文中召回最相关片段，支持一键交给 AI 汇总并附原文出处。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .padding(16)
            .studyCard(palette, cornerRadius: 18)
        } else if isSearching {
            HStack(spacing: 10) {
                ProgressView().tint(palette.accent)
                Text("正在端侧混合检索…")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        } else if hits.isEmpty {
            Text("未在已读知识库中找到匹配内容，可尝试换个关键词或先收集书籍的 AI 伴读档案。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .studyCard(palette, cornerRadius: 16)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(hits) { hit in
                    Button {
                        onSelectBook(hit.document.bookID)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Label(hit.document.source.displayName, systemImage: hit.document.source.systemImage)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(palette.accent.opacity(0.14), in: Capsule())
                                Text("《\(hit.document.bookTitle)》")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("第 \(hit.document.chapterIndex + 1) 章")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Text(hit.document.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text(hit.snippet)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
