import SwiftData
import SwiftUI

struct GlobalFullTextSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \LocalReaderNote.createdAt, order: .reverse)
    private var allNotes: [LocalReaderNote]

    let books: [Book]
    let onOpenHit: (Book, Int) -> Void

    @State private var query = ""
    @State private var scope: GlobalFullTextMatchKind? = nil
    @State private var corpus: GlobalFullTextSearchCorpus? = nil
    @State private var hits: [GlobalFullTextHit] = []
    @State private var isSearching = false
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
                                hits = []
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

                    if let corpus {
                        Text("已索引 \(corpus.chapters.count) 个缓存章节 · \(corpus.notes.count) 条划线批注 · \(corpus.clues.count) 条伏笔")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                            .studyListRow(palette)
                    }
                }

                if isSearching {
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
                        description: Text("输入记忆中的台词、招式、地名或批注关键词，一次搜遍全书架已缓存正文、划线笔记与伏笔线索。")
                    )
                    .listRowBackground(Color.clear)
                } else if hits.isEmpty {
                    ContentUnavailableView(
                        "未找到「\(query)」",
                        systemImage: "magnifyingglass",
                        description: Text("仅已缓存到本地的在线章节与全部划线/伏笔参与全文检索，可尝试换词或先缓存目标书籍章节。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section("命中结果（\(hits.count)\(hits.count >= 120 ? "+" : "") 条）") {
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
            .onAppear {
                if corpus == nil {
                    let visibleBooks = books.filter { !PrivateBookshelfStore.shared.isPrivate($0.id) }
                    let visibleNotes = allNotes.filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
                    let visibleClues = ForeshadowingStore.shared.clues.filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
                    corpus = GlobalFullTextSearchService.buildCorpus(
                        books: visibleBooks,
                        notes: visibleNotes,
                        clues: visibleClues
                    )
                }
            }
            .onChange(of: query) { _, _ in
                triggerSearch()
            }
            .onDisappear {
                searchTask?.cancel()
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
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let corpus else {
            hits = []
            isSearching = false
            return
        }
        let currentScope = scope
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) {
                GlobalFullTextSearchService.search(query: trimmed, in: corpus, scope: currentScope)
            }.value
            guard !Task.isCancelled else { return }
            hits = found
            isSearching = false
        }
    }
}
