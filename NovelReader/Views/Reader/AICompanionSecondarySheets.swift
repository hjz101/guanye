import SwiftData
import SwiftUI

/// Level-2 sheet for browsing, resuming, or deleting per-book persisted AI companion sessions.
struct AICompanionSessionsDrawerView: View {
    @Environment(\.dismiss) private var dismiss

    let bookID: UUID
    let bookTitle: String
    let activeSessionID: UUID
    let palette: AppSkinPalette
    let onSelectSession: (AICompanionSessionRecord) -> Void
    let onStartNewSession: () -> Void

    @State private var memoryStore = AICompanionMemoryStore.shared

    private var sessions: [AICompanionSessionRecord] {
        _ = memoryStore.revision
        return memoryStore.sessions(for: bookID)
    }

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    ContentUnavailableView(
                        "暂无历史伴读对话",
                        systemImage: "bubble.left.and.text.bubble.right",
                        description: Text("你在《\(bookTitle)》里的每次伴读对话都会自动按书保存，随时可续聊。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(sessions) { session in
                        let isActive = (session.id == activeSessionID)
                        Button {
                            onSelectSession(session)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(session.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    if isActive {
                                        Text("当前")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.14), in: Capsule())
                                    }
                                    Spacer()
                                    Text("第\(session.lastChapterIndex + 1)章")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                                if !session.previewText.isEmpty {
                                    Text(session.previewText)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(2)
                                }
                                HStack(spacing: 8) {
                                    Text("\(max(1, session.turns.count / 2)) 轮对话")
                                    Text("·")
                                    Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                }
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(palette.cardSurface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                memoryStore.deleteSession(bookID: bookID, sessionID: session.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("伴读历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onStartNewSession()
                        dismiss()
                    } label: {
                        Label("新对话", systemImage: "square.and.pencil")
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

/// Level-2 sheet unifying the book's spoiler-capped Character Archive, Rolling Plot Digests,
/// Foreshadowing Tracker, Worldbuilding Codex, Series Links, and Obsidian Markdown Export.
struct AICompanionMemoryDrawerView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case characters = "人物志"
        case digests = "剧情记忆"
        case foreshadowing = "伏笔"
        case worldbuilding = "设定"
        case series = "跨书"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let currentChapterIndex: Int
    let characters: [BookCharacterEntry]
    let isExtractingCharacters: Bool
    let characterError: String?
    let isCompressingDigest: Bool
    let digestError: String?
    var isExtractingClues: Bool = false
    var isCheckingClueResolutions: Bool = false
    var clueStatusMessage: String? = nil
    var isExtractingCodex: Bool = false
    var codexStatusMessage: String? = nil
    let palette: AppSkinPalette
    let onExtractCharacters: () -> Void
    let onCompressPlotDigest: () -> Void
    var onExtractClues: () -> Void = {}
    var onCheckClueResolutions: () -> Void = {}
    var onExtractCodex: () -> Void = {}
    var onJumpToChapter: ((Int) -> Void)? = nil
    let onAskCharacter: (String) -> Void
    let onOpenGraph: () -> Void

    @State private var selectedTab: Tab = .characters
    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var exportedMarkdownURL: URL? = nil
    @State private var exportFeedback: String? = nil

    private var digests: [AICompanionPlotDigest] {
        _ = memoryStore.revision
        return memoryStore.digests(for: book.id, throughChapterIndex: currentChapterIndex)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Tab.allCases) { tab in
                            let selected = (selectedTab == tab)
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    selectedTab = tab
                                }
                            } label: {
                                Text(tab.rawValue)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? palette.primaryButtonBg : palette.cardElevated,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 8)

                if let exportFeedback {
                    Text(exportFeedback)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch selectedTab {
                        case .characters:
                            AICompanionCharactersTabView(
                                book: book,
                                currentChapterIndex: currentChapterIndex,
                                characters: characters,
                                isExtractingCharacters: isExtractingCharacters,
                                characterError: characterError,
                                palette: palette,
                                onExtractCharacters: onExtractCharacters,
                                onAskCharacter: { name in
                                    dismiss()
                                    onAskCharacter(name)
                                },
                                onOpenGraph: {
                                    dismiss()
                                    onOpenGraph()
                                }
                            )
                        case .digests:
                            AICompanionDigestsTabView(
                                bookID: book.id,
                                digests: digests,
                                isCompressingDigest: isCompressingDigest,
                                digestError: digestError,
                                palette: palette,
                                onCompressPlotDigest: onCompressPlotDigest,
                                onDeleteDigest: { digestID in
                                    memoryStore.deletePlotDigest(bookID: book.id, digestID: digestID)
                                }
                            )
                        case .foreshadowing:
                            AICompanionForeshadowingTabView(
                                book: book,
                                currentChapterIndex: currentChapterIndex,
                                isExtractingClues: isExtractingClues,
                                isCheckingResolutions: isCheckingClueResolutions,
                                statusMessage: clueStatusMessage,
                                palette: palette,
                                onExtractClues: onExtractClues,
                                onCheckResolutions: onCheckClueResolutions,
                                onJumpToChapter: onJumpToChapter.map { jump in
                                    { idx in
                                        dismiss()
                                        jump(idx)
                                    }
                                },
                                onAskClue: { prompt in
                                    dismiss()
                                    onAskCharacter(prompt)
                                }
                            )
                        case .worldbuilding:
                            AICompanionWorldbuildingTabView(
                                book: book,
                                currentChapterIndex: currentChapterIndex,
                                isExtractingCodex: isExtractingCodex,
                                statusMessage: codexStatusMessage,
                                palette: palette,
                                onExtractCodex: onExtractCodex,
                                onAskTerm: { prompt in
                                    dismiss()
                                    onAskCharacter(prompt)
                                }
                            )
                        case .series:
                            AICompanionSeriesLinkTabView(book: book, palette: palette)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("本书记忆库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        exportBookCompanionMarkdown()
                    } label: {
                        Label("导出MD", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(isPresented: Binding(
                get: { exportedMarkdownURL != nil },
                set: { if !$0 { exportedMarkdownURL = nil } }
            )) {
                if let url = exportedMarkdownURL {
                    NotesActivityShareSheet(items: [url])
                }
            }
        }
    }

    private func exportBookCompanionMarkdown() {
        let bookID = book.id
        let notesDescriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == bookID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let fetchedNotes = (try? modelContext.fetch(notesDescriptor)) ?? []
        let noteItems = fetchedNotes.map {
            ObsidianBookExportPayload.NoteItem(
                chapterTitle: $0.chapterTitle,
                excerpt: $0.paragraphExcerpt,
                content: $0.content,
                createdAt: $0.createdAt
            )
        }
        let charItems = characters.map {
            ObsidianBookExportPayload.CharacterItem(name: $0.name, aliases: $0.aliases, summary: $0.summary)
        }
        let digestItems = digests.map {
            ObsidianBookExportPayload.PlotDigestItem(rangeLabel: $0.rangeLabel, summary: $0.summary)
        }
        let codexItems = WorldbuildingCodexStore.shared.entries(
            for: bookID,
            throughChapterIndex: currentChapterIndex
        ).map {
            ObsidianBookExportPayload.WorldbuildingItem(
                categoryName: $0.category.displayName,
                name: $0.name,
                summary: $0.summary
            )
        }
        let aiHighlights: [ObsidianBookExportPayload.AIHighlightItem] = memoryStore
            .sessions(for: bookID)
            .prefix(5)
            .compactMap { session in
                guard let answer = session.turns.last(where: { $0.role == .assistant && !$0.displayText.isEmpty })?.displayText else {
                    return nil
                }
                let q = session.turns.first(where: { $0.role == .user })?.displayText ?? ""
                return ObsidianBookExportPayload.AIHighlightItem(title: session.title, question: q, answer: answer)
            }
        let clues = ForeshadowingStore.shared.clues(for: bookID).filter { $0.chapterIndex <= currentChapterIndex }

        let payload = ObsidianBookExportPayload(
            bookID: bookID,
            title: book.title,
            author: book.author,
            statusLabel: book.readingStatus.displayName,
            progressPercent: Int(book.readingProgress * 100),
            shelfGroup: book.shelfGroup,
            notes: noteItems,
            clues: clues,
            vocabEntries: [],
            characters: charItems,
            plotDigests: digestItems,
            worldbuilding: codexItems,
            aiHighlights: aiHighlights
        )
        guard payload.totalItemCount > 0 else {
            exportFeedback = "当前暂无可导出的伴读记忆、人物或批注"
            return
        }
        let md = ObsidianNotesExportService.renderBookMarkdown(payload: payload, options: ObsidianExportOptions())
        do {
            exportedMarkdownURL = try ObsidianNotesExportService.writeSingleMarkdownFile(
                content: md,
                filenameBase: "\(book.title)-AI伴读笔记"
            )
            exportFeedback = nil
        } catch {
            exportFeedback = "导出失败：\(error.localizedDescription)"
        }
    }

}

private struct AICompanionCharactersTabView: View {
    let book: Book
    let currentChapterIndex: Int
    let characters: [BookCharacterEntry]
    let isExtractingCharacters: Bool
    let characterError: String?
    let palette: AppSkinPalette
    let onExtractCharacters: () -> Void
    let onAskCharacter: (String) -> Void
    let onOpenGraph: () -> Void

    @State private var avatarStudioTarget: BookCharacterEntry? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("仅显示截至第 \(currentChapterIndex + 1) 章出场人物")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                if !characters.isEmpty {
                    Button(action: onOpenGraph) {
                        Label("关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onExtractCharacters) {
                    if isExtractingCharacters {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label(characters.isEmpty ? "整理人物" : "更新", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExtractingCharacters)
            }
            .padding(.horizontal, 4)

            if let characterError {
                Text(characterError)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 12)
            }

            if characters.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "person.text.rectangle")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("还没有整理本书人物志")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("AI 会自动从已读章节提取人物身份与立场，并自动注入后续伴读上下文。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                    Button(action: onExtractCharacters) {
                        Label(isExtractingCharacters ? "正在整理…" : "立即整理已读人物", systemImage: "sparkles")
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isExtractingCharacters)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 16)
            } else {
                ForEach(characters) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            avatarStudioTarget = entry
                        } label: {
                            CharacterAvatarView(
                                characterID: entry.id,
                                name: entry.name,
                                size: 40,
                                palette: palette
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("生成或更换\(entry.name)的头像")

                        Button {
                            onAskCharacter(entry.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(entry.name)
                                        .font(.bookSerif(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if !entry.aliasList.isEmpty {
                                        Text(entry.aliasList.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(entry.firstSeenChapterIndex == entry.lastSeenChapterIndex
                                         ? "第\(entry.firstSeenChapterIndex + 1)章"
                                         : "第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.accent)
                                }
                                if !entry.summary.isEmpty {
                                    Text(entry.summary)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .multilineTextAlignment(.leading)
                                        .lineSpacing(2.5)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
        .sheet(item: $avatarStudioTarget) { entry in
            CharacterAvatarStudioSheet(
                entry: entry,
                bookTitle: book.title,
                bookIntro: book.intro,
                palette: palette
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct AICompanionDigestsTabView: View {
    let bookID: UUID
    let digests: [AICompanionPlotDigest]
    let isCompressingDigest: Bool
    let digestError: String?
    let palette: AppSkinPalette
    let onCompressPlotDigest: () -> Void
    let onDeleteDigest: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("滚动剧情摘要会自动注入伴读上下文，省 Token 又记得住前文主线")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                Button(action: onCompressPlotDigest) {
                    if isCompressingDigest {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("压缩近期", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isCompressingDigest)
            }
            .padding(.horizontal, 4)

            if let digestError {
                Text(digestError)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 12)
            }

            if digests.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "brain")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("暂无阶段剧情记忆")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("点击「压缩近期」或把满意的前情提要「存入剧情记忆」，读到几百章后 AI 依然记得前文主线。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                    Button(action: onCompressPlotDigest) {
                        Label(isCompressingDigest ? "正在压缩近期章节…" : "生成当前阶段记忆", systemImage: "sparkles")
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isCompressingDigest)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 16)
            } else {
                ForEach(digests) { digest in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(digest.rangeLabel)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.accent)
                            Spacer()
                            Button(role: .destructive) {
                                onDeleteDigest(digest.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        Text(digest.summary)
                            .font(.caption)
                            .lineSpacing(3)
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }
}
