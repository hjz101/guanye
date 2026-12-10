import SwiftUI

struct ReaderTOCView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager

    let chapters: [Chapter]
    let currentChapterIndex: Int
    var isRefreshing: Bool = false
    var refreshMessage: String? = nil
    var onRefreshTOC: (() -> Void)? = nil
    var cachedIndicesOverride: Set<Int>? = nil
    var preloadTargetCount: Int? = nil
    var onQuickCacheChapters: ((Int) -> Void)? = nil
    var isAudioBook: Bool = false
    var bookmarks: [Bookmark]? = nil
    var notes: [LocalReaderNote]? = nil
    var onSelectBookmark: ((Bookmark) -> Void)? = nil
    var onDeleteBookmark: ((Bookmark) -> Void)? = nil
    var onSelectNote: ((LocalReaderNote) -> Void)? = nil
    var onDeleteNote: ((LocalReaderNote) -> Void)? = nil
    let onSelectChapter: (Int) -> Void

    @State private var isReversed = false
    @State private var searchText = ""
    @State private var section = RecordSection.chapters

    private enum RecordSection: String, CaseIterable, Identifiable {
        case chapters = "目录"
        case bookmarks = "书签"
        case notes = "笔记"
        var id: Self { self }
    }

    struct ChapterRow: Identifiable {
        let position: Int
        let chapter: Chapter
        var id: Int { position }

        func isCached(overrideIndices: Set<Int>?) -> Bool {
            chapter.isCached || overrideIndices?.contains(position) == true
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
                let cached = chapters[pos].isCached || overrideIndices?.contains(pos) == true
                if cached {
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

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var displayedChapters: [ChapterRow] {
        Self.chapterRows(chapters: chapters, query: searchText, isReversed: isReversed)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if appPrivacyLocked {
                    ContentUnavailableView("阅读已锁定", systemImage: "lock")
                        .foregroundStyle(palette.inkSecondary)
                } else {
                    if bookmarks != nil || notes != nil {
                        Picker("阅读记录", selection: $section) {
                            ForEach(RecordSection.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .tint(palette.accent)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                    if section == .chapters {
                        if let preloadTargetCount, !chapters.isEmpty {
                            let summary = Self.upcomingCachedSummary(
                                chapters: chapters,
                                currentIndex: currentChapterIndex,
                                overrideIndices: cachedIndicesOverride
                            )
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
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
                                .foregroundStyle(palette.inkSecondary)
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
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(palette.cardSurface.opacity(0.75))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        if let msg = refreshMessage, !msg.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: msg.contains("失败") ? "exclamationmark.circle" : "checkmark.circle")
                                    .font(.caption2)
                                    .foregroundStyle(palette.accent)
                                Text(msg)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 7)
                            .background(palette.cardElevated.opacity(0.6))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        ScrollViewReader { proxy in
                            List(displayedChapters) { row in
                                let isCurrent = row.position == currentChapterIndex
                                Button {
                                    onSelectChapter(row.position)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(String(format: "%02d", row.position + 1))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                            .frame(minWidth: 26, alignment: .leading)

                                        Text(row.chapter.title)
                                            .font(.bookSerif(size: 15.5, weight: isCurrent ? .bold : .regular))
                                            .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                            .lineLimit(1)

                                        Spacer()

                                        if row.isCached(overrideIndices: cachedIndicesOverride) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(isAudioBook ? palette.accent : palette.inkMuted)
                                        }
                                    }
                                    .padding(.vertical, 3)
                                }
                                .studyListRow(palette, highlighted: isCurrent)
                                .id(row.position)
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .onAppear {
                                proxy.scrollTo(currentChapterIndex, anchor: .center)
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
            .animation(AppMotion.snappy, value: isReversed)
            .animation(AppMotion.gentle, value: refreshMessage)
            .studyCanvas(palette)
            .navigationTitle(isAudioBook ? "剧集" : "目录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: section == .chapters ? (isAudioBook ? "筛选剧集" : "筛选章节") : "搜索记录")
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
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .foregroundStyle(palette.inkPrimary)
                }
                if section == .chapters {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            withAnimation(AppMotion.snappy) {
                                isReversed.toggle()
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(isReversed ? palette.accent : palette.inkPrimary)
                                .rotationEffect(.degrees(isReversed ? 180 : 0))
                        }
                        .accessibilityLabel(isReversed ? "切换正序" : "切换倒序")
                    }

                    if let onRefreshTOC {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: onRefreshTOC) {
                                if isRefreshing {
                                    ProgressView()
                                        .tint(palette.accent)
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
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
        case .chapters: chapters.count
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
                            .tint(palette.accent)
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
                            .tint(palette.accent)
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
