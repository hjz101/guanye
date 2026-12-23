import SwiftUI
import UIKit

struct ReaderTOCView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager

    let chapters: [Chapter]
    let prebuiltEntries: [ChapterEntry]?
    let currentChapterIndex: Int
    var isRefreshing: Bool = false
    var refreshMessage: String? = nil
    var onRefreshTOC: (() -> Void)? = nil
    var cachedIndicesOverride: Set<Int>? = nil
    var preloadTargetCount: Int? = nil
    var onQuickCacheChapters: ((Int) -> Void)? = nil
    var isAudioBook: Bool = false
    var lightweightChapterRows: Bool = true
    var bookmarks: [Bookmark]? = nil
    var notes: [LocalReaderNote]? = nil
    var foreshadowingChapterIndices: Set<Int> = []
    var onSelectBookmark: ((Bookmark) -> Void)? = nil
    var onDeleteBookmark: ((Bookmark) -> Void)? = nil
    var onSelectNote: ((LocalReaderNote) -> Void)? = nil
    var onDeleteNote: ((LocalReaderNote) -> Void)? = nil
    let onSelectChapter: (Int) -> Void

    @State private var isReversed = false
    @State private var searchText = ""
    @State private var section = RecordSection.chapters
    @State private var baseEntries: [ChapterEntry]
    @State private var displayedEntries: [ChapterEntry]
    @State private var searchDebounceTask: Task<Void, Never>? = nil

    init(
        chapters: [Chapter],
        currentChapterIndex: Int,
        isRefreshing: Bool = false,
        refreshMessage: String? = nil,
        onRefreshTOC: (() -> Void)? = nil,
        cachedIndicesOverride: Set<Int>? = nil,
        preloadTargetCount: Int? = nil,
        onQuickCacheChapters: ((Int) -> Void)? = nil,
        isAudioBook: Bool = false,
        lightweightChapterRows: Bool = true,
        bookmarks: [Bookmark]? = nil,
        notes: [LocalReaderNote]? = nil,
        foreshadowingChapterIndices: Set<Int> = [],
        onSelectBookmark: ((Bookmark) -> Void)? = nil,
        onDeleteBookmark: ((Bookmark) -> Void)? = nil,
        onSelectNote: ((LocalReaderNote) -> Void)? = nil,
        onDeleteNote: ((LocalReaderNote) -> Void)? = nil,
        onSelectChapter: @escaping (Int) -> Void
    ) {
        self.chapters = chapters
        self.prebuiltEntries = nil
        self.currentChapterIndex = currentChapterIndex
        self.isRefreshing = isRefreshing
        self.refreshMessage = refreshMessage
        self.onRefreshTOC = onRefreshTOC
        self.cachedIndicesOverride = cachedIndicesOverride
        self.preloadTargetCount = preloadTargetCount
        self.onQuickCacheChapters = onQuickCacheChapters
        self.isAudioBook = isAudioBook
        self.lightweightChapterRows = lightweightChapterRows
        self.bookmarks = bookmarks
        self.notes = notes
        self.foreshadowingChapterIndices = foreshadowingChapterIndices
        self.onSelectBookmark = onSelectBookmark
        self.onDeleteBookmark = onDeleteBookmark
        self.onSelectNote = onSelectNote
        self.onDeleteNote = onDeleteNote
        self.onSelectChapter = onSelectChapter
        let initial = Self.makeEntries(chapters: chapters, overrideIndices: cachedIndicesOverride)
        _baseEntries = State(initialValue: initial)
        _displayedEntries = State(initialValue: initial)
    }

    init(
        entries: [ChapterEntry],
        currentChapterIndex: Int,
        isAudioBook: Bool = false,
        lightweightChapterRows: Bool = true,
        onSelectChapter: @escaping (Int) -> Void
    ) {
        self.chapters = []
        self.prebuiltEntries = entries
        self.currentChapterIndex = currentChapterIndex
        self.isAudioBook = isAudioBook
        self.lightweightChapterRows = lightweightChapterRows
        self.onSelectChapter = onSelectChapter
        _baseEntries = State(initialValue: entries)
        _displayedEntries = State(initialValue: entries)
    }

    private enum RecordSection: String, CaseIterable, Identifiable {
        case chapters = "目录"
        case bookmarks = "书签"
        case notes = "笔记"
        var id: Self { self }
    }

    /// Pure value-type chapter row snapshot to prevent SwiftData `@Model` faulting during scrolling.
    struct ChapterEntry: Identifiable, Equatable, Sendable {
        let position: Int
        let title: String
        let isCached: Bool
        var id: Int { position }
    }

    struct ChapterRow: Identifiable {
        let position: Int
        let chapter: Chapter
        var id: Int { position }

        func isCached(overrideIndices: Set<Int>?) -> Bool {
            if let overrideIndices, overrideIndices.contains(position) {
                return true
            }
            return chapter.isCached
        }
    }

    static func upcomingCachedSummary(
        chapters: [Chapter],
        currentIndex: Int,
        overrideIndices: Set<Int>? = nil
    ) -> (contiguousAhead: Int, remainingCount: Int) {
        guard currentIndex >= 0, currentIndex < chapters.count else { return (0, 0) }
        let remaining = max(0, chapters.count - currentIndex - 1)
        var contiguous = 0
        if remaining > 0 {
            for pos in (currentIndex + 1)..<chapters.count {
                let cached = overrideIndices?.contains(pos) == true || chapters[pos].isCached
                if cached {
                    contiguous += 1
                } else {
                    break
                }
            }
        }
        return (contiguous, remaining)
    }

    static func upcomingCachedSummary(
        entries: [ChapterEntry],
        currentIndex: Int
    ) -> (contiguousAhead: Int, remainingCount: Int) {
        guard currentIndex >= 0, currentIndex < entries.count else { return (0, 0) }
        let remaining = max(0, entries.count - currentIndex - 1)
        var contiguous = 0
        if remaining > 0 {
            for pos in (currentIndex + 1)..<entries.count {
                if entries[pos].isCached {
                    contiguous += 1
                } else {
                    break
                }
            }
        }
        return (contiguous, remaining)
    }

    static func chapterRows(chapters: [Chapter], query: String, isReversed: Bool) -> [ChapterRow] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = chapters.enumerated().compactMap { position, chapter in
            query.isEmpty || chapter.title.localizedCaseInsensitiveContains(query)
                ? ChapterRow(position: position, chapter: chapter) : nil
        }
        return isReversed ? Array(rows.reversed()) : rows
    }

    static func makeEntries(chapters: [Chapter], overrideIndices: Set<Int>?) -> [ChapterEntry] {
        var entries: [ChapterEntry] = []
        entries.reserveCapacity(chapters.count)
        for (position, chapter) in chapters.enumerated() {
            let cached = overrideIndices?.contains(position) == true || chapter.isCached
            entries.append(ChapterEntry(position: position, title: chapter.title, isCached: cached))
        }
        return entries
    }

    static func filteredEntries(
        _ entries: [ChapterEntry],
        query: String,
        isReversed: Bool
    ) -> [ChapterEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return isReversed ? Array(entries.reversed()) : entries
        }
        let filtered = entries.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        return isReversed ? Array(filtered.reversed()) : filtered
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var totalChapterCount: Int {
        prebuiltEntries?.count ?? chapters.count
    }

    private func rebuildBaseEntries() {
        let fresh = prebuiltEntries ?? Self.makeEntries(chapters: chapters, overrideIndices: cachedIndicesOverride)
        baseEntries = fresh
        displayedEntries = Self.filteredEntries(fresh, query: searchText, isReversed: isReversed)
    }

    private func recomputeDisplayedEntries() {
        displayedEntries = Self.filteredEntries(baseEntries, query: searchText, isReversed: isReversed)
    }

    private func scheduleSearchFilter() {
        searchDebounceTask?.cancel()
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            recomputeDisplayedEntries()
            return
        }
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            recomputeDisplayedEntries()
        }
    }

    var body: some View {
        let currentPalette = palette
        let regularTitleFont = Font.bookSerif(size: 15.5, weight: .regular)
        let currentTitleFont = Font.bookSerif(size: 15.5, weight: .bold)

        NavigationStack {
            VStack(spacing: 0) {
                if appPrivacyLocked {
                    ContentUnavailableView("阅读已锁定", systemImage: "lock")
                        .foregroundStyle(currentPalette.inkSecondary)
                } else {
                    if bookmarks != nil || notes != nil {
                        Picker("阅读记录", selection: $section) {
                            ForEach(RecordSection.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .tint(currentPalette.accent)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                    if section == .chapters {
                        if let preloadTargetCount, !baseEntries.isEmpty {
                            let summary = Self.upcomingCachedSummary(
                                entries: baseEntries,
                                currentIndex: currentChapterIndex
                            )
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(currentPalette.accent)
                                Group {
                                    if summary.remainingCount == 0 {
                                        Text("已到最新章")
                                    } else if summary.contiguousAhead >= summary.remainingCount {
                                        Text("后续 \(summary.remainingCount) 章已全缓存")
                                    } else if preloadTargetCount > 0 {
                                        Text("后续已缓存 \(summary.contiguousAhead) 章 · 自动预缓 \(preloadTargetCount) 章")
                                    } else {
                                        Text("后续已缓存 \(summary.contiguousAhead) 章 · 自动预缓已关")
                                    }
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(currentPalette.inkSecondary)
                                .lineLimit(1)
                                Spacer(minLength: 6)
                                if let onQuickCacheChapters, summary.contiguousAhead < summary.remainingCount {
                                    Menu {
                                        Button("缓存后 10 章") { onQuickCacheChapters(10) }
                                        Button("缓存后 50 章") { onQuickCacheChapters(50) }
                                        Button("缓存全本剩余") { onQuickCacheChapters(summary.remainingCount + 1) }
                                    } label: {
                                        Text("补缓存")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(currentPalette.accent)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .liquidGlassSurface(
                                                currentPalette,
                                                in: Capsule(),
                                                interactive: true,
                                                tintOverride: currentPalette.accent.opacity(0.16)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(currentPalette.cardSurface.opacity(0.75))
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(currentPalette.cardBorder.opacity(0.55))
                                    .frame(height: 0.5)
                            }
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        if let msg = refreshMessage, !msg.isEmpty {
                            let isFailure = msg.contains("失败")
                            HStack(spacing: 6) {
                                Image(systemName: isFailure ? "exclamationmark.circle" : "checkmark.circle")
                                    .font(.caption2)
                                    .foregroundStyle(isFailure ? currentPalette.destructiveInk : currentPalette.accent)
                                Text(msg)
                                    .font(.caption)
                                    .foregroundStyle(currentPalette.inkSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 7)
                            .background(currentPalette.cardElevated.opacity(0.6))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        let annotatedChapters: Set<Int> = {
                            var s: Set<Int> = []
                            for bm in (bookmarks ?? []) { s.insert(bm.chapterIndex) }
                            for n in (notes ?? []) { s.insert(n.chapterIndex) }
                            return s
                        }()
                        ScrollViewReader { proxy in
                            ZStack(alignment: .bottomTrailing) {
                                List(displayedEntries) { entry in
                                    let isCurrent = entry.position == currentChapterIndex
                                    Button {
                                        onSelectChapter(entry.position)
                                    } label: {
                                        TOCChapterRowLabel(
                                            position: entry.position,
                                            title: entry.title,
                                            isCurrent: isCurrent,
                                            isCached: entry.isCached,
                                            isAudioBook: isAudioBook,
                                            hasForeshadowing: foreshadowingChapterIndices.contains(entry.position),
                                            hasAnnotation: annotatedChapters.contains(entry.position),
                                            titleFont: isCurrent ? currentTitleFont : regularTitleFont,
                                            accent: currentPalette.accent,
                                            inkPrimary: currentPalette.inkPrimary,
                                            inkMuted: currentPalette.inkMuted
                                        )
                                        .equatable()
                                    }
                                    .studyListRow(
                                        currentPalette,
                                        highlighted: isCurrent,
                                        lightweight: lightweightChapterRows
                                    )
                                    .id(entry.position)
                                }
                                .listStyle(.plain)
                                .scrollContentBackground(.hidden)
                                .overlay {
                                    if displayedEntries.isEmpty, !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        ContentUnavailableView(isAudioBook ? "没有匹配剧集" : "没有匹配章节", systemImage: "magnifyingglass")
                                            .foregroundStyle(currentPalette.inkSecondary)
                                    }
                                }
                                .onAppear {
                                    proxy.scrollTo(currentChapterIndex, anchor: .center)
                                }

                                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                   !displayedEntries.isEmpty,
                                   currentChapterIndex >= 0,
                                   currentChapterIndex < totalChapterCount {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(AppMotion.snappy) {
                                            proxy.scrollTo(currentChapterIndex, anchor: .center)
                                        }
                                    } label: {
                                        Label(isAudioBook ? "当前剧集" : "当前章", systemImage: "scope")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(currentPalette.inkPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .liquidGlassSurface(currentPalette, in: Capsule(), interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.trailing, 18)
                                    .padding(.bottom, 16)
                                    .accessibilityLabel(isAudioBook ? "定位到当前剧集" : "定位到当前章节")
                                }
                            }
                        }
                        .transition(.opacity)
                    } else if section == .bookmarks {
                        bookmarkList
                            .transition(.opacity)
                    } else {
                        noteList
                            .transition(.opacity)
                    }
                }
            }
            .animation(AppMotion.snappy, value: section)
            .animation(AppMotion.gentle, value: refreshMessage)
            .studyCanvas(currentPalette)
            .navigationTitle(isAudioBook ? "剧集" : "目录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: section == .chapters ? (isAudioBook ? "筛选剧集" : "筛选章节") : "搜索记录")
            .onChange(of: searchText) { _, _ in
                scheduleSearchFilter()
            }
            .onChange(of: isReversed) { _, _ in
                recomputeDisplayedEntries()
            }
            .onChange(of: chapters.count) { _, _ in
                guard prebuiltEntries == nil else { return }
                rebuildBaseEntries()
            }
            .onChange(of: cachedIndicesOverride) { _, _ in
                guard prebuiltEntries == nil else { return }
                rebuildBaseEntries()
            }
            .onChange(of: isRefreshing) { _, refreshing in
                guard !refreshing, prebuiltEntries == nil else { return }
                rebuildBaseEntries()
            }
            .onDisappear {
                searchDebounceTask?.cancel()
            }
            .onChange(of: appPrivacyLocked) { _, locked in
                if locked { searchText = "" }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        Text(isAudioBook ? "剧集" : section.rawValue)
                            .font(.bookSerif(size: 17, weight: .semibold))
                        Text("\(appPrivacyLocked ? 0 : recordCount)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(currentPalette.inkSecondary)
                    }
                    .foregroundStyle(currentPalette.inkPrimary)
                }
                if section == .chapters {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            isReversed.toggle()
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(isReversed ? currentPalette.accent : currentPalette.inkPrimary)
                                .rotationEffect(.degrees(isReversed ? 180 : 0))
                                .animation(AppMotion.snappy, value: isReversed)
                        }
                        .accessibilityLabel(isReversed ? "切换正序" : "切换倒序")
                    }

                    if let onRefreshTOC {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: onRefreshTOC) {
                                if isRefreshing {
                                    ProgressView()
                                        .tint(currentPalette.accent)
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(currentPalette.inkPrimary)
                                }
                            }
                            .disabled(isRefreshing || appPrivacyLocked)
                            .accessibilityLabel("刷新目录")
                        }
                    }
                }
            }
        }
    }

    private var recordCount: Int {
        switch section {
        case .chapters: totalChapterCount
        case .bookmarks: bookmarks?.count ?? 0
        case .notes: notes?.count ?? 0
        }
    }

    private func matches(_ values: String...) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || values.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private var bookmarkList: some View {
        let records = (bookmarks ?? []).filter { matches($0.chapterTitle, $0.excerpt, $0.note) }
        return List {
            if records.isEmpty { emptyRecords("还没有书签", systemImage: "bookmark") }
            ForEach(records) { bookmark in
                Button {
                    onSelectBookmark?(bookmark)
                } label: {
                    recordLabel(
                        title: bookmark.chapterTitle, excerpt: bookmark.excerpt, content: bookmark.note,
                        date: bookmark.createdAt)
                }
                .disabled(onSelectBookmark == nil)
                .studyListRow(palette)
                .swipeActions(edge: .trailing) {
                    if let onDeleteBookmark {
                        Button("删除", systemImage: "trash", role: .destructive) { onDeleteBookmark(bookmark) }
                            .tint(palette.destructiveInk)
                    }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }

    private var noteList: some View {
        let records = (notes ?? []).filter { matches($0.chapterTitle, $0.paragraphExcerpt, $0.content) }
        return List {
            if records.isEmpty { emptyRecords("还没有笔记", systemImage: "note.text") }
            ForEach(records) { note in
                Button {
                    onSelectNote?(note)
                } label: {
                    recordLabel(
                        title: note.chapterTitle, excerpt: note.paragraphExcerpt, content: note.content,
                        date: note.createdAt)
                }
                .disabled(onSelectNote == nil)
                .studyListRow(palette)
                .swipeActions(edge: .trailing) {
                    if let onDeleteNote {
                        Button("删除", systemImage: "trash", role: .destructive) { onDeleteNote(note) }
                            .tint(palette.destructiveInk)
                    }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }

    private func recordLabel(title: String, excerpt: String, content: String, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.isEmpty ? "章节记录" : title)
                .font(.bookSerif(size: 15.5, weight: .semibold)).foregroundStyle(palette.inkPrimary).lineLimit(1)
            if !excerpt.isEmpty {
                Text(excerpt).font(.subheadline).foregroundStyle(palette.inkSecondary).lineLimit(2)
            }
            if !content.isEmpty {
                Text(content).font(.subheadline).foregroundStyle(palette.inkPrimary).lineLimit(3)
            }
            Text(date, style: .date).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func emptyRecords(_ title: String, systemImage: String) -> some View {
        ContentUnavailableView(searchText.isEmpty ? title : "没有匹配记录", systemImage: systemImage)
            .foregroundStyle(palette.inkSecondary)
            .studyListRow(palette)
    }
}

private struct TOCChapterRowLabel: View, Equatable {
    let position: Int
    let title: String
    let isCurrent: Bool
    let isCached: Bool
    let isAudioBook: Bool
    let hasForeshadowing: Bool
    let hasAnnotation: Bool
    let titleFont: Font
    let accent: Color
    let inkPrimary: Color
    let inkMuted: Color

    var body: some View {
        let num = position + 1
        HStack(spacing: 10) {
            Text(num < 10 ? "0\(num)" : "\(num)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isCurrent ? accent : inkMuted)
                .frame(minWidth: 26, alignment: .leading)

            Text(title)
                .font(titleFont)
                .foregroundStyle(isCurrent ? accent : inkPrimary)
                .lineLimit(1)

            Spacer()

            if hasForeshadowing {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accent.opacity(0.88))
            }

            if hasAnnotation {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(inkMuted.opacity(0.85))
            }

            if isCached {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(isAudioBook ? accent : inkMuted)
            }
        }
        .padding(.vertical, 3)
    }
}
