import Foundation
import SwiftData
import Testing
import UIKit
@testable import NovelReader

@Suite("v0.2 Six-Feature Batch Tests")
struct V02BatchFeaturesTests {

    // MARK: - 1. 养肥池 + 智能故障一键换源

    @Test("BookReadingStatus & fatten pool readiness")
    func bookFattenPoolReadiness() {
        let book = Book(title: "大道朝天", author: "猫腻", sourceType: .legadoSource)
        #expect(book.readingStatus == .reading)
        #expect(!book.isFattenGoalReached)
        #expect(book.fattenStatusBadgeText == nil)

        book.readingStatus = .fattening
        book.fattenTargetChapters = 20
        book.unreadUpdateCount = 12
        #expect(!book.isFattenGoalReached)
        #expect(book.fattenStatusBadgeText == "养肥 12/20")

        book.unreadUpdateCount = 20
        #expect(book.isFattenGoalReached)
        #expect(book.fattenStatusBadgeText == "已肥可宰")

        book.readingStatus = .finished
        #expect(!book.isFattenGoalReached)
        #expect(book.fattenStatusBadgeText == nil)
    }

    @Test("SourceSwitchRanker prioritizes exact match, chapter freshness, and fast latency")
    func sourceSwitchRankerScoring() {
        let current = SearchBookResult(
            id: "a",
            title: "诡秘之主",
            author: "爱潜水的乌贼",
            intro: "",
            coverURL: nil,
            bookURL: "https://src-a.test/book/1",
            tocURL: "",
            latestChapter: "第1200章",
            sourceName: "慢源A",
            sourceIdentifier: "https://src-a.test",
            sourceType: .legadoSource
        )
        let fastExact = SearchBookResult(
            id: "b",
            title: "诡秘之主",
            author: "爱潜水的乌贼",
            intro: "",
            coverURL: nil,
            bookURL: "https://src-b.test/book/99",
            tocURL: "",
            latestChapter: "第1432章 完结",
            sourceName: "极速源B",
            sourceIdentifier: "https://src-b.test",
            sourceType: .legadoSource
        )
        let mismatch = SearchBookResult(
            id: "c",
            title: "诡秘同人",
            author: "路人甲",
            intro: "",
            coverURL: nil,
            bookURL: "https://src-c.test/book/5",
            tocURL: "",
            latestChapter: nil,
            sourceName: "杂源C",
            sourceIdentifier: "https://src-c.test",
            sourceType: .legadoSource
        )

        let ranked = SourceSwitchRanker.rank(
            candidates: [(current, 2600), (mismatch, 300), (fastExact, 420)],
            targetTitle: "诡秘之主",
            targetAuthor: "爱潜水的乌贼",
            currentSourceURL: current.sourceIdentifier,
            currentBookURL: current.bookURL,
            prioritizeAlternatives: true
        )

        #expect(ranked.first?.item.sourceIdentifier == fastExact.sourceIdentifier)
        #expect(SourceSwitchRanker.bestAutoRecoveryCandidate(in: ranked)?.item.sourceIdentifier == fastExact.sourceIdentifier)
        #expect(SourceSwitchRanker.extractChapterNumber(from: "第1432章 完结") == 1432)
    }

    // MARK: - 2. 防剧透前文溯源 + 人物时间轴

    @Test("SpoilerFreeRecallService strictly enforces ceilingChapterIndex and never leaks future chapters")
    @MainActor
    func spoilerFreeRecallCeiling() async {
        let book = Book(
            title: "测试长篇",
            author: "作者",
            sourceType: .legadoSource,
            sourceIdentifier: "https://example.com"
        )
        let descriptor = BookDescriptor(book: book)
        let chapters: [SpoilerFreeRecallService.ChapterInput] = [
            .init(position: 0, meta: ChapterMeta(index: 0, title: "第一章 初遇", url: "u0"), cachedContent: "少年在雾里拾起一枚银币，听见了克莱恩的名字。"),
            .init(position: 1, meta: ChapterMeta(index: 1, title: "第二章 伏笔", url: "u1"), cachedContent: "克莱恩再次出现，并留下了一份手记。克莱恩笑了笑。"),
            .init(position: 2, meta: ChapterMeta(index: 2, title: "第三章 剧透章", url: "u2"), cachedContent: "最终揭晓：克莱恩就是愚者本人，这是大结局剧透！")
        ]

        let result = await SpoilerFreeRecallService.search(
            query: "克莱恩",
            ceilingChapterIndex: 1,
            bookDescriptor: descriptor,
            chapters: chapters
        )

        #expect(result.ceilingChapterIndex == 1)
        #expect(result.scannedChapterCount == 2)
        #expect(result.totalMatchedChapters == 2)
        #expect(result.totalOccurrences == 3)
        #expect(result.firstAppearance?.chapterIndex == 0)
        #expect(result.hits.allSatisfy { $0.chapterIndex <= 1 })
        #expect(!result.hits.contains { $0.snippet.contains("大结局剧透") })
    }

