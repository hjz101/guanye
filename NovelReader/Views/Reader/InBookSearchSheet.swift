import SwiftData
import SwiftUI

/// Searches all local or cached chapters of the active book and jumps directly to the matching sentence offset.
struct InBookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let chapters: [Chapter]
    let onSelectMatch: (InBookSearchMatch) -> Void

    private enum SearchMode: String, CaseIterable, Identifiable { case exact = "精确搜索", semantic = "模糊语义"; var id: String { rawValue } }
    @State private var searchMode: SearchMode = .exact
    @State private var spoilerSafeOnly = true
    @State private var query = ""
    @State private var matches: [InBookSearchMatch] = []
    @State private var isSearching = false
    @State private var searchedOnce = false
    @State private var activeSearchTask: Task<Void, Never>?

    init(book: Book, chapters: [Chapter], initialQuery: String = "", initialMatches: [InBookSearchMatch] = [], onSelectMatch: @escaping (InBookSearchMatch) -> Void) {
        self.book = book
        self.chapters = chapters
        self.onSelectMatch = onSelectMatch
        _query = State(initialValue: initialQuery)
        _matches = State(initialValue: initialMatches)
        _searchedOnce = State(initialValue: !initialMatches.isEmpty)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.inkMuted)
                        TextField("搜索书内人物、伏笔或关键词...", text: $query)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .onSubmit {
                                triggerSearch()
                            }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        Button("搜索") {
                            triggerSearch()
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .studyCard(palette, cornerRadius: 16)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    HStack(spacing: 10) {
                        Picker("搜索模式", selection: $searchMode) {
                            ForEach(SearchMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        if searchMode == .semantic {
                            Toggle("防剧透", isOn: $spoilerSafeOnly)
                                .font(.caption2.weight(.medium))
                                .tint(palette.accent)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, 16)

                    if book.isOnlineNovel, InBookSearchCacheSupport.cachedCount(chapters) < max(book.totalChapters, chapters.count) {
                        InBookSearchCacheCard(book: book, chapters: chapters, palette: palette)
                            .padding(.horizontal, 16)
                    }

                    if isSearching {
                        Spacer()
                        ProgressView("正在检索全书章节...")
                        Spacer()
                    } else if matches.isEmpty {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.largeTitle)
                                .foregroundStyle(palette.inkMuted)
                            Text(searchedOnce ? "未找到匹配段落" : "本地书籍支持全本检索，在线书籍支持已缓存章节检索")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        Spacer()
                    } else {
                        List(matches) { item in
                            Button {
                                onSelectMatch(item)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(item.chapterTitle)
                                            .font(.bookSerif(size: 14.5, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .lineLimit(1)
                                        Spacer()
                                        if let score = item.relevanceScore {
                                            Text("相关度 \(Int((min(max(score, 0), 1) * 100).rounded()))%")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(palette.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.accent.opacity(0.12), in: Capsule())
                                        }
                                        Text("第 \(item.chapterIndex + 1) 章")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    Text(highlightedSnippet(item.snippet, keyword: query))
                                        .font(.caption)
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(3)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .studyListRow(palette)
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle("书内搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkPrimary)
                }
            }
            .onChange(of: searchMode) { _, _ in
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    triggerSearch()
                }
            }
            .onChange(of: spoilerSafeOnly) { _, _ in
                if searchMode == .semantic, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    triggerSearch()
                }
            }
            .onDisappear {
                activeSearchTask?.cancel()
            }
        }
    }

    private func triggerSearch() {
        activeSearchTask?.cancel()
        activeSearchTask = Task {
            await runSearch()
        }
    }

    private func highlightedSnippet(_ snippet: String, keyword: String) -> AttributedString {
        var attr = AttributedString(snippet)
        let needle = settings.chineseScriptMode(for: book.id).convert(keyword.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return attr }
        var searchStart = attr.startIndex
        while let range = attr[searchStart...].range(of: needle, options: .caseInsensitive) {
            attr[range].foregroundColor = palette.accent
            attr[range].font = .caption.bold()
            searchStart = range.upperBound
        }
        return attr
    }

    private func runSearch() async {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return }
        isSearching = true
        searchedOnce = true
        defer { isSearching = false }

        let scriptMode = settings.chineseScriptMode(for: book.id)
        let bookTitle = book.title
        let activeRules: [ReplaceRuleSnapshot] = {
            guard settings.replaceRulesEnabled(for: book.id) else { return [] }
            let desc = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
            return ((try? modelContext.fetch(desc)) ?? []).map(\.snapshot)
        }()
        let smartFormatConfig = WebNovelSmartFormatStore.currentSnapshot()
        let postPipeline = !activeRules.isEmpty || smartFormatConfig.isEnabled
        let descriptor = BookDescriptor(book: book)
        let chapterPayload: [(position: Int, meta: ChapterMeta, cached: String?)] = chapters.enumerated().map { position, ch in
            (
                position,
                ChapterMeta(index: ch.index, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength),
                ch.cachedContent
            )
        }

        let mode = searchMode
        let maxChapter: Int? = (mode == .semantic && spoilerSafeOnly) ? book.currentChapterIndex : nil
        let found = await Task.detached(priority: .userInitiated) { () -> [InBookSearchMatch] in
            let txtProvider = LocalTXTProvider()
            let epubProvider = LocalEPUBProvider()

            if mode == .semantic {
                var inputs: [LocalSemanticSearchEngine.ChapterInput] = []
                for entry in chapterPayload {
                    if Task.isCancelled { return [] }
                    if let maxChapter, entry.position > maxChapter { continue }
                    let text: String
                    if let cached = entry.cached, !cached.isEmpty {
                        text = cached
                    } else if descriptor.sourceType == .localTXT {
                        text = (try? await txtProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                    } else if descriptor.sourceType == .localEPUB {
                        text = (try? await epubProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                    } else {
                        continue
                    }
                    if !text.isEmpty {
                        let stripped = TextPaginator.stripDuplicateLeadingTitle(
                            chapterTitle: entry.meta.title,
                            content: text
                        )
                        let replaced = activeRules.isEmpty
                            ? stripped
                            : ReplaceRuleEngine.apply(rules: activeRules, to: stripped, bookTitle: bookTitle)
                        let formatted = WebNovelSmartFormatter.applyIfEnabled(to: replaced, config: smartFormatConfig)
                        let displayContent = scriptMode.convert(formatted)
                        if !displayContent.isEmpty {
                            inputs.append(.init(index: entry.position, title: scriptMode.convert(entry.meta.title), content: displayContent))
                        }
                    }
                }
                let convertedNeedle = scriptMode.convert(needle)
                let semanticHits = LocalSemanticSearchEngine.search(
                    query: convertedNeedle,
                    chapters: inputs,
                    maxChapterIndex: maxChapter,
                    limit: 30
                )
                return semanticHits.map { hit in
                    let nsParagraph = hit.paragraphText as NSString
                    let directRange = nsParagraph.range(of: convertedNeedle, options: [.caseInsensitive, .diacriticInsensitive])
                    let hitRange = directRange.location != NSNotFound
                        ? directRange
                        : NSRange(location: 0, length: min(nsParagraph.length, 16))
                    return InBookSearchMatch(
                        chapterIndex: hit.chapterIndex,
                        chapterTitle: hit.chapterTitle,
                        bodyParagraphIndex: hit.bodyParagraphIndex,
                        paragraphOccurrence: 0,
                        paragraphText: hit.paragraphText,
                        localHitRange: hitRange,
                        needle: convertedNeedle,
                        snippet: hit.snippet,
                        relevanceScore: hit.score,
                        isPostPipeline: postPipeline
                    )
                }
            }

            var results: [InBookSearchMatch] = []
            for entry in chapterPayload {
                if Task.isCancelled { return [] }
                if results.count >= 120 { break }
                let text: String
                if let cached = entry.cached, !cached.isEmpty {
                    text = cached
                } else if descriptor.sourceType == .localTXT {
                    text = (try? await txtProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                } else if descriptor.sourceType == .localEPUB {
                    text = (try? await epubProvider.fetchContent(for: descriptor, chapter: entry.meta)) ?? ""
                } else {
                    continue
                }

                results.append(contentsOf: ChapterBodyText.searchMatches(
                    chapterIndex: entry.position,
                    chapterTitle: entry.meta.title,
                    content: text,
                    needle: needle,
                    scriptMode: scriptMode,
                    limit: min(4, 120 - results.count),
                    rules: activeRules,
                    bookTitle: bookTitle,
                    smartFormatConfig: smartFormatConfig
                ))
            }
            return results
        }.value

        guard !Task.isCancelled else { return }
        matches = found
    }
}
