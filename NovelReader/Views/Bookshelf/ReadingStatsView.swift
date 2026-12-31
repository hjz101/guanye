import SwiftData
import SwiftUI

struct ReadingStatsView: View {
    var isRootTab: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \ReadingSession.recordedAt, order: .reverse)
    private var sessions: [ReadingSession]
    @Query private var books: [Book]
    @Query(sort: \LocalReaderNote.createdAt, order: .reverse)
    private var notes: [LocalReaderNote]

    private struct CachedJournalMetrics {
        let signature: String
        let snapshots: [ReadingSessionSnapshot]
        let todayMins: Int
        let totalMins: Int
        let streak: Int
        let weekPoints: [DailyReadingPoint]
        let maxDayMins: Int
        let rankings: [BookReadingRank]
        let todayGoalMinutes: Int
        let goalSummary: ReadingGoalSummary
        let widgetSnapshot: JournalStatsSnapshot
        let recentBooks: [Book]
    }

    @State private var showMonthlyReport = false
    @State private var showAnnualReport = false
    @State private var showBooklistPoster = false
    @State private var showDailyQuoteReview = false
    @State private var showNotesHub = false
    @State private var showVocabularyBook = false
    @State private var showSealWall = false
    @State private var showWidgetGallery = false
    @State private var isEditingBoard = false
    @State private var editingCustomWidget: JournalWidgetDefinition?
    @State private var editingCustomTargetEntryID: String?
    @State private var editingBuiltInEntry: JournalBoardEntry?
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var cachedMetrics: CachedJournalMetrics?
    @State private var currentDayKey = ReadingStatsCalculator.dayKey(for: .now)
    @State private var widgetStore = JournalWidgetStore.shared
    @State private var privateShelf = PrivateBookshelfStore.shared
    private let goals = ReadingGoalStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme, forTabKey: isRootTab ? "journal" : nil)
    }

    private enum BoardRow: Identifiable {
        case full(JournalBoardEntry)
        case pair(JournalBoardEntry, JournalBoardEntry?)

        var id: String {
            switch self {
            case .full(let e): return "full-\(e.id)"
            case .pair(let a, let b): return "pair-\(a.id)-\(b?.id ?? "empty")"
            }
        }
    }

    private var boardRows: [BoardRow] {
        let entries = widgetStore.boardEntries
        var rows: [BoardRow] = []
        var idx = 0
        while idx < entries.count {
            let current = entries[idx]
            if current.size.isHalfWidth {
                if idx + 1 < entries.count, entries[idx + 1].size.isHalfWidth {
                    rows.append(.pair(current, entries[idx + 1]))
                    idx += 2
                } else {
                    rows.append(.pair(current, nil))
                    idx += 1
                }
            } else {
                rows.append(.full(current))
                idx += 1
            }
        }
        return rows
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

    private var visibleBooks: [Book] {
        _ = privateShelf.privateBookIDs
        return books.filter { !privateShelf.isPrivate($0.id) }
    }

    private var shelfBooks: [Book] {
        visibleBooks.filter(\.isInBookshelf)
    }

    private var visibleNotes: [LocalReaderNote] {
        _ = privateShelf.privateBookIDs
        return notes.filter { !privateShelf.isPrivate($0.bookID) }
    }

    private var visibleSessions: [ReadingSession] {
        let hiddenTitles = privateBookTitles
        return sessions.filter { session in
            !privateShelf.isPrivate(session.bookID)
                && (session.bookTitle.isEmpty || !hiddenTitles.contains(session.bookTitle))
        }
    }

    private var metricsSignature: String {
        let todayGoal = goals.goal(on: currentDayKey)
        let todayGoalSig = "\(todayGoal?.readingSeconds ?? -1):\(todayGoal?.listeningSeconds ?? -1)"
        let vSessions = visibleSessions
        let vNotes = visibleNotes
        let s0 = vSessions.first
        let n0 = vNotes.first
        let shelf = shelfBooks
        let latestBook = shelf.max(by: { $0.lastReadAt < $1.lastReadAt })
        let privateSig = privateShelf.privateBookIDs.map(\.uuidString).sorted().joined(separator: ",")
        return "\(currentDayKey)|\(vSessions.count)|\(s0?.recordedAt.timeIntervalSince1970 ?? 0)|\(s0?.durationSeconds ?? 0)|\(shelf.count)|\(latestBook?.id.uuidString ?? "")|\(latestBook?.lastReadAt.timeIntervalSince1970 ?? 0)|\(vNotes.count)|\(n0?.createdAt.timeIntervalSince1970 ?? 0)|\(todayGoalSig)|priv:\(privateSig)"
    }

    private func computeMetrics(signature: String) -> CachedJournalMetrics {
        let hiddenTitles = privateBookTitles
        let snapshots = visibleSessions
            .map { $0.snapshot }
            .filter { snap in
                snap.bookID.map { privateShelf.isPrivate($0) } != true
                    && (snap.bookTitle.isEmpty || !hiddenTitles.contains(snap.bookTitle))
            }
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        let todayMins = ReadingStatsCalculator.todayMinutes(sessions: snapshots)
        let totalMins = ReadingStatsCalculator.totalMinutes(sessions: snapshots)
        let streak = ReadingStatsCalculator.streakDays(sessions: snapshots)
        let longestStreak = ReadingStatsCalculator.longestStreakDays(sessions: snapshots)
        let weekPoints = ReadingStatsCalculator.last7Days(sessions: snapshots)
        let maxDayMins = max(1, weekPoints.map(\.minutes).max() ?? 1)
        let rankings = ReadingStatsCalculator.topBooks(sessions: snapshots)
        let todayGoal = goals.goal(on: todayKey)
        let todayGoalDay = ReadingGoalCalculator.day(todayKey, sessions: snapshots, goal: todayGoal, today: todayKey)
        let goalSummary = ReadingGoalCalculator.summary(for: todayGoalDay, goal: todayGoal)
        let todayGoalMinutes = goalSummary.readingGoalMinutes + goalSummary.listeningGoalMinutes
        let recent = shelfBooks.sorted { $0.lastReadAt > $1.lastReadAt }
        let widgetSnapshot = buildWidgetSnapshot(
            snapshots: snapshots,
            todayMins: todayMins,
            goalMins: todayGoalMinutes,
            totalMins: totalMins,
            streak: streak,
            longestStreak: longestStreak,
            weekPoints: weekPoints,
            recentBooks: recent
        )
        return CachedJournalMetrics(
            signature: signature,
            snapshots: snapshots,
            todayMins: todayMins,
            totalMins: totalMins,
            streak: streak,
            weekPoints: weekPoints,
            maxDayMins: maxDayMins,
            rankings: rankings,
            todayGoalMinutes: todayGoalMinutes,
            goalSummary: goalSummary,
            widgetSnapshot: widgetSnapshot,
            recentBooks: recent
        )
    }

    var body: some View {
        let sig = metricsSignature
        let metrics = (cachedMetrics?.signature == sig ? cachedMetrics : nil) ?? computeMetrics(signature: sig)
        let snapshots = metrics.snapshots
        let todayMins = metrics.todayMins
        let totalMins = metrics.totalMins
        let streak = metrics.streak
        let weekPoints = metrics.weekPoints
        let maxDayMins = metrics.maxDayMins
        let rankings = metrics.rankings
        let todayGoalMinutes = metrics.todayGoalMinutes
        let goalSummary = metrics.goalSummary
        let widgetSnapshot = metrics.widgetSnapshot
        let recentBooks = metrics.recentBooks
        let calendarDiaryOn = widgetStore.isBuiltInOnBoard(.calendarDiary)

        // iOS 1 MB stack guard: separates inner ZStack from outer sheet/toolbar modifier chain.
        AnyView(ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if isRootTab {
                        ReadingStatsRootHeaderBar(
                            isEditingBoard: $isEditingBoard,
                            calendarDiaryOn: calendarDiaryOn,
                            palette: palette,
                            onAddWidget: { showWidgetGallery = true },
                            onToggleCalendarDiary: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    widgetStore.toggleBuiltIn(.calendarDiary)
                                }
                            },
                            onOpenNotesHub: { showNotesHub = true },
                            onOpenVocabulary: { showVocabularyBook = true },
                            onOpenSealWall: { showSealWall = true },
                            onOpenDailyQuote: { showDailyQuoteReview = true },
                            onOpenBooklistPoster: { showBooklistPoster = true },
                            onOpenAnnualReport: { showAnnualReport = true },
                            onOpenMonthlyReport: { showMonthlyReport = true }
                        )
                    }

                    if isEditingBoard {
                        ReadingStatsEditModeHintBar(palette: palette) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                widgetStore.resetBoardToDefault()
                            }
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if boardRows.isEmpty {
                        ReadingStatsEmptyBoardCard(palette: palette) {
                            showWidgetGallery = true
                        }
                    } else {
                        ForEach(boardRows) { row in
                            switch row {
                            case .full(let entry):
                                boardEntryContainer(
                                    entry: entry,
                                    snapshots: snapshots,
                                    widgetSnapshot: widgetSnapshot,
                                    todayMins: todayMins,
                                    goalMins: todayGoalMinutes,
                                    goalSummary: goalSummary,
                                    totalMins: totalMins,
                                    streak: streak,
                                    weekPoints: weekPoints,
                                    maxDayMins: maxDayMins,
                                    rankings: rankings
                                )
                            case .pair(let left, let right):
                                HStack(alignment: .top, spacing: 12) {
                                    boardEntryContainer(
                                        entry: left,
                                        snapshots: snapshots,
                                        widgetSnapshot: widgetSnapshot,
                                        todayMins: todayMins,
                                        goalMins: todayGoalMinutes,
                                        goalSummary: goalSummary,
                                        totalMins: totalMins,
                                        streak: streak,
                                        weekPoints: weekPoints,
                                        maxDayMins: maxDayMins,
                                        rankings: rankings
                                    )
                                    if let right {
                                        boardEntryContainer(
                                            entry: right,
                                            snapshots: snapshots,
                                            widgetSnapshot: widgetSnapshot,
                                            todayMins: todayMins,
                                            goalMins: todayGoalMinutes,
                                            goalSummary: goalSummary,
                                            totalMins: totalMins,
                                            streak: streak,
                                            weekPoints: weekPoints,
                                            maxDayMins: maxDayMins,
                                            rankings: rankings
                                        )
                                    } else {
                                        Color.clear
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, isRootTab ? 104 : 32)
                .adaptiveCenteredContent(maxWidth: 920)
            }
            .trackDockScrollCollapse()
            .tabForegroundEntrance(for: .journal, enabled: isRootTab)
        })
        .navigationTitle("阅读手帐")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRootTab ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !isRootTab {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showWidgetGallery = true
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .accessibilityLabel("添加小组件")

                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                            isEditingBoard.toggle()
                        }
                    } label: {
                        Text(isEditingBoard ? "完成" : "编辑")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.accent)
                    }
                }
            }
        }
        .hidesMainDock(when: !isRootTab)
        .sheet(isPresented: $showWidgetGallery) {
            JournalWidgetGallerySheet(
                widgetStore: widgetStore,
                snapshot: widgetSnapshot,
                recentBooks: recentBooks,
                palette: palette
            )
        }
        .sheet(item: $editingCustomWidget, onDismiss: { editingCustomTargetEntryID = nil }) { widget in
            JournalWidgetEditorSheet(
                initialWidget: widget,
                widgetStore: widgetStore,
                snapshot: widgetSnapshot,
                recentBooks: recentBooks,
                palette: palette
            ) { saved in
                if let targetEntryID = editingCustomTargetEntryID {
                    widgetStore.rebindCustomWidget(entryID: targetEntryID, widgetID: saved.id)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            currentDayKey = ReadingStatsCalculator.dayKey(for: .now)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                currentDayKey = ReadingStatsCalculator.dayKey(for: .now)
            }
        }
        .task(id: sig) {
            if cachedMetrics?.signature != sig {
                cachedMetrics = metrics
            }
        }
        .sheet(item: $editingBuiltInEntry) { entry in
            JournalBuiltInConfigSheet(
                entry: entry,
                widgetStore: widgetStore,
                palette: palette
            )
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let url = exportURL {
                ShareActivitySheet(activityItems: [url]) {
                    exportURL = nil
                }
            }
        }
        .sheet(isPresented: $showMonthlyReport) {
            MonthlyReportSheet(
                sessions: snapshots,
                books: visibleBooks,
                notes: visibleNotes
            )
        }
        .sheet(isPresented: $showAnnualReport) {
            AnnualReportSheet(
                sessions: snapshots,
                notes: visibleNotes.map { ($0.createdAt, $0.bookID) }
            )
        }
        .sheet(isPresented: $showBooklistPoster) {
            BooklistPosterSheet(books: recentBooks)
        }
        .sheet(isPresented: $showDailyQuoteReview) {
            DailyQuoteReviewSheet(notes: visibleNotes)
        }
        .sheet(isPresented: $showNotesHub) {
            NavigationStack {
                ReadingNotesLibraryView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showNotesHub = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showVocabularyBook) {
            VocabularySheet(initialText: "", contextSentence: "", bookTitle: "")
        }
        .sheet(isPresented: $showSealWall) {
            StudySealWallView(sessions: snapshots, books: visibleBooks, notesCount: visibleNotes.count)
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("知道了", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    // MARK: - Unified Board Entry Wrapper (Long-Press Context Menu + iOS Edit Mode Chrome)

    @ViewBuilder
    private func boardEntryContainer(
        entry: JournalBoardEntry,
        snapshots: [ReadingSessionSnapshot],
        widgetSnapshot: JournalStatsSnapshot,
        todayMins: Int,
        goalMins: Int,
        goalSummary: ReadingGoalSummary,
        totalMins: Int,
        streak: Int,
        weekPoints: [DailyReadingPoint],
        maxDayMins: Int,
        rankings: [BookReadingRank]
    ) -> some View {
        let supportedSizes = widgetStore.supportedSizes(for: entry)
        let customDef = entry.customWidgetID.flatMap { widgetStore.widget(for: $0) }
        let entryIndex = widgetStore.boardEntries.firstIndex(where: { $0.id == entry.id }) ?? 0
        let canMoveUp = entryIndex > 0
        let canMoveDown = entryIndex + 1 < widgetStore.boardEntries.count

        entryBodyView(
            entry: entry,
            customDef: customDef,
            snapshots: snapshots,
            widgetSnapshot: widgetSnapshot,
            todayMins: todayMins,
            goalMins: goalMins,
            goalSummary: goalSummary,
            totalMins: totalMins,
            streak: streak,
            weekPoints: weekPoints,
            maxDayMins: maxDayMins,
            rankings: rankings
        )
        .frame(maxWidth: .infinity)
        .allowsHitTesting(!isEditingBoard)
        .overlay {
            if isEditingBoard {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if isEditingBoard {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        widgetStore.removeEntry(id: entry.id)
                    }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 22))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(palette.primaryButtonFg, palette.destructiveInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: -10, y: -10)
                .accessibilityLabel("移出小组件")
            }
        }
        .overlay(alignment: .topTrailing) {
            if isEditingBoard {
                HStack(spacing: 0) {
                    if supportedSizes.count > 1 {
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                widgetStore.cycleSize(entryID: entry.id)
                            }
                        } label: {
                            Text(entry.size.shortGridLabel)
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 28)
                                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换小组件尺寸")
                    }

                    Button {
                        openConfig(for: entry, customDef: customDef)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 28, height: 28)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("编辑小组件内容")

                    if canMoveUp {
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                widgetStore.moveEntryUp(id: entry.id)
                            }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 28, height: 28)
                                .liquidGlassSurface(palette, in: Circle(), interactive: true)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("上移小组件")
                    }

                    if canMoveDown {
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                widgetStore.moveEntryDown(id: entry.id)
                            }
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 28, height: 28)
                                .liquidGlassSurface(palette, in: Circle(), interactive: true)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("下移小组件")
                    }
                }
                .padding(2)
            }
        }
        .contextMenu {
            if supportedSizes.count > 1 {
                Menu {
                    ForEach(supportedSizes) { sz in
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                widgetStore.setSize(entryID: entry.id, size: sz)
                            }
                        } label: {
                            HStack {
                                Text(sz.badgeLabel)
                                if entry.size == sz { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Label("调节尺寸（当前 \(entry.size.displayName)）", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }

            Button {
                openConfig(for: entry, customDef: customDef)
            } label: {
                Label("编辑小组件内容", systemImage: "slider.horizontal.3")
            }

            if canMoveUp {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                        widgetStore.moveEntryUp(id: entry.id)
                    }
                } label: {
                    Label("上移一位", systemImage: "arrow.up")
                }
            }

            if canMoveDown {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                        widgetStore.moveEntryDown(id: entry.id)
                    }
                } label: {
                    Label("下移一位", systemImage: "arrow.down")
                }
            }

            if let customDef {
                Button {
                    do {
                        exportURL = try widgetStore.exportWidgetFile(customDef)
                    } catch {
                        exportError = error.localizedDescription
                    }
                } label: {
                    Label("导出分享 (.guanyewidget.json)", systemImage: "square.and.arrow.up")
                }
            }

            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                    isEditingBoard = true
                }
            } label: {
                Label("编辑手帐布局", systemImage: "square.grid.2x2")
            }

            Divider()

            Button(role: .destructive) {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                    widgetStore.removeEntry(id: entry.id)
                }
            } label: {
                Label("移出手帐", systemImage: "trash")
            }
        }
    }

    private func openConfig(for entry: JournalBoardEntry, customDef: JournalWidgetDefinition?) {
        if let customDef {
            editingCustomTargetEntryID = entry.id
            editingCustomWidget = customDef.isBuiltInTemplate
                ? widgetStore.makeEditableCopy(of: customDef)
                : customDef
        } else {
            editingBuiltInEntry = entry
        }
    }

    // MARK: - Entry Body Dispatch (Built-In + Custom/Third-Party)

    @ViewBuilder
    private func entryBodyView(
        entry: JournalBoardEntry,
        customDef: JournalWidgetDefinition?,
        snapshots: [ReadingSessionSnapshot],
        widgetSnapshot: JournalStatsSnapshot,
        todayMins: Int,
        goalMins: Int,
        goalSummary: ReadingGoalSummary,
        totalMins: Int,
        streak: Int,
        weekPoints: [DailyReadingPoint],
        maxDayMins: Int,
        rankings: [BookReadingRank]
    ) -> some View {
        if let customDef {
            JournalWidgetCardView(
                definition: customDef,
                size: entry.size,
                snapshot: widgetSnapshot,
                recentBooks: cachedMetrics?.recentBooks ?? shelfBooks,
                palette: palette,
                customTitleOverride: entry.customTitle
            )
        } else if let module = entry.builtinModule {
            ReadingStatsBuiltInModuleView(
                module: module,
                size: entry.size,
                customTitle: entry.customTitle,
                snapshots: snapshots,
                books: visibleBooks,
                notes: visibleNotes,
                todayMins: todayMins,
                goalMins: goalMins,
                goalSummary: goalSummary,
                totalMins: totalMins,
                streak: streak,
                weekPoints: weekPoints,
                maxDayMins: maxDayMins,
                rankings: rankings,
                goals: goals,
                palette: palette,
                onOpenMonthlyReport: { showMonthlyReport = true }
            )
        }
    }

    // MARK: - Live Snapshot Builder for Custom & Third-Party Widgets

    private func buildWidgetSnapshot(
        snapshots: [ReadingSessionSnapshot],
        todayMins: Int,
        goalMins: Int,
        totalMins: Int,
        streak: Int,
        longestStreak: Int,
        weekPoints: [DailyReadingPoint],
        recentBooks: [Book]
    ) -> JournalStatsSnapshot {
        let shelf = shelfBooks
        let vNotes = visibleNotes
        let calDays = ReadingStatsCalculator.calendarHeatmap(sessions: snapshots, weeks: 4)
        let media = ReadingStatsCalculator.mediaBreakdown(sessions: snapshots, books: shelf)
        let topMedia = media.first
        let latestNoteText = vNotes.first.map { $0.paragraphExcerpt.isEmpty ? $0.content : $0.paragraphExcerpt } ?? ""
        let cal = Calendar.current
        let now = Date()
        let month = cal.component(.month, from: now)
        let day = cal.component(.day, from: now)
        let year = cal.component(.year, from: now)

        return JournalStatsSnapshot(
            todayMinutes: todayMins,
            goalMinutes: goalMins,
            streakDays: streak,
            longestStreakDays: longestStreak,
            totalMinutes: totalMins,
            weekDays: weekPoints.map(\.minutes),
            heatmapLevels: calDays.map(\.level),
            booksCount: shelf.count,
            notesCount: vNotes.count,
            recentBookTitle: recentBooks.first?.title ?? "",
            latestQuote: latestNoteText,
            topMediaLabel: topMedia?.category.label ?? "小说",
            topMediaPercent: Int(((topMedia?.share ?? 0) * 100).rounded()),
            todayDateText: "\(month)月\(day)日",
            monthLabel: "\(year).\(String(format: "%02d", month))"
        )
    }
}