    @Test("BookCharacterStore.timeline strictly caps milestones at current chapter")
    @MainActor
    func characterTimelineSpoilerCap() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: BookCharacterEntry.self, configurations: config)
        let context = ModelContext(container)
        let bookID = UUID()

        try BookCharacterStore.merge(
            [.init(name: "韩立", summary: "七玄门外门弟子", aliases: ["韩跑跑"])],
            bookID: bookID,
            bookTitle: "凡人修仙传",
            chapterIndex: 0,
            into: context
        )
        try BookCharacterStore.merge(
            [.init(name: "韩立", summary: "筑基期散修", aliases: ["韩老魔"])],
            bookID: bookID,
            bookTitle: "凡人修仙传",
            chapterIndex: 12,
            into: context
        )
        try BookCharacterStore.merge(
            [.init(name: "韩立", summary: "大乘期飞升灵界", aliases: ["厉飞雨"])],
            bookID: bookID,
            bookTitle: "凡人修仙传",
            chapterIndex: 500,
            into: context
        )

        let projected = BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 15, in: context)
        #expect(projected.count == 1)
        let milestones = BookCharacterStore.timeline(for: projected[0], throughChapterIndex: 15)
        #expect(milestones.map(\.chapterIndex) == [0, 12])
        #expect(!milestones.contains { $0.chapterIndex > 15 })
    }

    // MARK: - 3. 本章剩余 ETA + 护眼专注番茄钟

    @Test("ReadingPaceEstimator adapts EMA speed and ignores idle/skim outliers")
    @MainActor
    func readingPaceEstimatorEMA() {
        let suiteName = "test.pace.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let estimator = ReadingPaceEstimator(defaults: defaults)
        let initial = estimator.charsPerMinute
        #expect(initial == ReadingPaceEstimator.defaultCharsPerMinute)

        let t0 = Date(timeIntervalSince1970: 1_000)
        estimator.resetPageAnchor(charOffset: 0, now: t0)

        // Rapid skim (< 2s) must be ignored
        estimator.recordPageAdvance(toCharOffset: 500, now: t0.addingTimeInterval(0.8))
        #expect(estimator.charsPerMinute == initial)

        // Normal 60s reading 900 chars -> 900 CPM -> EMA moves upward
        estimator.resetPageAnchor(charOffset: 0, now: t0)
        estimator.recordPageAdvance(toCharOffset: 900, now: t0.addingTimeInterval(60))
        #expect(estimator.charsPerMinute > initial)
        #expect(estimator.estimatedRemainingMinutes(remainingCharacters: 1800) >= 2)
        #expect(estimator.estimatedRemainingText(remainingCharacters: 20) == "本章将尽")
    }

    @Test("ReadingFocusTimer start/stop/format transitions")
    @MainActor
    func readingFocusTimerTransitions() {
        let suiteName = "test.focus.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let timer = ReadingFocusTimer(defaults: defaults)
        #expect(!timer.isRunning)
        timer.start(minutes: 25)
        #expect(timer.isRunning)
        #expect(timer.formattedRemaining == "25:00")
        timer.stop()
        #expect(!timer.isRunning)
        #expect(timer.formattedRemaining == nil)
    }

    // MARK: - 4. 后台追更通知 + 锁屏/桌面手帐组件快照

    @Test("BackgroundUpdateNotifier prioritizes ripe fattening books over normal updates")
    @MainActor
    func backgroundUpdateNotificationComposition() {
        let normalOnly = BackgroundUpdateNotifier.composeNotificationContent(updatedBooks: [
            (title: "剑来", addedCount: 2, isFattenReady: false, unreadTotal: 2)
        ])
        #expect(normalOnly?.title == "观页追更提醒")
        #expect(normalOnly?.body.contains("剑来") == true)

        let withRipe = BackgroundUpdateNotifier.composeNotificationContent(updatedBooks: [
            (title: "剑来", addedCount: 1, isFattenReady: false, unreadTotal: 1),
            (title: "赤心巡天", addedCount: 3, isFattenReady: true, unreadTotal: 32)
        ])
        #expect(withRipe?.title == "养肥池已肥可宰")
        #expect(withRipe?.body.contains("赤心巡天") == true)

        let empty = BackgroundUpdateNotifier.composeNotificationContent(updatedBooks: [])
        #expect(empty == nil)
    }

    @Test("WidgetJournalStatsSnapshot computes today minutes, streak, and 28-day grid")
    @MainActor
    func widgetJournalStatsSnapshot() {
        let cal = Calendar.current
        let today = Date()
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let todayKey = fmt.string(from: today)
        let yesterdayKey = fmt.string(from: yesterday)

        let bookID = UUID()
        let s1 = ReadingSession(bookID: bookID, bookTitle: "三体", dayKey: todayKey, durationSeconds: 1800)
        let s2 = ReadingSession(bookID: bookID, bookTitle: "三体", dayKey: yesterdayKey, durationSeconds: 1200)

        let snap = ReadingWidgetSnapshotModifier.buildJournalStatsSnapshot(
            sessions: [s1, s2],
            dailyGoalMinutes: 30,
            now: today
        )

        #expect(snap.todayReadingMinutes == 30)
        #expect(snap.dailyGoalMinutes == 30)
        #expect(snap.streakDays == 2)
        #expect(snap.recent28DayMinutes.count == 28)
        #expect(snap.recent28DayMinutes.last == 30)
        #expect(snap.goalProgress == 1.0)
    }

    // MARK: - 5. 年度阅读报告计算

    @Test("AnnualReportCalculator aggregates year-scoped reading, listening, streak, and top books")
    func annualReportCalculatorAccuracy() {
        let b1 = UUID()
        let b2 = UUID()
        let sessions: [ReadingSessionSnapshot] = [
            .init(bookID: b1, bookTitle: "凡人修仙传", dayKey: "2026-03-01", durationSeconds: 3600, activityKind: .reading),
            .init(bookID: b1, bookTitle: "凡人修仙传", dayKey: "2026-03-02", durationSeconds: 1800, activityKind: .listening),
            .init(bookID: b2, bookTitle: "雪中悍刀行", dayKey: "2026-03-03", durationSeconds: 2400, activityKind: .reading),
            .init(bookID: b2, bookTitle: "雪中悍刀行", dayKey: "2025-12-31", durationSeconds: 9999, activityKind: .reading)
        ]

        let cal = Calendar.current
        let noteDate2026 = cal.date(from: DateComponents(year: 2026, month: 3, day: 2))!
        let noteDate2025 = cal.date(from: DateComponents(year: 2025, month: 12, day: 20))!

        let report = AnnualReportCalculator.compute(
            year: 2026,
            sessions: sessions,
            notes: [(noteDate2026, b1), (noteDate2025, b2)]
        )

        #expect(report.year == 2026)
        #expect(report.totalReadingMinutes == 100)
        #expect(report.totalListeningMinutes == 30)
        #expect(report.totalMinutes == 130)
        #expect(report.activeDays == 3)
        #expect(report.longestStreakDays == 3)
        #expect(report.totalNotesCount == 1)
        #expect(report.distinctBooksCount == 2)
        #expect(report.peakMonth == 3)
        #expect(report.topBooks.first?.title == "凡人修仙传")
    }

    // MARK: - 6. 横屏双栏摊开书页引擎

    @Test("TextPaginator activates dual-column spread in landscape and preserves 100% text with zero loss")
    func landscapeDualColumnSpreadPagination() {
        let baseConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 24,
            verticalInsetTop: 48,
            verticalInsetBottom: 40,
            theme: .paper,
            dualColumnInLandscape: true
        )
        let singleConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 24,
            verticalInsetTop: 48,
            verticalInsetBottom: 40,
            theme: .paper,
            dualColumnInLandscape: false
        )

        let portraitSize = CGSize(width: 390, height: 844)
        let landscapeSize = CGSize(width: 844, height: 390)

        #expect(TextPaginator.columnRects(in: portraitSize, config: baseConfig).count == 1)
        let landscapeCols = TextPaginator.columnRects(in: landscapeSize, config: baseConfig)
        #expect(landscapeCols.count == 2)
        #expect(landscapeCols[0].width == landscapeCols[1].width)
        #expect(landscapeCols[1].minX - landscapeCols[0].maxX >= 36)
        #expect(TextPaginator.columnRects(in: landscapeSize, config: singleConfig).count == 1)

        let body = (1...60).map { "第\($0)段：长安城暮色微垂，书房案头一盏孤灯照亮双栏摊开的书页，字字清朗有序。" }.joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "第一章 双栏摊开测试", content: body, config: baseConfig)

        let dualSlices = TextPaginator.paginate(attributedText: attr, pageSize: landscapeSize, config: baseConfig)
        let singleSlices = TextPaginator.paginate(attributedText: attr, pageSize: landscapeSize, config: singleConfig)

        #expect(!dualSlices.isEmpty)
        #expect(dualSlices.first?.range.location == 0)
        #expect(dualSlices.last.map { NSMaxRange($0.range) } == attr.length)
        // Contiguous with zero gaps or overlaps
        for i in 1..<dualSlices.count {
            #expect(dualSlices[i].range.location == NSMaxRange(dualSlices[i - 1].range))
        }
        let pageText = TextPaginator.pageAttributedSubstring(from: attr, range: dualSlices[0].range)
        let backdrop = UIGraphicsImageRenderer(size: landscapeSize).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: landscapeSize))
        }
        let rendered = ReaderPageRenderCache.renderOpaquePage(
            backdropImage: backdrop,
            attributedText: pageText,
            config: baseConfig,
            size: landscapeSize,
            scale: 2.0,
            safeTop: 0,
            safeBottom: 0,
            highlightedParagraphIndex: nil,
            paragraphHighlights: [:],
            ttsSpokenParagraphIndex: nil
        )
        #expect(rendered.columns.count == 2)
        #expect(rendered.visibleLength == pageText.length)
        #expect(singleSlices.count > 0)
    }
}
