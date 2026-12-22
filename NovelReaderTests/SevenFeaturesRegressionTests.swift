import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class SevenFeaturesRegressionTests: XCTestCase {

    // MARK: - 1. 3+1 / 4+1 Bottom Dock & Scroll Collapse

    func testTabDockStructureToggleAndScrollCollapse() throws {
        let suite = "test.dock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ReaderSettingsStore(defaults: defaults)
        XCTAssertTrue(store.tabBarFourPlusOneEnabled)
        XCTAssertEqual(MainTabView.RootTab.primaryTabs(fourPlusOne: false), [.bookshelf, .discover, .journal, .settings])
        XCTAssertEqual(MainTabView.RootTab.primaryTabs(fourPlusOne: true), [.bookshelf, .discover, .journal, .settings])

        store.tabBarFourPlusOneEnabled = true
        let reloaded = ReaderSettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.tabBarFourPlusOneEnabled)

        let dock = DockVisibilityStore()
        XCTAssertFalse(dock.isDockCollapsed)
        dock.handleScrollOffset(80)
        XCTAssertTrue(dock.isDockCollapsed)
        dock.handleScrollOffset(40)
        XCTAssertFalse(dock.isDockCollapsed)
    }

    // MARK: - 4. Search Media Category Routing

    func testSearchMediaFilterRoutesSourcesAndResults() {
        let novelSrc = LegadoBookSource(bookSourceUrl: "https://n.test", bookSourceName: "玄幻站", bookSourceType: 0)
        let audioSrc = LegadoBookSource(bookSourceUrl: "https://a.test", bookSourceName: "有声坊", bookSourceType: 1)
        let mangaSrc = LegadoBookSource(bookSourceUrl: "https://m.test", bookSourceName: "漫画屋", bookSourceType: 2)
        let videoSrc = LegadoBookSource(bookSourceUrl: "https://v.test", bookSourceName: "短剧社", bookSourceType: 3)
        let hintedDrama = LegadoBookSource(bookSourceUrl: "https://d.test", bookSourceName: "热播短剧频道", bookSourceType: 0)

        XCTAssertTrue(SourceSearchMediaFilter.matches(novelSrc, category: .novel))
        XCTAssertFalse(SourceSearchMediaFilter.matches(novelSrc, category: .manga))
        XCTAssertTrue(SourceSearchMediaFilter.matches(audioSrc, category: .audio))
        XCTAssertTrue(SourceSearchMediaFilter.matches(mangaSrc, category: .manga))
        XCTAssertTrue(SourceSearchMediaFilter.matches(videoSrc, category: .video))
        XCTAssertTrue(SourceSearchMediaFilter.matches(hintedDrama, category: .video))

        let videoResult = SearchBookResult(
            id: "v1", title: "逆袭", author: "编剧", intro: "", coverURL: nil,
            bookURL: "u", tocURL: "u", latestChapter: nil,
            sourceName: "短剧社", sourceIdentifier: "https://v.test", sourceType: .legadoVideo
        )
        XCTAssertTrue(SourceSearchMediaFilter.matches(videoResult, category: nil))
        XCTAssertTrue(SourceSearchMediaFilter.matches(videoResult, category: .video))
        XCTAssertFalse(SourceSearchMediaFilter.matches(videoResult, category: .novel))

        // Multi-mode aggregate source with cached explore mode selector matches all its media tabs
        let aggregateWithKinds = LegadoBookSource(
            bookSourceUrl: "https://agg-kinds.test",
            bookSourceName: "云端聚合",
            bookSourceType: 0
        )
        let modeKinds = [
            LegadoExploreKind(
                id: "mode",
                title: "模式",
                url: "",
                isHeader: false,
                kindType: "select",
                options: ["小说", "漫画", "短剧", "听书"],
                selectedValue: "小说",
                action: "source.setVariable(JSON.stringify({find_tab: result}))"
            )
        ]
        XCTAssertTrue(SourceSearchMediaFilter.isMultiMediaAggregate(aggregateWithKinds, cachedKinds: modeKinds))
        XCTAssertTrue(SourceSearchMediaFilter.matches(aggregateWithKinds, category: .novel, cachedKinds: modeKinds))
        XCTAssertTrue(SourceSearchMediaFilter.matches(aggregateWithKinds, category: .manga, cachedKinds: modeKinds))
        XCTAssertTrue(SourceSearchMediaFilter.matches(aggregateWithKinds, category: .video, cachedKinds: modeKinds))
        XCTAssertTrue(SourceSearchMediaFilter.matches(aggregateWithKinds, category: .audio, cachedKinds: modeKinds))

        // Cold-start multi-mode aggregate source declaring explicit manga/video/audio mode rules matches them
        let coldMultiAggregate = LegadoBookSource(
            bookSourceUrl: "https://agg-cold.test",
            bookSourceName: "UXX聚合",
            bookSourceType: 0,
            searchUrl: "@js: source.getVariable() + '/search?key=' + key",
            exploreUrl: #"[{"title":"模式","type":"select","chars":["小说","漫画","短剧","听书"]}]"#
        )
        XCTAssertTrue(SourceSearchMediaFilter.isMultiMediaAggregate(coldMultiAggregate))
        XCTAssertTrue(SourceSearchMediaFilter.matches(coldMultiAggregate, category: .manga))
        XCTAssertTrue(SourceSearchMediaFilter.matches(coldMultiAggregate, category: .video))
        XCTAssertTrue(SourceSearchMediaFilter.matches(coldMultiAggregate, category: .audio))

        // Novel-only aggregator (like 大灰狼聚合) must NOT pollute 漫画 / 短剧
        let novelOnlyAggregator = LegadoBookSource(
            bookSourceUrl: "https://wolf-agg.test",
            bookSourceName: "大灰狼聚合",
            bookSourceType: 0,
            exploreUrl: "@js: java.ajax('https://wolf-agg.test/novel-ranks')"
        )
        XCTAssertFalse(SourceSearchMediaFilter.matches(novelOnlyAggregator, category: .manga))
        XCTAssertFalse(SourceSearchMediaFilter.matches(novelOnlyAggregator, category: .video))
        XCTAssertTrue(SourceSearchMediaFilter.matches(novelOnlyAggregator, category: .novel))

        // Novel channel records (e.g. 番茄/百度 prose) are rejected under 漫画 even if sourceType was mistagged
        let leakedNovelResult = SearchBookResult(
            id: "n1", title: "日月同错", author: "浪啊浪啊",
            intro: "第一章：破碎的星轨观星崖上", coverURL: nil,
            bookURL: "https://wolf-agg.test/book/123", tocURL: "https://wolf-agg.test/book/123",
            latestChapter: "番茄", sourceName: "大灰狼聚合",
            sourceIdentifier: "https://wolf-agg.test", sourceType: .legadoManga
        )
        XCTAssertFalse(SourceSearchMediaFilter.matches(leakedNovelResult, category: .manga))
        XCTAssertFalse(SourceSearchMediaFilter.isMultiMediaAggregate(novelSrc))
        XCTAssertFalse(SourceSearchMediaFilter.matches(hintedDrama, category: .novel))
    }

    // MARK: - 5. Reading Journal Heatmaps & Custom Layout

    func testReadingJournalHeatmapsAndLayoutCustomization() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 21, minute: 0))!
        let prev = calendar.date(byAdding: .day, value: -1, to: base)!

        let mangaBook = Book(title: "异世界画卷", sourceType: .legadoManga)
        let sessions = [
            ReadingSessionSnapshot(
                bookID: mangaBook.id, bookTitle: mangaBook.title,
                dayKey: ReadingStatsCalculator.dayKey(for: base, calendar: calendar),
                durationSeconds: 3600, startedAt: base, activityKind: .reading
            ),
            ReadingSessionSnapshot(
                bookTitle: "夜航听书",
                dayKey: ReadingStatsCalculator.dayKey(for: prev, calendar: calendar),
                durationSeconds: 1200, startedAt: prev, activityKind: .listening
            )
        ]

        let calDays = ReadingStatsCalculator.calendarHeatmap(sessions: sessions, weeks: 4, now: base, calendar: calendar)
        XCTAssertEqual(calDays.count, 28)
        XCTAssertEqual(calDays.first(where: { $0.dayKey == ReadingStatsCalculator.dayKey(for: base, calendar: calendar) })?.level, 4)

        let slotCells = ReadingStatsCalculator.weekdayHourHeatmap(sessions: sessions, calendar: calendar)
        XCTAssertEqual(slotCells.count, 42)
        XCTAssertTrue(slotCells.contains(where: { $0.slotIndex == 5 && $0.minutes >= 60 }))

        let media = ReadingStatsCalculator.mediaBreakdown(sessions: sessions, books: [mangaBook])
        XCTAssertEqual(media.first(where: { $0.category == .manga })?.minutes, 60)
        XCTAssertEqual(media.first(where: { $0.category == .audio })?.minutes, 20)

        let bands = ReadingStatsCalculator.weeklyTrendHeatmap(sessions: sessions, weeks: 3, now: base, calendar: calendar)
        XCTAssertEqual(bands.count, 3)
        XCTAssertEqual(ReadingStatsCalculator.longestStreakDays(sessions: sessions, calendar: calendar), 2)

        let suite = "test.journal.layout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = ReadingJournalLayoutStore(defaults: defaults)
        layout.moveDown(.kpiSummary)
        layout.setEnabled(.monthlyReport, enabled: false)

        let reloadedLayout = ReadingJournalLayoutStore(defaults: defaults)
        XCTAssertEqual(reloadedLayout.items[1].id, .kpiSummary)
        XCTAssertFalse(reloadedLayout.enabledModules.contains(.monthlyReport))
        reloadedLayout.resetToDefault()
        XCTAssertEqual(reloadedLayout.items.first?.id, .kpiSummary)
        XCTAssertTrue(reloadedLayout.enabledModules.contains(.monthlyReport))
    }

    // MARK: - 6. Reader Initial Viewport Convergence

    func testViewportSizeUpdateDuringAndAfterLoadConvergesToFullScreenLayout() async throws {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)

        let longParagraph = String(repeating: "长安秋夜长风微凉，青砖长街灯影摇曳。", count: 40)
        let body = (0..<20).map { "第\($0 + 1)段：\(longParagraph)" }.joined(separator: "\n")
        let book = Book(title: "排版收敛测试", sourceType: .localTXT, totalChapters: 1)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "第一章", cachedContent: body, book: book))
        try context.save()

        let suite = "test.viewport.converge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: ReaderSettingsStore(defaults: defaults),
            apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: false)
        )
        defer { vm.setPrivacyLocked(true) }

        // Simulate initial chapter load starting before full safe-area bounds arrive.
        vm.updateViewportSize(CGSize(width: 390, height: 380))
        await vm.loadInitialChapter()
        let halfPages = vm.pageSlices.count
        XCTAssertGreaterThan(halfPages, 2)

        // Full settled screen size arrives asynchronously after initial layout.
        vm.updateViewportSize(CGSize(width: 440, height: 860))
        let deadline = Date().addingTimeInterval(2.0)
        while vm.lastPaginatedViewportSize != CGSize(width: 440, height: 860), Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(vm.lastPaginatedViewportSize, CGSize(width: 440, height: 860))
        XCTAssertLessThan(vm.pageSlices.count, halfPages)
    }

    // MARK: - 7. Four-Way Independent Margins & Triple-Capsule Clamping

    func testIndependentFourWayMarginsAffectTextRenderRectAndPersist() throws {
        let suite = "test.margins.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.topMargin = 24
        settings.bottomMargin = 32
        settings.leftMargin = 14
        settings.rightMargin = 46

        let reloaded = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.topMargin, 24)
        XCTAssertEqual(reloaded.bottomMargin, 32)
        XCTAssertEqual(reloaded.leftMargin, 14)
        XCTAssertEqual(reloaded.rightMargin, 46)

        let config = reloaded.typographyConfig
        let rect = TextPaginator.textRenderRect(in: CGSize(width: 400, height: 800), config: config)
        XCTAssertEqual(rect.minX, 14)
        XCTAssertEqual(rect.width, 400 - 14 - 46)
        XCTAssertEqual(rect.minY, 36 + 24)
        XCTAssertEqual(rect.height, 800 - (36 + 24) - (28 + 32))

        XCTAssertEqual(CapsuleNumericStepper.clamped(8, range: 12...40, step: 2), 12)
        XCTAssertEqual(CapsuleNumericStepper.clamped(23.2, range: 12...40, step: 2), 24)
        XCTAssertEqual(CapsuleNumericStepper.clamped(99, range: 12...40, step: 2), 40)
    }
}