/// Separate typed View boundary for built-in journal modules so `ReadingStatsView.Body`
/// avoids inlining the 12-way switch three times while keeping full static SwiftUI diffing (no `AnyView`).
private struct ReadingStatsRootHeaderBar: View {
    @Binding var isEditingBoard: Bool
    let calendarDiaryOn: Bool
    let palette: AppSkinPalette
    let onAddWidget: () -> Void
    let onToggleCalendarDiary: () -> Void
    let onOpenNotesHub: () -> Void
    let onOpenVocabulary: () -> Void
    let onOpenSealWall: () -> Void
    let onOpenDailyQuote: () -> Void
    let onOpenBooklistPoster: () -> Void
    let onOpenAnnualReport: () -> Void
    let onOpenMonthlyReport: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(isEditingBoard ? "编辑手帐" : "阅读手帐")
                .font(.appTitle(size: 30, weight: .bold, palette: palette))
                .foregroundStyle(palette.inkPrimary)

            Spacer()

            Button(action: onAddWidget) {
                ThemeSlotIconView(slot: .journalAddWidget, size: 15, weight: .semibold)
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加或导入小组件")

            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    isEditingBoard.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    if isEditingBoard {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                    } else {
                        ThemeSlotIconView(slot: .journalEditLayout, size: 12, weight: .semibold)
                    }
                    Text(isEditingBoard ? "完成" : "编辑")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(isEditingBoard ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background {
                    if isEditingBoard {
                        Capsule().fill(palette.primaryButtonBg)
                    }
                }
                .liquidGlassSurface(
                    palette,
                    in: Capsule(),
                    interactive: true,
                    tintOverride: isEditingBoard ? palette.primaryButtonBg.opacity(0.24) : nil
                )
            }
            .buttonStyle(.plain)

            if !isEditingBoard {
                Menu {
                    Button(action: onOpenNotesHub) {
                        Label("书摘与批注中心", systemImage: "highlighter")
                    }
                    Button(action: onOpenVocabulary) {
                        Label("外文生词本", systemImage: "character.book.closed")
                    }
                    Button(action: onOpenSealWall) {
                        Label("书房篆刻成就印章", systemImage: "seal.fill")
                    }
                    Button(action: onOpenDailyQuote) {
                        Label("每日一签 · 书摘复习", systemImage: "quote.opening")
                    }
                    Divider()
                    Button(action: onOpenBooklistPoster) {
                        Label("生成书单海报", systemImage: "rectangle.grid.3x2")
                    }
                    Button(action: onOpenAnnualReport) {
                        Label("年度阅读报告", systemImage: "calendar.badge.clock")
                    }
                    Button(action: onOpenMonthlyReport) {
                        Label("本月阅读报告", systemImage: "doc.richtext")
                    }
                } label: {
                    ThemeSlotIconView(slot: .journalTools, size: 14, weight: .semibold)
                        .foregroundStyle(palette.accent)
                        .frame(width: 36, height: 36)
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .accessibilityLabel("书单海报与年度报告")

                Button(action: onToggleCalendarDiary) {
                    ThemeSlotIconView(
                        slot: .journalCalendar,
                        size: 14,
                        weight: .semibold,
                        fallbackSymbol: calendarDiaryOn ? "calendar.badge.checkmark" : "calendar"
                    )
                    .foregroundStyle(calendarDiaryOn ? palette.accent : palette.inkSecondary)
                    .frame(width: 36, height: 36)
                    .liquidGlassSurface(
                        palette,
                        in: Circle(),
                        interactive: true,
                        tintOverride: calendarDiaryOn ? palette.accent.opacity(0.14) : nil
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendarDiaryOn ? "隐藏手账日历" : "显示手账日历")
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 4)
    }
}

private struct ReadingStatsEditModeHintBar: View {
    let palette: AppSkinPalette
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.tap")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text("点卡片右上角切换 小/中/大 尺寸、排序或编辑，点 + 添加第三方小组件")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("重置", action: onReset)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct ReadingStatsEmptyBoardCard: View {
    let palette: AppSkinPalette
    let onOpenGallery: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 34))
                .foregroundStyle(palette.inkMuted)
            Text("手帐面板还没有小组件")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Button(action: onOpenGallery) {
                Label("打开小组件库 / 导入第三方", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 42)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .liquidGlassSurface(
                        palette,
                        in: Capsule(),
                        interactive: true,
                        tintOverride: palette.primaryButtonBg.opacity(0.24)
                    )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .studyCard(palette, cornerRadius: 22)
    }
}

