import SwiftData
import SwiftUI

/// Side-by-side companion pane for iPad and wide-screen reading: keeps Chapter Notes,
/// Foreshadowing Clues, Spoiler-Capped Characters, and Vocabulary permanently accessible
/// beside the book canvas without obstructing text with modal sheets.
struct ReaderSplitCompanionSidebar: View {
    enum Tab: String, CaseIterable, Identifiable {
        case toc = "目录"
        case notes = "笔记"
        case ai = "AI 伴读"
        case studyMarkdown = "研读"
        case secondBook = "双书"
        case clues = "伏笔"
        case characters = "人物"
        case vocab = "生词"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .toc: return "list.bullet"
            case .notes: return "note.text"
            case .ai: return "sparkles"
            case .studyMarkdown: return "doc.text"
            case .secondBook: return "book.pages"
            case .clues: return "sparkle.magnifyingglass"
            case .characters: return "person.2"
            case .vocab: return "character.book.closed"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings

    let book: Book
    let vm: ReaderViewModel
    let palette: AppSkinPalette
    let onClose: () -> Void
    let onJumpToChapter: (Int) -> Void
    var onOpenAICompanion: ((String) -> Void)? = nil
    var isResizable: Bool = false

    @State private var activeTab: Tab = .notes
    @State private var dragStartWidth: CGFloat? = nil
    @State private var tocFilterText = ""
    @State private var quickNoteText = ""
    @State private var quickClueText = ""
    @State private var quickVocabWord = ""
    @State private var quickVocabMeaning = ""
    @State private var foreshadowingStore = ForeshadowingStore.shared
    @State private var vocabStore = VocabularyStore.shared

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.25)
            tabBar
            Divider().opacity(0.20)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch activeTab {
                    case .toc:
                        tocPanel
                    case .notes:
                        notesPanel
                    case .ai:
                        aiPanel
                    case .studyMarkdown:
                        SplitStudyNoteEditorPane(
                            bookID: book.id,
                            bookTitle: book.title,
                            chapterIndex: vm.currentChapterIndex,
                            chapterTitle: vm.currentChapterTitle,
                            currentExcerpt: String(vm.currentChapterText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90)),
                            palette: palette
                        )
                    case .secondBook:
                        SplitSecondBookReaderView(
                            primaryBookID: book.id,
                            primaryChapterIndex: vm.currentChapterIndex,
                            palette: palette
                        )
                    case .clues:
                        cluesPanel
                    case .characters:
                        charactersPanel
                    case .vocab:
                        vocabPanel
                    }
                }
                .padding(14)
            }
        }
        .background(palette.cardSurface.opacity(0.96))
        .onReceive(NotificationCenter.default.publisher(for: ChapterStudyNotesStore.didAppendExcerptNotification)) { note in
            guard let targetBook = note.userInfo?["bookID"] as? UUID, targetBook == book.id else { return }
            withAnimation(AppMotion.snappy) {
                activeTab = .studyMarkdown
            }
        }
        .overlay(alignment: .leading) {
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(palette.cardBorder.opacity(0.65))
                    .frame(width: 0.8)
                if isResizable {
                    Color.clear
                        .frame(width: 14)
                        .contentShape(Rectangle())
                        .overlay {
                            Capsule()
                                .fill(palette.inkMuted.opacity(0.35))
                                .frame(width: 3, height: 34)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    if dragStartWidth == nil {
                                        dragStartWidth = CGFloat(settings.readerCompanionSidebarWidth)
                                    }
                                    let base = dragStartWidth ?? AdaptiveLayoutMetrics.companionSidebarDefaultWidth
                                    let proposed = AdaptiveLayoutMetrics.clampedCompanionSidebarWidth(base - value.translation.width)
                                    settings.readerCompanionSidebarWidth = Double(proposed)
                                }
                                .onEnded { _ in
                                    dragStartWidth = nil
                                }
                        )
                        .accessibilityLabel("拖拽调整伴读侧栏宽度")
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sidebar.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("双栏伴读侧栏")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkPrimary)
                Text(vm.currentChapterTitle.isEmpty ? "第 \(vm.currentChapterIndex + 1) 章" : vm.currentChapterTitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 44, height: 44)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭双栏伴读侧栏")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases) { tab in
                    let selected = activeTab == tab
                    Button {
                        withAnimation(AppMotion.snappy) {
                            activeTab = tab
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            selected ? palette.accent.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .ipadHoverHighlight()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Inline TOC Panel

    @ViewBuilder
    private var tocPanel: some View {
        let query = tocFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let chapters = vm.chapters
        let indexed = chapters.enumerated().filter { _, ch in
            query.isEmpty || ch.title.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            TextField("筛选章节…（共 \(chapters.count) 章）", text: $tocFilterText)
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(indexed.prefix(300)), id: \.element.id) { idx, chapter in
                    let isCurrent = idx == vm.currentChapterIndex
                    Button {
                        onJumpToChapter(idx)
                    } label: {
                        HStack(spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                .frame(width: 30, alignment: .trailing)
                            Text(chapter.title)
                                .font(.caption.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if isCurrent {
                                Circle().fill(palette.accent).frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .frame(minHeight: 40)
                        .background(
                            isCurrent ? palette.accent.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .ipadHoverHighlight()
                }
            }
        }
    }

    // MARK: - Inline AI Companion Shortcuts

    @ViewBuilder
    private var aiPanel: some View {
        let prompts: [(String, String, String)] = [
            ("总结本章脉络", "text.alignleft", "请简明梳理本章核心情节、关键转折与伏笔。"),
            ("梳理出场人物", "person.2", "列出本章出场人物关系与立场变化，避免剧透后续章节。"),
            ("赏析文风与细节", "sparkles", "点评本章最有张力的描写细节或伏笔呼应。"),
            ("无剧透前情回顾", "clock.arrow.circlepath", "基于当前进度回顾前面关键线索，禁止剧透后续。")
        ]
        VStack(alignment: .leading, spacing: 10) {
            Text("基于当前进度实时对话，不遮挡右侧正文")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            ForEach(prompts, id: \.0) { title, icon, query in
                Button {
                    onOpenAICompanion?(query)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 24)
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .frame(minHeight: 44)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .ipadHoverHighlight()
            }

            Button {
                onOpenAICompanion?("")
            } label: {
                Label("打开完整 AI 伴读助手", systemImage: "bubble.left.and.text.bubble.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Notes Panel

    @ViewBuilder
    private var notesPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("快速记一条本章批注…", text: $quickNoteText, axis: .vertical)
                .font(.caption)
                .lineLimit(2...4)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Spacer()
                Button("添加批注") {
                    let trimmed = quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let selection = vm.commentSelection(for: vm.chapterCommentAnchor())
                    vm.submitLocalNote(trimmed, for: selection)
                    quickNoteText = ""
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.primaryButtonBg, in: Capsule())
                .buttonStyle(.plain)
            }
        }

        let notes = vm.currentChapterLocalNotes
        if notes.isEmpty {
            emptyPlaceholder("本章暂无划线或批注", icon: "note.text")
        } else {
            ForEach(notes) { note in
                VStack(alignment: .leading, spacing: 6) {
                    if !note.paragraphExcerpt.isEmpty {
                        Text("「\(note.paragraphExcerpt)」")
                            .font(.bookSerif(size: 12.5))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(3)
                    }
                    if !note.content.isEmpty {
                        Text(note.content)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                    }
                    HStack {
                        Text(note.createdAt.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 10))
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Button(role: .destructive) {
                            vm.deleteLocalNote(note)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // MARK: - Foreshadowing Panel

    @ViewBuilder
    private var cluesPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("记下当前章的伏笔或关键设定…", text: $quickClueText, axis: .vertical)
                .font(.caption)
                .lineLimit(2...4)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Spacer()
                Button("记入伏笔本") {
                    let trimmed = quickClueText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    foreshadowingStore.addClue(
                        bookID: book.id,
                        bookTitle: book.title,
                        chapterIndex: vm.currentChapterIndex,
                        chapterTitle: vm.currentChapterTitle.isEmpty ? "第 \(vm.currentChapterIndex + 1) 章" : vm.currentChapterTitle,
                        excerpt: "",
                        note: trimmed
                    )
                    quickClueText = ""
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.primaryButtonBg, in: Capsule())
                .buttonStyle(.plain)
            }
        }

        let clues = foreshadowingStore.clues(for: book.id)
        if clues.isEmpty {
            emptyPlaceholder("本书尚未记录伏笔线索", icon: "sparkle.magnifyingglass")
        } else {
            ForEach(clues) { clue in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(clue.status.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(clue.status == .resolved ? .green : .orange)
                        Spacer()
                        Button(clue.chapterTitle) {
                            onJumpToChapter(clue.chapterIndex)
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .buttonStyle(.plain)
                    }
                    Text(clue.note)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                    if clue.status == .pending {
                        Button("标记在当前章回收") {
                            foreshadowingStore.markResolved(
                                id: clue.id,
                                atChapterIndex: vm.currentChapterIndex,
                                chapterTitle: vm.currentChapterTitle.isEmpty ? "第 \(vm.currentChapterIndex + 1) 章" : vm.currentChapterTitle
                            )
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // MARK: - Characters Panel (Spoiler-Capped)

    @ViewBuilder
    private var charactersPanel: some View {
        let characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: vm.currentChapterIndex,
            in: modelContext
        )
        if characters.isEmpty {
            emptyPlaceholder("截至当前章暂无人物档案，可在 AI 伴读中一键提取人物志。", icon: "person.2")
        } else {
            Text("已自动防剧透：仅展示截至第 \(vm.currentChapterIndex + 1) 章出场的人物")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            ForEach(characters) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("初见第 \(entry.firstSeenChapterIndex + 1) 章")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    if !entry.aliases.isEmpty {
                        Text("别名：\(entry.aliases)")
                            .font(.caption2)
                            .foregroundStyle(palette.accent)
                    }
                    Text(entry.summary)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // MARK: - Vocabulary Panel

    @ViewBuilder
    private var vocabPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("生词 / 术语", text: $quickVocabWord)
                .font(.caption)
                .padding(8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            TextField("释义（选填）", text: $quickVocabMeaning)
                .font(.caption)
                .padding(8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Spacer()
                Button("收入生词本") {
                    guard !quickVocabWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    vocabStore.add(
                        word: quickVocabWord,
                        translation: quickVocabMeaning,
                        bookTitle: book.title,
                        chapterTitle: vm.currentChapterTitle
                    )
                    quickVocabWord = ""
                    quickVocabMeaning = ""
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.primaryButtonBg, in: Capsule())
                .buttonStyle(.plain)
            }
        }

        let bookVocab = vocabStore.entries.filter { $0.bookTitle == book.title || $0.bookTitle.isEmpty }
        if bookVocab.isEmpty {
            emptyPlaceholder("本书暂无生词记录", icon: "character.book.closed")
        } else {
            ForEach(bookVocab.prefix(30)) { item in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.word)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !item.translation.isEmpty {
                            Text(item.translation)
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    Spacer()
                    Button {
                        vocabStore.toggleMastered(id: item.id)
                    } label: {
                        Image(systemName: item.isMastered ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(item.isMastered ? .green : palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func emptyPlaceholder(_ text: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(palette.inkMuted)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}
