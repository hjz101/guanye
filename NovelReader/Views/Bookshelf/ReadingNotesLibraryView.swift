import SwiftData
import SwiftUI

/// Centralized Bookcraft notebook listing all paragraph highlights, excerpts, and notes across every book.
struct ReadingNotesLibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \LocalReaderNote.createdAt, order: .reverse)
    private var allNotes: [LocalReaderNote]
    @Query private var books: [Book]

    @State private var searchText = ""
    @State private var selectedColorFilter: HighlightInkColor? = nil
    @State private var quoteNote: LocalReaderNote?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookLookup: [UUID: Book] {
        Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
    }

    private var filteredNotes: [LocalReaderNote] {
        allNotes.filter { note in
            if let color = selectedColorFilter, note.highlightColorHex != color.hex {
                return false
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return true }
            let resolvedBookTitle = note.bookTitle.isEmpty ? (bookLookup[note.bookID]?.title ?? "") : note.bookTitle
            return note.paragraphExcerpt.localizedCaseInsensitiveContains(q)
                || note.content.localizedCaseInsensitiveContains(q)
                || resolvedBookTitle.localizedCaseInsensitiveContains(q)
                || note.chapterTitle.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Color filter bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "全部（\(allNotes.count)）", dotHex: nil, selected: selectedColorFilter == nil) {
                            selectedColorFilter = nil
                        }
                        ForEach(HighlightInkColor.allCases) { ink in
                            filterChip(title: ink.displayName, dotHex: ink.hex, selected: selectedColorFilter == ink) {
                                selectedColorFilter = (selectedColorFilter == ink) ? nil : ink
                            }
                        }
                    }
                }

                if filteredNotes.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "highlighter")
                            .font(.largeTitle)
                            .foregroundStyle(palette.inkMuted)
                        Text(allNotes.isEmpty ? "暂无划线摘录或批注" : "未找到匹配的摘录")
                            .font(.bookSerif(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Text("阅读正文时，长按任意段落即可多色划线、写批注或生成金句书签卡片。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredNotes) { note in
                            noteCard(note)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .studyCanvas(palette)
        .navigationTitle("书房摘录与划线")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索摘录、批注或书名")
        .hidesMainDock()
        .sheet(item: $quoteNote) { note in
            let book = bookLookup[note.bookID]
            QuoteCardSheet(
                excerpt: note.paragraphExcerpt.isEmpty ? note.content : note.paragraphExcerpt,
                noteText: note.paragraphExcerpt.isEmpty ? "" : note.content,
                bookTitle: note.bookTitle.isEmpty ? (book?.title ?? "未命名书籍") : note.bookTitle,
                author: book?.author ?? "",
                chapterTitle: note.chapterTitle,
                date: note.createdAt
            )
        }
    }

    private func filterChip(title: String, dotHex: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotHex, let ui = UIColor(hexString: dotHex) {
                    Circle()
                        .fill(Color(uiColor: ui))
                        .frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: selected ? 0 : 0.7))
        }
        .buttonStyle(.plain)
    }

    private func noteCard(_ note: LocalReaderNote) -> some View {
        let book = bookLookup[note.bookID]
        let title = note.bookTitle.isEmpty ? (book?.title ?? "书房摘录") : note.bookTitle
        let barColor: Color = {
            if let ui = UIColor(hexString: note.highlightColorHex) {
                return Color(uiColor: ui)
            }
            return palette.accent
        }()

        return VStack(alignment: .leading, spacing: 10) {
            if !note.paragraphExcerpt.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColor)
                        .frame(width: 3)
                    Text(note.paragraphExcerpt)
                        .font(.bookSerif(size: 14.5, weight: .regular))
                        .lineSpacing(5)
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(5)
                }
            }

            if !note.content.isEmpty {
                Text(note.content)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 8) {
                Text("《\(title)》")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                if !note.chapterTitle.isEmpty {
                    Text("· \(note.chapterTitle)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    quoteNote = note
                } label: {
                    Label("金句卡", systemImage: "rectangle.portrait.on.rectangle.portrait")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    modelContext.delete(note)
                    try? modelContext.save()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette)
    }
}