private struct ReadingStatsBuiltInModuleView: View {
    let module: ReadingJournalModule
    let size: JournalWidgetSize
    let customTitle: String?
    let snapshots: [ReadingSessionSnapshot]
    let books: [Book]
    let notes: [LocalReaderNote]
    let todayMins: Int
    let goalMins: Int
    let goalSummary: ReadingGoalSummary
    let totalMins: Int
    let streak: Int
    let weekPoints: [DailyReadingPoint]
    let maxDayMins: Int
    let rankings: [BookReadingRank]
    let goals: ReadingGoalStore
    let palette: AppSkinPalette
    let onOpenMonthlyReport: () -> Void

    var body: some View {
        let isCompact = (size == .small)
        switch module {
        case .kpiSummary:
            if size == .small {
                compactHeroSmallCard(title: customTitle ?? "今日阅读")
            } else {
                ReadingJournalHeroRingCard(
                    todayMinutes: todayMins,
                    goalMinutes: goalMins,
                    goalSummary: goalSummary,
                    streakDays: streak,
                    totalMinutes: totalMins,
                    palette: palette,
                    onOpenMonthlyReport: onOpenMonthlyReport
                )
            }
        case .calendarDiary:
            ReadingJournalCalendarDiaryCard(
                sessions: snapshots,
                books: books,
                notes: notes,
                palette: palette
            )
        case .unifiedHeatmap:
            ReadingUnifiedHeatmapCard(
                sessions: snapshots,
                weekPoints: weekPoints,
                palette: palette
            )
        case .mediaBreakdown:
            ReadingMediaCompactTile(
                sessions: snapshots,
                books: books,
                isCompact: isCompact,
                palette: palette
            )
        case .recentBooks:
            ReadingRecentBooksBentoTile(
                books: books,
                isCompact: isCompact,
                palette: palette
            )
        case .quoteHighlight:
            if size == .small {
                compactQuoteSmallCard(title: customTitle ?? "书房金句")
            } else {
                ReadingQuoteHighlightCard(
                    notes: notes,
                    palette: palette
                )
            }
        case .bookLeaderboard:
            bookLeaderboardCard(title: customTitle ?? "阅读时长榜", limit: size == .medium ? 4 : 8)
        case .monthlyReport:
            Button(action: onOpenMonthlyReport) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text(customTitle ?? "生成书房月报长图")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 18)
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.98))
        case .calendarHeatmap:
            ReadingCalendarHeatmapCard(sessions: snapshots, palette: palette)
        case .timeSlotHeatmap:
            ReadingTimeSlotHeatmapCard(sessions: snapshots, palette: palette)
        case .weeklyStreakBands:
            ReadingWeeklyBandsCard(sessions: snapshots, palette: palette)
        case .sevenDayChart:
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(customTitle ?? "近七日阅读趋势")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text("藏书 \(books.count) 册")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(weekPoints) { point in
                        VStack(spacing: 6) {
                            Text(point.minutes > 0 ? "\(point.minutes)" : "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.inkMuted)
                                .frame(height: 14)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(point.shortLabel == "今" ? palette.accent : palette.primaryButtonBg.opacity(0.65))
                                .frame(height: max(6, CGFloat(point.minutes) / CGFloat(maxDayMins) * (size == .medium ? 78 : 110)))
                            Text(point.shortLabel)
                                .font(.caption2.weight(point.shortLabel == "今" ? .bold : .regular))
                                .foregroundStyle(point.shortLabel == "今" ? palette.accent : palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: size == .medium ? 116 : 150, alignment: .bottom)
            }
            .padding(16)
            .studyCard(palette, cornerRadius: 22)
        case .goalsJournal:
            ReadingGoalsJournal(sessions: snapshots, store: goals, palette: palette)
        }
    }

    private func compactHeroSmallCard(title: String) -> some View {
        let ratio = goalSummary.hasConfiguredGoal ? goalSummary.progressFraction : (todayMins > 0 ? 1.0 : 0.0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("连读 \(streak)天")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(palette.accent)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(palette.accent.opacity(0.16), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: ratio)
                        .stroke(palette.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(goalSummary.hasConfiguredGoal ? "\(Int((ratio * 100).rounded()))%" : "\(todayMins)m")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(todayMins)")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Text(goalSummary.compactGoalCaption)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .frame(height: JournalWidgetSize.small.preferredHeight)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func compactQuoteSmallCard(title: String) -> some View {
        let quoteText = notes.first.map { $0.paragraphExcerpt.isEmpty ? $0.content : $0.paragraphExcerpt }
            ?? "翻开书页，记下今天的心动一行。"
        return NavigationLink {
            ReadingNotesLibraryView()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "quote.opening")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                }
                Text(quoteText)
                    .font(.bookSerif(size: 13, weight: .regular))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("\(notes.count) 条书房摘录")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .frame(height: JournalWidgetSize.small.preferredHeight)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func bookLeaderboardCard(title: String, limit: Int) -> some View {
        let booksByTitle = Dictionary(grouping: books, by: \.title).compactMapValues(\.first)
        return VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            if rankings.isEmpty {
                Text("开始阅读任意一本书后，这里会自动展示你的书籍时长排行。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.vertical, 8)
            } else {
                let topMax = max(1, rankings.first?.minutes ?? 1)
                ForEach(Array(rankings.prefix(limit).enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 10) {
                        if let book = booksByTitle[item.bookTitle] {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 4)
                                .frame(width: 28, height: 38)
                        } else {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(palette.cardElevated)
                                .frame(width: 28, height: 38)
                                .overlay(
                                    Text("\(idx + 1)")
                                        .font(.caption2.bold().monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                )
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.bookTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.minutes >= 60 ? String(format: "%.1f 小时", Double(item.minutes) / 60.0) : "\(item.minutes) 分钟")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.inkPrimary.opacity(0.08))
                                    Capsule()
                                        .fill(idx == 0 ? palette.accent : palette.accent.opacity(0.55))
                                        .frame(width: max(8, geo.size.width * CGFloat(item.minutes) / CGFloat(topMax)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
    }
}
