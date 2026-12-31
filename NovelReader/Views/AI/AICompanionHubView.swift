import SwiftData
import SwiftUI

/// Level-1 "AI 伴读" root tab organizing collected AI companion knowledge by book (archived books only)
/// with a top swipeable Reading Butler carousel (Daily Recommendations, Eye-Rest/Late-Night, Daily Echo & Weekly Review).
struct AICompanionHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \Book.lastReadAt, order: .reverse) private var books: [Book]
    @Query private var allCharacters: [BookCharacterEntry]
    @Query(sort: \ReadingSession.recordedAt, order: .reverse) private var readingSessions: [ReadingSession]
    @Query(sort: \LocalReaderNote.createdAt, order: .reverse) private var localNotes: [LocalReaderNote]

    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var clueStore = ForeshadowingStore.shared
    @State private var codexStore = WorldbuildingCodexStore.shared
    @State private var collector = AICompanionAutoCollector.shared
    @State private var privateShelf = PrivateBookshelfStore.shared

    @State private var searchText = ""
    @State private var selectedBookID: UUID? = nil
    @State private var navigationPath = NavigationPath()
    @State private var showMascotPicker = false
    @State private var showAISettings = false
    @State private var showAddBookSheet = false
    @State private var showWeeklySheet = false
    @State private var showKnowledgeBrain = false
    @State private var cachedHubSnapshot: CachedHubSnapshot?

    private struct CachedHubSnapshot {
        let signature: String
        let archived: [BookArchiveSummary]
        let unarchived: [Book]
        let totalArchiveItems: Int
        let todayMinutes: Int
        let dailyEcho: DailyMemoryEcho?
        let catchupBriefs: [SerialCatchupBriefItem]
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme, forTabKey: "aiCompanion")
    }

    private var privateBookTitles: Set<String> {
        _ = privateShelf.privateBookIDs
        return Set(
            books
                .filter { privateShelf.isPrivate($0.id) }
                .map(\.title)
                .filter { !$0.isEmpty }
        )
    }

    private var readableBooks: [Book] {
        _ = privateShelf.privateBookIDs
        return books.filter {
            !($0.isPreviewOnly ?? false)
                && $0.sourceType.mediaCategory == .novel
                && !privateShelf.isPrivate($0.id)
        }
    }

    private var visibleReadingSessions: [ReadingSession] {
        let hiddenTitles = privateBookTitles
        return readingSessions.filter { session in
            !privateShelf.isPrivate(session.bookID)
                && (session.bookTitle.isEmpty || !hiddenTitles.contains(session.bookTitle))
        }
    }

    private var visibleLocalNotes: [LocalReaderNote] {
        _ = privateShelf.privateBookIDs
        return localNotes.filter { !privateShelf.isPrivate($0.bookID) }
    }

    private var visibleClues: [ForeshadowingClue] {
        _ = privateShelf.privateBookIDs
        return clueStore.clues.filter { !privateShelf.isPrivate($0.bookID) }
    }

    private var visibleCharacters: [BookCharacterEntry] {
        _ = privateShelf.privateBookIDs
        return allCharacters.filter { !privateShelf.isPrivate($0.bookID) }
    }

    private var visibleCodexEntries: [WorldbuildingEntry] {
        _ = privateShelf.privateBookIDs
        return codexStore.allEntries.filter { !privateShelf.isPrivate($0.bookID) }
    }

    private struct BookArchiveSummary: Identifiable {
        let book: Book
        let characterCount: Int
        let clueCount: Int
        let codexCount: Int
        let digestCount: Int
        let sessionCount: Int
        let watermark: AICompanionCollectionWatermark?
        let pendingChapterCount: Int

        var id: UUID { book.id }

        var totalItems: Int {
            characterCount + clueCount + codexCount + digestCount + sessionCount
        }

        var hasAnyData: Bool { totalItems > 0 || watermark != nil }
    }

    private var allSummaries: [BookArchiveSummary] {
        _ = memoryStore.revision
        var charMap: [UUID: Int] = [:]
        for entry in visibleCharacters { charMap[entry.bookID, default: 0] += 1 }
        var cluesByBook: [UUID: Int] = [:]
        for c in visibleClues { cluesByBook[c.bookID, default: 0] += 1 }
        var codexByBook: [UUID: Int] = [:]
        for e in visibleCodexEntries { codexByBook[e.bookID, default: 0] += 1 }

        return readableBooks.map { book in
            let mem = memoryStore.memory(for: book.id)
            let pending = memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: book.currentChapterIndex)?.count ?? 0
            return BookArchiveSummary(
                book: book,
                characterCount: charMap[book.id, default: 0],
                clueCount: cluesByBook[book.id, default: 0],
                codexCount: codexByBook[book.id, default: 0],
                digestCount: mem.digests.count,
                sessionCount: mem.sessions.count,
                watermark: mem.collectionWatermark,
                pendingChapterCount: pending
            )
        }
    }

    /// Only show books that already have AI companion archive data (or are actively collecting right now).
    private var archivedSummaries: [BookArchiveSummary] {
        allSummaries
            .filter { $0.hasAnyData || collector.isCollecting(bookID: $0.book.id) }
            .sorted { lhs, rhs in
                let ld = lhs.watermark?.lastCollectedAt ?? lhs.book.lastReadAt
                let rd = rhs.watermark?.lastCollectedAt ?? rhs.book.lastReadAt
                return ld > rd
            }
    }

    private var unarchivedBooks: [Book] {
        let archivedIDs = Set(archivedSummaries.map(\.id))
        return readableBooks.filter { !archivedIDs.contains($0.id) }
    }

    private func filteredSummaries(from archived: [BookArchiveSummary]) -> [BookArchiveSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return archived }
        return archived.filter {
            $0.book.title.lowercased().contains(query) || $0.book.author.lowercased().contains(query)
        }
    }

    private var todayReadingMinutes: Int {
        let todayKey = AICompanionButlerStore.todayKey()
        let secs = visibleReadingSessions.filter { $0.dayKey == todayKey }.reduce(0) { $0 + $1.durationSeconds }
        return secs / 60
    }

    private var weeklyStats: (minutes: Int, activeDays: Int, topBooks: [String]) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let recent = visibleReadingSessions.filter { $0.recordedAt >= cutoff }
        let totalSecs = recent.reduce(0) { $0 + $1.durationSeconds }
        let days = Set(recent.map(\.dayKey)).count
        var byTitle: [String: Int] = [:]
        for s in recent where !s.bookTitle.isEmpty {
            byTitle[s.bookTitle, default: 0] += s.durationSeconds
        }
        let top = byTitle.sorted { $0.value > $1.value }.map(\.key)
        return (totalSecs / 60, days, top)
    }

    private func dailyEcho(from archived: [BookArchiveSummary]) -> DailyMemoryEcho? {
        let noteTuples = visibleLocalNotes.prefix(30).map {
            (bookID: $0.bookID, bookTitle: $0.bookTitle, excerpt: $0.paragraphExcerpt, content: $0.content, chapterTitle: $0.chapterTitle)
        }
        var digestTuples: [(bookID: UUID, bookTitle: String, digest: AICompanionPlotDigest)] = []
        for item in archived.prefix(10) {
            for d in memoryStore.memory(for: item.book.id).digests.suffix(2) {
                digestTuples.append((bookID: item.book.id, bookTitle: item.book.title, digest: d))
            }
        }
        return AICompanionButlerStore.pickDailyEcho(
            notes: noteTuples,
            clues: visibleClues,
            digests: digestTuples
        )
    }

    private var serialCatchupBriefs: [SerialCatchupBriefItem] {
        _ = memoryStore.revision
        let candidates = readableBooks.filter { $0.unreadUpdateCount > 0 || $0.readingStatus == .fattening }
        return candidates.prefix(4).map { book in
            let badge: String = {
                if book.unreadUpdateCount > 0 { return "新更 \(book.unreadUpdateCount) 章" }
                return "养肥中"
            }()
            let latestDigest = memoryStore.digests(for: book.id, throughChapterIndex: max(0, book.currentChapterIndex)).last
            let latestClue = clueStore.clues(for: book.id).first(where: { $0.status == .pending && $0.chapterIndex <= book.currentChapterIndex })
            let recap: String
            if let digest = latestDigest {
                recap = "上情(\(digest.rangeLabel))：\(digest.summary)"
            } else if let clue = latestClue {
                recap = "悬念：\(clue.note)"
            } else {
                recap = "读至第 \(book.currentChapterIndex + 1) 章，点击继续整理或续读"
            }
            return SerialCatchupBriefItem(
                bookID: book.id,
                bookTitle: book.title,
                badgeText: badge,
                recapLine: recap
            )
        }
    }

    private var hubSnapshotSignature: String {
        let todayKey = AICompanionButlerStore.todayKey()
        let vBooks = readableBooks
        let vSessions = visibleReadingSessions
        let vNotes = visibleLocalNotes
        let firstBook = vBooks.first
        let firstSession = vSessions.first
        let firstNote = vNotes.first
        let privateSig = privateShelf.privateBookIDs.map(\.uuidString).sorted().joined(separator: ",")
        let activeCollecting = collector.statusByBook
            .filter(\.value.isRunning)
            .map(\.key.uuidString)
            .sorted()
            .joined(separator: ",")
        return "\(todayKey)|b:\(vBooks.count):\(firstBook?.id.uuidString ?? ""):\(firstBook?.currentChapterIndex ?? -1):\(firstBook?.unreadUpdateCount ?? 0)|c:\(visibleCharacters.count)|cl:\(visibleClues.count)|cx:\(visibleCodexEntries.count)|m:\(memoryStore.revision)|s:\(vSessions.count):\(firstSession?.durationSeconds ?? 0)|n:\(vNotes.count):\(firstNote?.id.uuidString ?? "")|col:\(activeCollecting)|priv:\(privateSig)"
    }

    private func buildHubSnapshot(signature: String) -> CachedHubSnapshot {
        let archived = archivedSummaries
        let archivedIDs = Set(archived.map(\.id))
        let unarchived = readableBooks.filter { !archivedIDs.contains($0.id) }
        let totalArchiveItems = archived.reduce(0) { $0 + $1.totalItems }
        return CachedHubSnapshot(
            signature: signature,
            archived: archived,
            unarchived: unarchived,
            totalArchiveItems: totalArchiveItems,
            todayMinutes: todayReadingMinutes,
            dailyEcho: dailyEcho(from: archived),
            catchupBriefs: serialCatchupBriefs
        )
    }

    var body: some View {
        let sig = hubSnapshotSignature
        let hubSnapshot = (cachedHubSnapshot?.signature == sig ? cachedHubSnapshot : nil) ?? buildHubSnapshot(signature: sig)
        NavigationStack(path: $navigationPath) {
            GeometryReader { proxy in
                let isWideSplit = proxy.size.width >= 820
                let archived = hubSnapshot.archived
                if isWideSplit {
                    HStack(spacing: 0) {
                        bookListScrollView(isSplitMode: true, snapshot: hubSnapshot)
                            .frame(width: min(390, proxy.size.width * 0.42))
                        Divider().opacity(0.35)
                        splitDetailPane(archived: archived)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    bookListScrollView(isSplitMode: false, snapshot: hubSnapshot)
                }
            }
            .tabForegroundEntrance(for: .aiCompanion)
            .studyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .task(id: sig) {
                if cachedHubSnapshot?.signature != sig {
                    cachedHubSnapshot = hubSnapshot
                }
            }
            .navigationDestination(for: UUID.self) { bookID in
                if let book = readableBooks.first(where: { $0.id == bookID }) {
                    BookAIArchiveDetailView(book: book, palette: palette)
                }
            }
            .onAppear {
                TasteProfileStore.shared.rebuildIfNeeded(modelContext: modelContext)
            }
            .sheet(isPresented: $showMascotPicker) {
                AIMascotPickerSheet(palette: palette)
            }
            .sheet(isPresented: $showAddBookSheet) {
                AICompanionAddBookArchiveSheet(
                    unarchivedBooks: hubSnapshot.unarchived,
                    palette: palette
                ) { book in
                    collector.collect(
                        book: book,
                        throughChapterIndex: book.currentChapterIndex,
                        forceRecollectCurrent: false,
                        modelContext: modelContext
                    )
                }
            }
            .sheet(isPresented: $showWeeklySheet) {
                let stats = weeklyStats
                AICompanionButlerWeeklySheet(
                    weeklyMinutes: stats.minutes,
                    activeDays: stats.activeDays,
                    topBookTitles: stats.topBooks,
                    totalCharacters: visibleCharacters.count,
                    totalClues: visibleClues.count,
                    totalCodex: visibleCodexEntries.count,
                    palette: palette
                )
            }
            .sheet(isPresented: $showAISettings) {
                NavigationStack {
                    AICompanionSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showAISettings = false }
                                    .foregroundStyle(palette.accent)
                            }
                        }
                }
            }
            .sheet(isPresented: $showKnowledgeBrain) {
                GlobalAIKnowledgeBrainSheet(
                    books: readableBooks,
                    characters: visibleCharacters,
                    notes: visibleLocalNotes
                ) { bookID in
                    selectedBookID = bookID
                    navigationPath.append(bookID)
                }
            }
        }
    }

    private var companionHeaderBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("AI 伴读")
                .font(.appTitle(size: 32, weight: .bold, palette: palette))
                .foregroundStyle(palette.inkPrimary)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                Button {
                    showKnowledgeBrain = true
                } label: {
                    ThemeSlotIconView(slot: .companionKnowledgeBrain, size: 15, weight: .semibold, customImageSize: 21)
                        .foregroundStyle(palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全库 AI 知识大脑与语义检索")

                Button {
                    showAddBookSheet = true
                } label: {
                    ThemeSlotIconView(slot: .companionAddBook, size: 16, weight: .semibold, customImageSize: 21)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("为书架书籍新建 AI 档案")

                Button {
                    showMascotPicker = true
                } label: {
                    AIMascotAvatarView(size: 26)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("伴读卡通形象与人物画风设置")

                Button {
                    showAISettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("AI 伴读模型与用量设置")
            }
            .padding(.horizontal, 4)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        }
        .padding(.top, 4)
    }

    private func bookListScrollView(isSplitMode: Bool, snapshot: CachedHubSnapshot) -> some View {
        let archived = snapshot.archived
        let hasUnarchived = !snapshot.unarchived.isEmpty
        let filtered = filteredSummaries(from: archived)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                companionHeaderBar

                AICompanionButlerCarouselCard(
                    shelfTitles: readableBooks.map(\.title),
                    collectedBooksCount: archived.count,
                    totalArchiveItemsCount: snapshot.totalArchiveItems,
                    todayMinutes: snapshot.todayMinutes,
                    dailyEcho: snapshot.dailyEcho,
                    catchupBriefs: snapshot.catchupBriefs,
                    palette: palette,
                    onTapMascot: { showMascotPicker = true },
                    onOpenWeeklyReport: { showWeeklySheet = true },
                    onOpenEchoBook: { bookID in
                        if isSplitMode {
                            selectedBookID = bookID
                        } else {
                            navigationPath.append(bookID)
                        }
                    }
                )

                if archived.count >= 4 {
                    searchBar
                }

                if filtered.isEmpty {
                    emptyStateCard(hasArchived: !archived.isEmpty, hasUnarchived: hasUnarchived)
                } else {
                    HStack {
                        Text("已建档书籍（\(filtered.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        if hasUnarchived {
                            Button {
                                showAddBookSheet = true
                            } label: {
                                Label("添加书籍", systemImage: "plus")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 4)

                    ForEach(filtered) { item in
                        let status = collector.status(for: item.book.id)
                        if isSplitMode {
                            Button {
                                selectedBookID = item.book.id
                            } label: {
                                AICompanionHubBookCard(
                                    book: item.book,
                                    characterCount: item.characterCount,
                                    clueCount: item.clueCount,
                                    codexCount: item.codexCount,
                                    digestCount: item.digestCount,
                                    watermark: item.watermark,
                                    pendingChapterCount: item.pendingChapterCount,
                                    status: status,
                                    isSelected: selectedBookID == item.book.id,
                                    palette: palette,
                                    onQuickCollect: { triggerQuickCollect(for: item) }
                                )
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink(value: item.book.id) {
                                AICompanionHubBookCard(
                                    book: item.book,
                                    characterCount: item.characterCount,
                                    clueCount: item.clueCount,
                                    codexCount: item.codexCount,
                                    digestCount: item.digestCount,
                                    watermark: item.watermark,
                                    pendingChapterCount: item.pendingChapterCount,
                                    status: status,
                                    isSelected: false,
                                    palette: palette,
                                    onQuickCollect: { triggerQuickCollect(for: item) }
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 48)
        }
        .trackDockScrollCollapse()
    }

    @ViewBuilder
    private func splitDetailPane(archived: [BookArchiveSummary]) -> some View {
        let targetID = selectedBookID ?? filteredSummaries(from: archived).first?.book.id
        if let targetID, let book = readableBooks.first(where: { $0.id == targetID }) {
            BookAIArchiveDetailView(book: book, palette: palette)
                .id(book.id)
        } else {
            VStack(spacing: 10) {
                AIMascotAvatarView(size: 72)
                Text("选择一本已建档书籍查看 AI 档案")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            TextField("按书名或作者筛选已建档书籍", text: $searchText)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .studyCard(palette, cornerRadius: 12)
    }

    private func emptyStateCard(hasArchived: Bool, hasUnarchived: Bool) -> some View {
        VStack(spacing: 12) {
            AIMascotAvatarView(size: 68)
            Text(!hasArchived ? "还没有已收集的书籍档案" : "没有匹配的档案书籍")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(!hasArchived
                 ? "这里只展示已经收集过 AI 数据的书籍。在阅读页轻点伴读精灵，或点下方按钮为书架书籍新建档案。"
                 : "换个关键词试试。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
            if !hasArchived && hasUnarchived {
                Button {
                    showAddBookSheet = true
                } label: {
                    Label("选择一本书开始收集", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 38)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 18)
    }

    private func triggerQuickCollect(for item: BookArchiveSummary) {
        if collector.isCollecting(bookID: item.book.id) {
            collector.cancel(bookID: item.book.id)
        } else {
            collector.collect(
                book: item.book,
                throughChapterIndex: item.book.currentChapterIndex,
                forceRecollectCurrent: item.pendingChapterCount == 0,
                modelContext: modelContext
            )
        }
    }
}

private struct AICompanionHubBookCard: View {
    let book: Book
    let characterCount: Int
    let clueCount: Int
    let codexCount: Int
    let digestCount: Int
    let watermark: AICompanionCollectionWatermark?
    let pendingChapterCount: Int
    let status: AICompanionBookCollectionStatus
    let isSelected: Bool
    let palette: AppSkinPalette
    let onQuickCollect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                AICompanionBookMiniCover(book: book, palette: palette, width: 46, height: 64)

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title)
                        .font(.bookSerif(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if let watermark {
                            Text("已收至第 \(watermark.lastCollectedChapterIndex + 1) 章")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        } else {
                            Text("读至第 \(book.currentChapterIndex + 1) 章")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }

                        if pendingChapterCount > 0 {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 5, height: 5)
                                Text("待收 \(pendingChapterCount) 章")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .lineLimit(1)

                    // Single-line compact pills so 3-digit counts (e.g. "人物 178") never wrap onto two lines
                    HStack(spacing: 5) {
                        statPill("人物", count: characterCount)
                        statPill("伏笔", count: clueCount)
                        statPill("设定", count: codexCount)
                        statPill("摘要", count: digestCount)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onQuickCollect) {
                    ZStack {
                        Circle()
                            .fill(palette.accent.opacity(status.isRunning ? 0.16 : 0.10))
                            .frame(width: 38, height: 38)
                        if status.isRunning {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(palette.accent)
                        } else {
                            Image(systemName: pendingChapterCount > 0 ? "arrow.triangle.2.circlepath" : "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(status.isRunning ? "取消收集" : "一键收集本书未收章节")
            }

            if status.isRunning || (status.phase == .failed && !status.message.isEmpty) {
                HStack(spacing: 6) {
                    if status.isRunning {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(palette.accent)
                    }
                    Text(status.message)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
        )
    }

    private func statPill(_ label: String, count: Int) -> some View {
        Text("\(label) \(count)")
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(count > 0 ? palette.inkPrimary : palette.inkMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                palette.inkPrimary.opacity(palette.isDarkAppearance ? 0.08 : 0.05),
                in: Capsule()
            )
            .fixedSize(horizontal: true, vertical: false)
    }
}
