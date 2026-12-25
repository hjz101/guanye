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
    @State private var selectedBookID: UUID? = nil
    @State private var quoteNote: LocalReaderNote?
    @State private var showLongImageSheet = false
    @State private var showObsidianExportSheet = false
    @State private var exportedFileURL: URL? = nil
    @State private var exportBanner: String? = nil

    private struct BookFilterItem: Identifiable {
        let id: UUID
        let title: String
        let count: Int
    }

    private var booksWithNotes: [BookFilterItem] {
        let lookup = bookLookup
        var counts: [UUID: (title: String, count: Int)] = [:]
        for note in allNotes {
            let resolvedTitle = note.bookTitle.isEmpty ? (lookup[note.bookID]?.title ?? "未命名书籍") : note.bookTitle
            let prev = counts[note.bookID]
            counts[note.bookID] = (prev?.title ?? resolvedTitle, (prev?.count ?? 0) + 1)
        }
        return counts.map { BookFilterItem(id: $0.key, title: $0.value.title, count: $0.value.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.title < rhs.title
            }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookLookup: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var filteredNotes: [LocalReaderNote] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookup = q.isEmpty ? [:] : bookLookup
        return allNotes.filter { note in
            if let selectedBookID, note.bookID != selectedBookID {
                return false
            }
            if let color = selectedColorFilter, note.highlightColorHex != color.hex {
                return false
            }
            guard !q.isEmpty else { return true }
            let resolvedBookTitle = note.bookTitle.isEmpty ? (lookup[note.bookID]?.title ?? "") : note.bookTitle
            return note.paragraphExcerpt.localizedCaseInsensitiveContains(q)
                || note.content.localizedCaseInsensitiveContains(q)
                || resolvedBookTitle.localizedCaseInsensitiveContains(q)
                || note.chapterTitle.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        AnyView(
            GeometryReader { geo in
                if AdaptiveLayoutMetrics.isWideSplitEligible(width: geo.size.width) {
                    wideTwoColumnWorkspace(totalWidth: geo.size.width)
                } else {
                    compactSingleColumnWorkspace
                }
            }
        )
        .studyCanvas(palette)
        .navigationTitle("书房摘录与划线")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索摘录、批注或书名")
        .hidesMainDock()
        .onDisappear {
            AudioExcerptClipStore.shared.stopPlayback()
        }
        .toolbar {
            if !filteredNotes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showObsidianExportSheet = true
                        } label: {
                            Label("Obsidian / Markdown 结构化导出…", systemImage: "tray.and.arrow.up")
                        }
                        Divider()
                        Button {
                            exportNotesFile(format: .markdown)
                        } label: {
                            Label("导出 Markdown 文件（.md）", systemImage: "doc.text")
                        }
                        Button {
                            exportNotesFile(format: .html)
                        } label: {
                            Label("导出离线网页归档（.html）", systemImage: "safari")
                        }
                        Button {
                            showLongImageSheet = true
                        } label: {
                            Label("生成长图书摘（PNG）", systemImage: "photo.on.rectangle.angled")
                        }
                        Divider()
                        Button {
                            let entries = NotesExportService.makeEntries(from: filteredNotes, booksByID: bookLookup)
                            UIPasteboard.general.string = NotesExportService.renderObsidianMarkdown(entries: entries)
                            exportBanner = "已复制 \(filteredNotes.count) 条摘录为 Obsidian / Notion Markdown"
                        } label: {
                            Label("复制 Markdown 到剪贴板", systemImage: "doc.on.clipboard")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("导出读书笔记")
                }
            }
        }
        .sheet(isPresented: $showLongImageSheet) {
            let entries = NotesExportService.makeEntries(from: filteredNotes, booksByID: bookLookup)
            let sheetTitle: String = {
                if let selectedBookID, let b = bookLookup[selectedBookID] {
                    return "《\(b.title)》"
                }
                return "观页书房摘录"
            }()
            NotesLongImageSheet(entries: entries, title: sheetTitle)
        }
        .sheet(isPresented: $showObsidianExportSheet) {
            ObsidianNotesExportSheet(
                books: books,
                allNotes: allNotes,
                preselectedBookID: selectedBookID
            )
        }
        .sheet(isPresented: Binding(
            get: { exportedFileURL != nil },
            set: { if !$0 { exportedFileURL = nil } }
        )) {
            if let fileURL = exportedFileURL {
                NotesActivityShareSheet(items: [fileURL])
            }
        }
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

    private var compactSingleColumnWorkspace: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                exportBannerView

                // Book filter bar (shown when notes span multiple books)
                if booksWithNotes.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "全部书籍", dotHex: nil, selected: selectedBookID == nil) {
                                selectedBookID = nil
                            }
                            ForEach(booksWithNotes) { item in
                                filterChip(
                                    title: "\(item.title)（\(item.count)）",
                                    dotHex: nil,
                                    selected: selectedBookID == item.id
                                ) {
                                    selectedBookID = (selectedBookID == item.id) ? nil : item.id
                                }
                            }
                        }
                    }
                }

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
                    emptyNotesView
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
            .animation(AppMotion.snappy, value: selectedBookID)
            .animation(AppMotion.snappy, value: selectedColorFilter)
            .animation(AppMotion.snappy, value: exportBanner)
        }
    }

    private func wideTwoColumnWorkspace(totalWidth: CGFloat) -> some View {
        let sidebarWidth: CGFloat = 276
        let detailWidth = max(0, totalWidth - sidebarWidth - 1)
        let columns: [GridItem] = detailWidth >= 600
            ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            : [GridItem(.flexible())]

        return HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("按墨色筛选")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, 10)

                        sidebarFilterRow(
                            title: "全部摘录",
                            count: allNotes.count,
                            dotHex: nil,
                            selected: selectedColorFilter == nil
                        ) {
                            selectedColorFilter = nil
                        }

                        ForEach(HighlightInkColor.allCases) { ink in
                            let count = allNotes.filter { $0.highlightColorHex == ink.hex }.count
                            sidebarFilterRow(
                                title: ink.displayName,
                                count: count,
                                dotHex: ink.hex,
                                selected: selectedColorFilter == ink
                            ) {
                                selectedColorFilter = (selectedColorFilter == ink) ? nil : ink
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("按书目筛选")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, 10)

                        sidebarFilterRow(
                            title: "全部书籍",
                            count: allNotes.count,
                            dotHex: nil,
                            selected: selectedBookID == nil
                        ) {
                            selectedBookID = nil
                        }

                        ForEach(booksWithNotes) { item in
                            sidebarFilterRow(
                                title: item.title,
                                count: item.count,
                                dotHex: nil,
                                selected: selectedBookID == item.id
                            ) {
                                selectedBookID = (selectedBookID == item.id) ? nil : item.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            .frame(width: sidebarWidth)

            Divider().opacity(0.22)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    exportBannerView

                    if filteredNotes.isEmpty {
                        emptyNotesView
                    } else {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                            ForEach(filteredNotes) { note in
                                noteCard(note)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .animation(AppMotion.snappy, value: selectedBookID)
                .animation(AppMotion.snappy, value: selectedColorFilter)
                .animation(AppMotion.snappy, value: exportBanner)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var exportBannerView: some View {
        if let exportBanner {
            Text(exportBanner)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 12)
        }
    }

    private var emptyNotesView: some View {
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
    }

    private func sidebarFilterRow(
        title: String,
        count: Int,
        dotHex: String?,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let dotHex, let ui = UIColor(hexString: dotHex) {
                    Circle()
                        .fill(Color(uiColor: ui))
                        .frame(width: 9, height: 9)
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? palette.accent : palette.inkMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                selected ? palette.cardSurface : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? palette.accent.opacity(0.35) : Color.clear, lineWidth: 0.9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ipadHoverHighlight()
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

            if let clip = AudioExcerptClipStore.shared.meta(for: note.id) {
                let isPlaying = AudioExcerptClipStore.shared.playingNoteID == note.id
                Button {
                    AudioExcerptClipStore.shared.togglePlayback(for: note.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(palette.accent)
                        Text(isPlaying ? "正在回放原声…" : "回放有声摘录 · \(clip.formattedDuration)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !clip.voiceLabel.isEmpty {
                            Text(clip.voiceLabel)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(isPlaying ? palette.accent : palette.inkMuted)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(
                        isPlaying ? palette.accent.opacity(0.12) : palette.cardElevated,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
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
                    AudioExcerptClipStore.shared.deleteClip(for: note.id)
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

    private enum NotesExportFormat {
        case markdown
        case html
    }

    private func exportNotesFile(format: NotesExportFormat) {
        let entries = NotesExportService.makeEntries(from: filteredNotes, booksByID: bookLookup)
        guard !entries.isEmpty else { return }
        let baseName: String = {
            if let selectedBookID, let b = bookLookup[selectedBookID] {
                return "\(b.title)-读书笔记"
            }
            return "观页书房读书笔记"
        }()
        do {
            switch format {
            case .markdown:
                let md = NotesExportService.renderObsidianMarkdown(entries: entries)
                exportedFileURL = try NotesExportService.writeExportFile(content: md, filenameBase: baseName, fileExtension: "md")
                exportBanner = "已生成 \(entries.count) 条 Markdown 笔记文件"
            case .html:
                let html = NotesExportService.renderStandaloneHTML(entries: entries)
                exportedFileURL = try NotesExportService.writeExportFile(content: html, filenameBase: baseName, fileExtension: "html")
                exportBanner = "已生成 \(entries.count) 条离线 HTML 归档"
            }
        } catch {
            exportBanner = "导出失败：\(error.localizedDescription)"
        }
    }

    private static let markdownDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func renderMarkdown(notes: [LocalReaderNote], bookTitles: [UUID: String]) -> String {
        guard !notes.isEmpty else { return "" }
        let grouped = Dictionary(grouping: notes) { note -> String in
            let title = note.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
            return bookTitles[note.bookID] ?? "未命名书籍"
        }
        let formatter = Self.markdownDateFormatter

        var lines: [String] = ["# 观页书房摘录与划线", ""]
        for bookTitle in grouped.keys.sorted() {
            lines.append("## 《\(bookTitle)》")
            lines.append("")
            for note in (grouped[bookTitle] ?? []).sorted(by: { $0.createdAt > $1.createdAt }) {
                let metaParts = [note.chapterTitle, formatter.string(from: note.createdAt)].filter { !$0.isEmpty }
                if !metaParts.isEmpty {
                    lines.append("*\(metaParts.joined(separator: " · "))*")
                }
                if !note.paragraphExcerpt.isEmpty {
                    lines.append("> \(note.paragraphExcerpt)")
                }
                if !note.content.isEmpty {
                    lines.append("- 批注：\(note.content)")
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}
