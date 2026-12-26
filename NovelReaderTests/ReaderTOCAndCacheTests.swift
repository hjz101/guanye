import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ReaderTOCAndCacheTests: XCTestCase {
    func testIntegratedRecordsAndPlainDirectoryRenderInBothAppearances() async throws {
        let suite = "toc-appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: storage)
        }
        let manager = ThemeManager(defaults: defaults, storageDirectory: storage)
        let chapters = [Chapter(index: 9, title: "第一章 · 雨夜"), Chapter(index: 42, title: "第二章 · 归舟")]
        let bookmark = Bookmark(chapterIndex: 1, chapterTitle: chapters[1].title, charOffset: 20,
            excerpt: "灯火落在书页上，故事仍在继续。", note: "重读这一页", positionKind: .textUTF16)
        let note = LocalReaderNote(bookID: UUID(), chapterIndex: 0, paragraphIndex: 2,
            paragraphExcerpt: "窗外风声与纸页相伴。", content: "记下这一段温柔。", chapterTitle: chapters[0].title)
        for scheme in [ColorScheme.light, .dark] {
            for integrated in [false, true] {
                let root = ReaderTOCView(chapters: chapters, currentChapterIndex: 1,
                    bookmarks: integrated ? [bookmark] : nil, notes: integrated ? [note] : nil,
                    onSelectBookmark: { _ in }, onDeleteBookmark: { _ in },
                    onSelectNote: { _ in }, onDeleteNote: { _ in }, onSelectChapter: { _ in })
                    .environment(manager).preferredColorScheme(scheme)
                let host = UIHostingController(rootView: root)
                let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                let window = UIWindow(windowScene: scene)
                window.frame = scene.effectiveGeometry.coordinateSpace.bounds
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer { window.isHidden = true; window.rootViewController = nil }
                try await Task.sleep(for: .milliseconds(250))
                host.view.layoutIfNeeded()
                let segmented = descendants(of: host.view).compactMap { $0 as? UISegmentedControl }.first
                XCTAssertEqual(segmented != nil, integrated, "Manga and audiobook callers retain their plain directory")
                let sections = integrated ? [0, 1, 2] : [0]
                for section in sections {
                    segmented?.selectedSegmentIndex = section
                    segmented?.sendActions(for: .valueChanged)
                    try await Task.sleep(for: .milliseconds(150))
                    host.view.layoutIfNeeded()
                    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "toc-\(scheme)-\(integrated ? "integrated" : "plain")-\(section)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }

    func testFilteredAndReversedDirectoryRetainsOriginalArrayPositions() {
        let chapters = [
            Chapter(index: 9, title: "雨夜"),
            Chapter(index: 9, title: "归舟"),
            Chapter(index: 42, title: "雨后")
        ]
        let rows = ReaderTOCView.chapterRows(chapters: chapters, query: " 雨 ", isReversed: true)
        XCTAssertEqual(rows.map(\.position), [2, 0])
        XCTAssertEqual(rows.map { $0.chapter.id }, [chapters[2].id, chapters[0].id])
        XCTAssertEqual(Set(rows.map(\.id)).count, 2, "Repeated imported Chapter.index values must not collide")
        XCTAssertTrue(rows[0].isCached(overrideIndices: [2]))
        XCTAssertFalse(rows[1].isCached(overrideIndices: [9]), "Cache overrides use array positions")
    }

    func testAudiobookTOCSnapshotCapturesCachedPositionsWithoutLivePlayerState() {
        let chapters = [
            Chapter(index: 11, title: "第一集"),
            Chapter(index: 27, title: "第二集"),
            Chapter(index: 43, title: "第三集")
        ]
        let snapshot = AudiobookTOCSnapshot(
            chapters: chapters,
            currentChapterIndex: 1,
            cachedEpisodeIndices: [11, 43],
            isAudioStreamMode: true,
            isLocalAudio: false
        )

        XCTAssertEqual(snapshot.currentChapterIndex, 1)
        XCTAssertEqual(snapshot.cachedIndicesOverride, [0, 2])
        XCTAssertTrue(snapshot.isAudioStreamMode)
        XCTAssertEqual(snapshot.entries, [
            ReaderTOCView.ChapterEntry(position: 0, title: "第一集", isCached: true),
            ReaderTOCView.ChapterEntry(position: 1, title: "第二集", isCached: false),
            ReaderTOCView.ChapterEntry(position: 2, title: "第三集", isCached: true)
        ])

        // The sheet's snapshot must not change when the player later discovers
        // another cached episode while playback continues in the background.
        var laterCachedIndices = snapshot.cachedEpisodeIndices
        laterCachedIndices.insert(27)
        XCTAssertFalse(snapshot.cachedIndicesOverride.contains(1))
        XCTAssertFalse(snapshot.entries[1].isCached)

        // Filtering and reversing pure value entries preserves original positions.
        let filtered = ReaderTOCView.filteredEntries(snapshot.entries, query: "集", isReversed: true)
        XCTAssertEqual(filtered.map(\.position), [2, 1, 0])

        // Local audio marks every episode cached without touching chapter text faults.
        let localSnapshot = AudiobookTOCSnapshot(
            chapters: chapters,
            currentChapterIndex: 0,
            cachedEpisodeIndices: [],
            isAudioStreamMode: true,
            isLocalAudio: true
        )
        XCTAssertTrue(localSnapshot.entries.allSatisfy(\.isCached))
    }

    func testIntegratedNotesAreBookScopedAndJumpToTheirChapterAndParagraph() async throws {
        let suite = "toc-notes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let book = Book(title: "目录笔记", sourceType: .localTXT, totalChapters: 2)
        context.insert(book)
        book.chapters = (0..<2).map { Chapter(index: $0, title: "第\($0)章",
            cachedContent: String(repeating: "长夜灯火照见书页。\n", count: 80), book: book) }
        let note = LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 60, content: "远处的笔记")
        let highlight = LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, content: "", highlightColorHex: "#B83D2B")
        let other = LocalReaderNote(bookID: UUID(), chapterIndex: 0, paragraphIndex: 0, content: "别的书")
        context.insert(note); context.insert(highlight); context.insert(other)
        try context.save()
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical
        let vm = ReaderViewModel(book: book, modelContext: context, settings: settings)
        defer { vm.setPrivacyLocked(true) }
        await vm.loadInitialChapter()
        XCTAssertEqual(vm.tocNotes.map(\.id), [note.id], "Only this book's written notes belong in the note list")
        await vm.jumpToLocalNote(note)
        XCTAssertEqual(vm.currentChapterIndex, 1)
        XCTAssertGreaterThan(vm.currentCharOffset, 0)
        var paragraphOffset: Int?
        vm.fullAttributedText.enumerateAttribute(.novelParagraphIndex, in: NSRange(location: 0, length: vm.fullAttributedText.length)) { value, range, stop in
            if value as? Int == 60 { paragraphOffset = range.location; stop.pointee = true }
        }
        XCTAssertEqual(vm.scrollAnchor?.charOffset, paragraphOffset)
        vm.deleteLocalNote(note)
        XCTAssertTrue(vm.tocNotes.isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LocalReaderNote>()), 2)
        vm.setPrivacyLocked(true)
        XCTAssertTrue(vm.tocNotes.isEmpty)
        await vm.jumpToLocalNote(other)
        XCTAssertEqual(vm.currentChapterIndex, 1)
    }

    func testChapterPreloadCountSettingPersistsAndClampsToTen() throws {
        let suite = "chapter-preload.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(store.chapterPreloadCount, 2)
        XCTAssertEqual(store.chapterPreloadBadgeText, "后续 2 章")

        store.chapterPreloadCount = 3
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).chapterPreloadCount, 3)

        store.chapterPreloadCount = 15
        XCTAssertEqual(store.chapterPreloadCount, 10)
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).chapterPreloadCount, 10)

        store.chapterPreloadCount = -2
        XCTAssertEqual(store.chapterPreloadCount, 0)
        XCTAssertEqual(store.chapterPreloadBadgeText, "已关闭")
        XCTAssertEqual(ReaderSettingsStore(defaults: defaults).chapterPreloadCount, 0)
    }

    func testPreloadTargetIndicesRespectConfiguredCountAndChapterBounds() {
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 20, preloadCount: 2), [1, 2])
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 20, preloadCount: 3), [1, 2, 3])
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 20, preloadCount: 10), Array(1...10))
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 20, preloadCount: 25), Array(1...10))
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 20, preloadCount: 0), [])
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 17, chapterCount: 20, preloadCount: 5), [18, 19])
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 19, chapterCount: 20, preloadCount: 3), [])
        XCTAssertEqual(ReaderViewModel.preloadTargetIndices(around: 0, chapterCount: 0, preloadCount: 2), [])
    }

    func testUpcomingCachedSummaryCountsContiguousCachedChaptersAhead() {
        let chapters = (0..<6).map { i in
            Chapter(index: i, title: "第\(i + 1)章", cachedContent: (i == 1 || i == 2 || i == 4) ? "正文内容" : nil)
        }
        let summary = ReaderTOCView.upcomingCachedSummary(chapters: chapters, currentIndex: 0)
        XCTAssertEqual(summary.contiguousAhead, 2)
        XCTAssertEqual(summary.remainingCount, 5)

        let withOverride = ReaderTOCView.upcomingCachedSummary(chapters: chapters, currentIndex: 0, overrideIndices: [3])
        XCTAssertEqual(withOverride.contiguousAhead, 4)

        let atEnd = ReaderTOCView.upcomingCachedSummary(chapters: chapters, currentIndex: 5)
        XCTAssertEqual(atEnd.contiguousAhead, 0)
        XCTAssertEqual(atEnd.remainingCount, 0)
    }

    func testNotesLibraryRenderMarkdownGroupsByBookAndIncludesExcerptsAndNotes() {
        let bookA = UUID()
        let bookB = UUID()
        let n1 = LocalReaderNote(bookID: bookA, chapterIndex: 0, paragraphIndex: 1, paragraphExcerpt: "山川异域", content: "好句", bookTitle: "书A", chapterTitle: "第一章")
        let n2 = LocalReaderNote(bookID: bookB, chapterIndex: 2, paragraphIndex: 3, paragraphExcerpt: "风月同天", content: "", bookTitle: "", chapterTitle: "第三章")
        let md = ReadingNotesLibraryView.renderMarkdown(notes: [n1, n2], bookTitles: [bookB: "书B"])
        XCTAssertTrue(md.contains("## 《书A》"))
        XCTAssertTrue(md.contains("## 《书B》"))
        XCTAssertTrue(md.contains("> 山川异域"))
        XCTAssertTrue(md.contains("- 批注：好句"))
        XCTAssertTrue(md.contains("> 风月同天"))
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
