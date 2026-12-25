import SwiftData
import SwiftUI

enum GlobalFullTextMatchKind: String, CaseIterable, Identifiable, Sendable {
    case chapter
    case note
    case clue

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chapter: return "章节正文"
        case .note: return "划线批注"
        case .clue: return "伏笔线索"
        }
    }

    var systemImage: String {
        switch self {
        case .chapter: return "doc.text.magnifyingglass"
        case .note: return "highlighter"
        case .clue: return "sparkles"
        }
    }
}

struct GlobalFullTextHit: Identifiable, Hashable, Sendable {
    let id: String
    let kind: GlobalFullTextMatchKind
    let bookID: UUID
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    let snippet: String
}

struct GlobalFullTextSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let onOpenHit: (Book, Int) -> Void

    @State private var query = ""
    @State private var scope: GlobalFullTextMatchKind? = nil
    @State private var hits: [GlobalFullTextHit] = []
    @State private var isSearching = false
    @State private var searchService = LocalLibrarySearchService()
    @State private var searchTask: Task<Void, Never>? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookLookup: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.inkMuted)
                        TextField("搜名场面、金句、人物或关键词…", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { triggerSearch() }
                        if !query.isEmpty {
                            Button {
                                query = ""
                                searchService.cancel()
                                hits = []
                                isSearching = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                    .studyListRow(palette)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            scopeChip(title: "全部来源", selected: scope == nil) {
                                withAnimation(AppMotion.snappy) {
                                    scope = nil
                                }
                                triggerSearch()
                            }
                            ForEach(GlobalFullTextMatchKind.allCases) { kind in
                                scopeChip(title: kind.displayName, selected: scope == kind) {
                                    withAnimation(AppMotion.snappy) {
                                        scope = (scope == kind) ? nil : kind
                                    }
                                    triggerSearch()
                                }
                            }
                        }
                    }
                    .studyListRow(palette)

                    Text("支持本地 TXT/EPUB、已缓存网文章节、划线批注与伏笔线索（按需流式检索）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .studyListRow(palette)
                }

                if isSearching && hits.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(palette.accent)
                        Text("正在检索全书库…")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
                    .listRowBackground(Color.clear)
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        "跨书全文与笔记检索",
                        systemImage: "text.magnifyingglass",
                        description: Text("输入记忆中的台词、招式、地名或批注关键词，流式搜遍本地书籍、已缓存正文、划线笔记与伏笔线索。")
                    )
                    .listRowBackground(Color.clear)
                } else if hits.isEmpty {
                    ContentUnavailableView(
                        "未找到「\(query)」",
                        systemImage: "magnifyingglass",
                        description: Text("支持本地 TXT/EPUB、已缓存在线章节及全部划线/伏笔，可尝试换词或先缓存目标书籍章节。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section("命中结果（\(hits.count)\(isSearching ? "…" : "") 条）") {
                        ForEach(hits) { hit in
                            Button {
                                guard let targetBook = bookLookup[hit.bookID] else { return }
                                dismiss()
                                onOpenHit(targetBook, hit.chapterIndex)
                            } label: {
                                hitRow(hit)
                            }
                            .buttonStyle(.plain)
                            .studyListRow(palette)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .animation(AppMotion.gentle, value: isSearching)
            .animation(AppMotion.snappy, value: hits.count)
            .studyCanvas(palette)
            .navigationTitle("全书库全文检索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: query) { _, _ in
                triggerSearch()
            }
            .onDisappear {
                searchTask?.cancel()
                searchService.cancel()
            }
        }
    }

    private func scopeChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func hitRow(_ hit: GlobalFullTextHit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(hit.kind.displayName, systemImage: hit.kind.systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(palette.accent.opacity(0.12), in: Capsule())

                Text("《\(hit.bookTitle)》")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Spacer()

                Text(hit.chapterTitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Text(highlightedSnippet(hit.snippet, keyword: query))
                .font(.bookSerif(size: 13.5))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(3)
        }
        .padding(.vertical, 4)
    }

    private func highlightedSnippet(_ snippet: String, keyword: String) -> AttributedString {
        var attributed = AttributedString(snippet)
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return attributed }
        var searchRange = attributed.startIndex..<attributed.endIndex
        while let range = attributed[searchRange].range(of: kw, options: .caseInsensitive) {
            attributed[range].foregroundColor = palette.accent
            attributed[range].backgroundColor = palette.accent.opacity(0.16)
            attributed[range].inlinePresentationIntent = .stronglyEmphasized
            searchRange = range.upperBound..<attributed.endIndex
        }
        return attributed
    }

    private func triggerSearch() {
        searchTask?.cancel()
        searchService.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hits = []
            isSearching = false
            return
        }
        let currentScope = scope
        hits = []
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }

            // 1. Lightweight in-memory foreshadowing clue matches (always excludes private bookshelf).
            if currentScope == nil || currentScope == .clue {
                let clueHits = searchClues(keyword: trimmed)
                if !clueHits.isEmpty {
                    hits.append(contentsOf: clueHits)
                }
            }

            guard currentScope != .clue else {
                isSearching = false
                return
            }

            // 2. Stream local TXT/EPUB, cached online chapters, notes, and bookmarks without faulting whole books into RAM.
            let streamTask = searchService.search(
                keyword: trimmed,
                in: modelContext,
                onBatch: { batch in
                    let mapped: [GlobalFullTextHit] = batch.compactMap { item in
                        let kind: GlobalFullTextMatchKind = (item.kind == .content) ? .chapter : .note
                        if let currentScope, currentScope != kind { return nil }
                        return GlobalFullTextHit(
                            id: item.id,
                            kind: kind,
                            bookID: item.bookID,
                            bookTitle: item.bookTitle,
                            chapterIndex: item.chapterIndex,
                            chapterTitle: item.chapterTitle,
                            snippet: item.snippet
                        )
                    }
                    if !mapped.isEmpty {
                        let remaining = max(0, 120 - hits.count)
                        if remaining > 0 {
                            hits.append(contentsOf: mapped.prefix(remaining))
                        }
                    }
                },
                onFinish: {
                    isSearching = false
                }
            )
            await streamTask.value
        }
    }

    private func searchClues(keyword: String) -> [GlobalFullTextHit] {
        let visibleClues = ForeshadowingStore.shared.clues.filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        var out: [GlobalFullTextHit] = []
        for clue in visibleClues {
            let combined = [clue.excerpt, clue.note, clue.resolvedNote]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ｜ ")
            guard combined.range(of: keyword, options: .caseInsensitive) != nil else { continue }
            out.append(GlobalFullTextHit(
                id: "clue-\(clue.id.uuidString)",
                kind: .clue,
                bookID: clue.bookID,
                bookTitle: clue.bookTitle.isEmpty ? (bookLookup[clue.bookID]?.title ?? "未命名书籍") : clue.bookTitle,
                chapterIndex: max(0, clue.chapterIndex),
                chapterTitle: clue.chapterTitle.isEmpty ? "第 \(clue.chapterIndex + 1) 章" : clue.chapterTitle,
                snippet: String(combined.prefix(120))
            ))
            if out.count >= 40 { break }
        }
        return out
    }
}
