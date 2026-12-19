import SwiftData
import SwiftUI

/// Side-by-side companion pane for iPad and wide-screen reading: keeps Chapter Notes,
/// Foreshadowing Clues, Spoiler-Capped Characters, and Vocabulary permanently accessible
/// beside the book canvas without obstructing text with modal sheets.
struct ReaderSplitCompanionSidebar: View {
    enum Tab: String, CaseIterable, Identifiable {
        case notes = "笔记"
        case studyMarkdown = "研读"
        case secondBook = "双书"
        case clues = "伏笔"
        case characters = "人物"
        case vocab = "生词"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .notes: return "note.text"
            case .studyMarkdown: return "doc.text"
            case .secondBook: return "book.pages"
            case .clues: return "sparkle.magnifyingglass"
            case .characters: return "person.2"
            case .vocab: return "character.book.closed"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext

    let book: Book
    let vm: ReaderViewModel
    let palette: AppSkinPalette
    let onClose: () -> Void
    let onJumpToChapter: (Int) -> Void

    @State private var activeTab: Tab = .notes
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
                    case .notes:
                        notesPanel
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
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(palette.cardBorder.opacity(0.65))
                .frame(width: 0.8)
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
                    }
                    .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        selected ? palette.accent.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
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
