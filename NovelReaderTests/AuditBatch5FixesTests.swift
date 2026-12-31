import Foundation
import SwiftData
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class AuditBatch5FixesTests: XCTestCase {

    // MARK: - 1. C8 & I8: Collector Spoiler Boundary, Inline Selection Comment Stripping, and Worldbuilding Ceiling

    func testAutoCollectorNeverSendsUnreadCurrentChapterTailAndDoesNotAdvancePartialWatermark() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookCharacterEntry.self, BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch5Collector-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let codexSuite = "test.batch5.codex.\(UUID().uuidString)"
        let codexDefaults = try XCTUnwrap(UserDefaults(suiteName: codexSuite))
        defer { codexDefaults.removePersistentDomain(forName: codexSuite) }

        let (companionStore, fixture) = try makeMockCompanionStore(replies: [
            """
            【剧情摘要】
            第一章林墨入山修行，第二章刚踏入山门石阶。
            【人物】
            林墨｜小墨｜初入青云门的少年
            【设定】
            境界｜凝气境｜1｜入门基础境界
            """,
            """
            【剧情摘要】
            第二章林墨揭开石碑阵纹并顺利通过外门大比。
            【人物】
            林墨｜小墨｜通过外门大比
            """
        ])
        let memoryStore = AICompanionMemoryStore(directoryURL: tempDir.appendingPathComponent("memory", isDirectory: true))
        let codexStore = WorldbuildingCodexStore(defaults: codexDefaults)
        let clueStore = ForeshadowingStore(storageDirectory: tempDir.appendingPathComponent("clues", isDirectory: true))
        let collector = AICompanionAutoCollector(
            companionStore: companionStore,
            memoryStore: memoryStore,
            codexStore: codexStore,
            clueStore: clueStore
        )

        let book = Book(title: "问道长生", author: "测试作者", sourceType: .customAPI, sourceIdentifier: "https://api.example.test")
        context.insert(book)
        let ch0 = Chapter(index: 0, title: "第一章 入山", url: "ch0", book: book)
        ch0.cachedContent = "林墨背着行囊踏入青云山脚，凝气境气息初显。"
        let ch1 = Chapter(index: 1, title: "第二章 山门", url: "ch1", book: book)
        ch1.cachedContent = "林墨踏上第一级青石阶。\n" + String(repeating: "山风吹拂着石阶两侧的古松。", count: 16) + "\n【未读章末剧透：掌门其实是黑衣魔尊！】"
        context.insert(ch0)
        context.insert(ch1)
        book.totalChapters = 2
        try context.save()

        // Active reader is on page 1 of chapter 1: only the first sentence is visible.
        collector.collect(
            book: book,
            throughChapterIndex: 1,
            currentChapterReadText: "林墨踏上第一级青石阶。",
            modelContext: context
        )
        try await waitUntilCollectorIdle(collector, bookID: book.id)

        XCTAssertEqual(fixture.requestBodies.count, 1)
        let firstPrompt = try XCTUnwrap(fixture.requestBodies.first)
        XCTAssertTrue(firstPrompt.contains("林墨背着行囊踏入青云山脚"))
        XCTAssertTrue(firstPrompt.contains("林墨踏上第一级青石阶。"))
        XCTAssertFalse(firstPrompt.contains("黑衣魔尊"), "Unread tail of currentChapterIndex must never leak into collector prompt")

        // Watermark must stop at completed chapter 0 so the unread remainder of chapter 1 is not permanently skipped.
        XCTAssertEqual(memoryStore.collectionWatermark(for: book.id)?.lastCollectedChapterIndex, 0)
        XCTAssertEqual(memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: 1), 1...1)

        // Extracted worldbuilding entry records firstSeenChapterIndex for spoiler filtering.
        let extractedCodex = codexStore.entries(for: book.id)
        XCTAssertEqual(extractedCodex.first?.name, "凝气境")
        XCTAssertEqual(extractedCodex.first?.firstSeenChapterIndex, 1)
        XCTAssertTrue(codexStore.entries(for: book.id, throughChapterIndex: 0).isEmpty)
        XCTAssertEqual(codexStore.entries(for: book.id, throughChapterIndex: 1).map(\.name), ["凝气境"])

        // Once the reader finishes chapter 1, collecting again picks up chapter 1 and advances the watermark to 1.
        let fullReadCh1 = "林墨踏上第一级青石阶。\n" + String(repeating: "山风吹拂着石阶两侧的古松。", count: 16) + "\n【未读章末剧透：掌门其实是黑衣魔尊！】"
        collector.collect(
            book: book,
            throughChapterIndex: 1,
            currentChapterReadText: fullReadCh1,
            modelContext: context
        )
        try await waitUntilCollectorIdle(collector, bookID: book.id)

        XCTAssertEqual(fixture.requestBodies.count, 2)
        XCTAssertEqual(memoryStore.collectionWatermark(for: book.id)?.lastCollectedChapterIndex, 1)
        XCTAssertNil(memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: 1))

        // Also verify empty currentChapterReadText removes safeTarget completely rather than falling back to cached full text.
        let emptyBoundary = AICompanionAutoCollector.applyReaderReadBoundary(
            loadedChapters: [
                AIReadingContext.ChapterExcerpt(index: 0, title: "第一章", text: "前文"),
                AIReadingContext.ChapterExcerpt(index: 1, title: "第二章", text: "整章缓存剧透")
            ],
            targetChapterIndex: 1,
            targetChapterTitle: "第二章",
            currentChapterReadText: "",
            pendingLowerBound: 0
        )
        XCTAssertEqual(emptyBoundary.chapters.map(\.index), [0])
        XCTAssertTrue(emptyBoundary.isTargetPartiallyRead)
        XCTAssertEqual(emptyBoundary.watermarkCeiling, 0)
    }

    func testInlineSelectionAndReadTextStripAllCommentBadgesAndGodCommentsAcrossEmojiUTF16() {
        let page = NSMutableAttributedString()
        page.append(NSAttributedString(string: "😀林墨拔出青锋剑。", attributes: [.novelParagraphIndex: 0]))
        // Simulate TextPaginator paragraph comment badge: space with .novelCommentAnchorID + head/tail with .novelCommentBubbleKind only
        page.append(NSAttributedString(string: " ", attributes: [.novelCommentAnchorID: "p0-anchor"]))
        page.append(NSAttributedString(string: "✦", attributes: [.novelCommentBubbleKind: "paragraph"]))
        page.append(NSAttributedString(string: "15", attributes: [.novelCommentBubbleKind: "paragraph"]))
        page.append(NSAttributedString(string: "\n", attributes: [.novelParagraphIndex: 0]))
        // Simulate embedded hot/god comment with spoiler
        page.append(NSAttributedString(
            string: "神评｜小心！后面第300章这把青锋剑会弑主🔥\n",
            attributes: [.novelCommentAnchorID: "god-0", .novelCommentBubbleKind: "god"]
        ))
        // Second paragraph with supplementary-plane CJK ideograph "𠮷"
        let secondParaStart = page.length
        page.append(NSAttributedString(string: "𠮷野风起，剑意微鸣。", attributes: [.novelParagraphIndex: 1]))
        page.append(NSAttributedString(
            string: "\n〔本章热评 · 42 条｜终章大BOSS剧透〕",
            attributes: [.novelCommentAnchorID: "ch-end", .novelCommentBubbleKind: "chapter"]
        ))

        // 1. Tapping inside any comment badge or god comment returns mappedIndex == nil
        let badgeTapOffset = ("😀林墨拔出青锋剑。 " as NSString).length // points at "✦"
        let badgeTap = ReaderTextSelectionResolver.stripCommentRuns(from: page, mappingUTF16Offset: badgeTapOffset)
        XCTAssertNil(badgeTap.mappedIndex)
        XCTAssertFalse(badgeTap.text.contains("✦15"))
        XCTAssertFalse(badgeTap.text.contains("弑主"))
        XCTAssertFalse(badgeTap.text.contains("本章热评"))

        // 2. Tapping "剑意" in paragraph 2 maps UTF-16 offset accurately onto stripped text
        let rawSwordIntentOffset = secondParaStart + ("𠮷野风起，" as NSString).length
        let mappedTap = ReaderTextSelectionResolver.stripCommentRuns(from: page, mappingUTF16Offset: rawSwordIntentOffset)
        let cleanIndex = try! XCTUnwrap(mappedTap.mappedIndex)
        let wordRange = ReaderTextSelectionResolver.wordRange(at: cleanIndex, in: mappedTap.text)
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: mappedTap.text, range: wordRange), "剑意微鸣")

        let excerpt = ReaderTextSelectionResolver.context(in: mappedTap.text, around: wordRange, radius: 60)
        XCTAssertTrue(excerpt.contains("【选中：剑意微鸣】"))
        XCTAssertTrue(excerpt.contains("😀林墨拔出青锋剑。"))
        XCTAssertFalse(excerpt.contains("✦15"))
        XCTAssertFalse(excerpt.contains("弑主"))
        XCTAssertFalse(excerpt.contains("终章大BOSS"))

        // 3. Direct attributed context & AIReadingContext.readText also strip .novelCommentBubbleKind runs
        let rawSelection = ReaderTextSelection(
            start: rawSwordIntentOffset,
            end: rawSwordIntentOffset + ("剑意" as NSString).length
        )
        let attrContext = ReaderTextSelectionResolver.context(in: page, around: rawSelection, radius: 60)
        XCTAssertTrue(attrContext.contains("【选中：剑意】"))
        XCTAssertFalse(attrContext.contains("✦15"))
        XCTAssertFalse(attrContext.contains("弑主"))

        let readText = AIReadingContext.readText(from: page, throughUTF16Offset: page.length)
        XCTAssertEqual(readText, "😀林墨拔出青锋剑。\n𠮷野风起，剑意微鸣。")
    }

    func testWorldbuildingFirstSeenChapterIndexFiltersFutureEntriesWhileKeepingLegacyNil() {
        let bookID = UUID()
        let legacyEntry = WorldbuildingEntry(
            bookID: bookID,
            category: .realm,
            name: "炼气期",
            summary: "旧版存档无章节号词条",
            tierRank: 1,
            firstSeenChapterIndex: nil
        )
        let ch2Entry = WorldbuildingEntry(
            bookID: bookID,
            category: .faction,
            name: "青云宗",
            summary: "第三章登场宗门",
            firstSeenChapterIndex: 2
        )
        let futureCh8Entry = WorldbuildingEntry(
            bookID: bookID,
            category: .artifact,
            name: "诛仙古剑",
            summary: "第九章才揭晓的终极神兵",
            firstSeenChapterIndex: 8
        )

        let richAtCh3 = AIReadingContext.buildRichContext(
            mode: .explain,
            chapters: [AIReadingContext.ChapterExcerpt(index: 0, title: "第一章", text: "前文内容")],
            currentChapterIndex: 3,
            currentChapterTitle: "第四章",
            currentReadText: "林墨在青云宗修行。",
            lookbackChapterCount: 2,
            userQuery: "诛仙古剑与青云宗是什么？",
            characters: [],
            digests: [],
            notes: [],
            worldbuilding: [legacyEntry, ch2Entry, futureCh8Entry]
        )
        XCTAssertTrue(richAtCh3.composedText.contains("炼气期"))
        XCTAssertTrue(richAtCh3.composedText.contains("青云宗"))
        XCTAssertFalse(richAtCh3.composedText.contains("诛仙古剑"), "Future chapter worldbuilding entry must be filtered out")

        let lookupAtCh3 = AICompanionLocalLookupResult.match(
            queryText: "诛仙古剑",
            characters: [],
            worldbuilding: [legacyEntry, ch2Entry, futureCh8Entry],
            clues: [],
            maxChapterIndex: 3
        )
        XCTAssertTrue(lookupAtCh3.isEmpty)

        let recapAtCh3 = ReadingRecapEngine.buildOfflineRecap(
            bookID: bookID,
            currentChapterIndex: 3,
            lastReadAt: Date(timeIntervalSinceNow: -86_400 * 10),
            chapters: [.init(index: 0, title: "第一章", body: "林墨在青云山脚下踏上仙途，心中满怀期待。")],
            codexEntries: [legacyEntry, ch2Entry, futureCh8Entry]
        )
        XCTAssertTrue(recapAtCh3.codexHighlights.contains(where: { $0.contains("青云宗") }))
        XCTAssertFalse(recapAtCh3.codexHighlights.contains(where: { $0.contains("诛仙古剑") }))
    }

    // MARK: - 2. I8: SpoilerFreeRecallService Current-Page Visible Text Boundary

    func testSpoilerFreeRecallRespectsCurrentChapterVisibleTextBoundary() async {
        let bookID = UUID()
        let descriptor = BookDescriptor(
            id: bookID,
            title: "悬疑测试",
            author: "作者",
            sourceType: .customAPI,
            sourceIdentifier: "https://example.test",
            remoteBookID: "b1"
        )
        let chapters: [SpoilerFreeRecallService.ChapterInput] = [
            .init(
                position: 0,
                meta: ChapterMeta(index: 0, title: "第一章 初遇", url: "c0"),
                cachedContent: "沈砚在旧书店第一次见到神秘铜钥。"
            ),
            .init(
                position: 1,
                meta: ChapterMeta(index: 1, title: "第二章 夜访", url: "c1"),
                cachedContent: "沈砚推开木门，只看见满地灰尘。\n\n【章末未读剧透】神秘铜钥其实藏在镇长怀表里，黑影真身正是陆叔！"
            ),
            .init(
                position: 2,
                meta: ChapterMeta(index: 2, title: "第三章 真相", url: "c2"),
                cachedContent: "陆叔承认了一切。"
            )
        ]

        // On page 1 of chapter 1, only the first line is visible: end-of-chapter "陆叔" must NOT match,
        // and chapter 1's unread second mention of "神秘铜钥" must NOT match (only chapter 0 matches).
        let shadowRecall = await SpoilerFreeRecallService.search(
            query: "陆叔",
            ceilingChapterIndex: 1,
            bookDescriptor: descriptor,
            chapters: chapters,
            currentChapterVisibleText: "沈砚推开木门，只看见满地灰尘。"
        )
        XCTAssertTrue(shadowRecall.hits.isEmpty)
        XCTAssertEqual(shadowRecall.totalOccurrences, 0)

        let keyRecall = await SpoilerFreeRecallService.search(
            query: "神秘铜钥",
            ceilingChapterIndex: 1,
            bookDescriptor: descriptor,
            chapters: chapters,
            currentChapterVisibleText: "沈砚推开木门，只看见满地灰尘。"
        )
        XCTAssertEqual(keyRecall.hits.map(\.chapterIndex), [0])
        XCTAssertEqual(keyRecall.totalOccurrences, 1)

        // Empty visible text on ceiling chapter returns zero hits from ceiling chapter.
        let emptyVisibleRecall = await SpoilerFreeRecallService.search(
            query: "木门",
            ceilingChapterIndex: 1,
            bookDescriptor: descriptor,
            chapters: chapters,
            currentChapterVisibleText: ""
        )
        XCTAssertTrue(emptyVisibleRecall.hits.isEmpty)
    }

    // MARK: - 3. I7: Book-Scoped publishScrollAnchor, Vertical Stream Contiguous Trimming & Ping-Pong, and Search UTF-16 Alignment

    func testPublishScrollAnchorRespectsPerBookPageTurnModeOverride() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let suite = "test.batch5.settings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .slide // Global mode is horizontal paged

        let verticalBook = Book(title: "独立上下滚动书", author: "作者", sourceType: .localTXT, sourceIdentifier: "b-vert")
        let pagedBook = Book(title: "独立左右翻页书", author: "作者", sourceType: .localTXT, sourceIdentifier: "b-page")
        context.insert(verticalBook)
        context.insert(pagedBook)
        try context.save()

        settings.setBookProfileEnabled(true, for: verticalBook.id)
        settings.updateBookProfile(for: verticalBook.id) { $0.pageTurnMode = .vertical }

        let verticalVM = ReaderViewModel(book: verticalBook, modelContext: context, settings: settings)
        verticalVM.publishScrollAnchor(charOffset: 128, startsNewViewport: true)
        XCTAssertNotNil(
            verticalVM.pendingVerticalScrollAnchor,
            "Book overridden to .vertical must populate pendingVerticalScrollAnchor even when global mode is .slide"
        )
        XCTAssertEqual(verticalVM.pendingVerticalScrollAnchor?.charOffset, 128)

        // Reverse override: global is .vertical, book profile overrides to .curl
        settings.pageTurnMode = .vertical
        settings.setBookProfileEnabled(true, for: pagedBook.id)
        settings.updateBookProfile(for: pagedBook.id) { $0.pageTurnMode = .curl }

        let pagedVM = ReaderViewModel(book: pagedBook, modelContext: context, settings: settings)
        pagedVM.publishScrollAnchor(charOffset: 64, startsNewViewport: true)
        XCTAssertNil(
            pagedVM.pendingVerticalScrollAnchor,
            "Book overridden to .curl must not leave an unconsumed pendingVerticalScrollAnchor when global mode is .vertical"
        )
    }

    func testVerticalStreamTrimsContiguouslyAndPreservesBoundaryAIParagraphsAndOffsets() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)

        let suite = "test.batch5.vertical.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let book = Book(title: "长篇连载", author: "作者", sourceType: .localTXT, sourceIdentifier: "vertical-stream")
        context.insert(book)
        for idx in 0..<10 {
            let ch = Chapter(index: idx, title: "第\(idx + 1)章 标题", url: "ch-\(idx)", book: book)
            context.insert(ch)
        }
        book.totalChapters = 10
        try context.save()

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical

        let vm = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: settings,
            chapterResolver: { chapter in
                let lines = (0..<6).map { p in "第\(chapter.index)章第\(p)段正文内容。" }.joined(separator: "\n")
                return ParsedStructuredChapter(plainText: lines, comments: .empty)
            }
        )

        await vm.loadInitialChapter()
        if let anchor = vm.prepareVerticalScrollAnchor(), vm.beginApplyingVerticalScrollAnchor(anchor) {
            vm.didApplyVerticalScrollAnchor(anchor)
        }
        vm.ensureVerticalStylingCurrent()

        // Mark chapter 0 paragraphs visible and advance reading position to paragraph 4
        let ch0Token = try XCTUnwrap(vm.verticalHeadSegment?.renderToken)
        vm.markAIParagraphVisible(0, text: "第0章第0段正文内容。", chapterIndex: 0)
        vm.markAIParagraphVisible(4, text: "第0章第4段正文内容。", chapterIndex: 0)
        vm.updateVerticalReadingPosition(paragraphIndex: 4, renderToken: ch0Token)
        let savedCh0Offset = vm.currentCharOffset
        XCTAssertGreaterThan(savedCh0Offset, 0)

        await vm.appendNextVerticalChapterIfNeeded() // Appends chapter 1
        let ch1Token = try XCTUnwrap(vm.verticalTailSegments.first?.renderToken)

        // Multi-chapter visibility tracker: ch1 para 0 peeking at bottom while ch0 para 4 is still visible at top
        // must keep active chapter at ch0 (no boundary ping-pong).
        var visibility = ReaderVerticalParagraphVisibility()
        let resetToken = vm.verticalStreamResetToken
        _ = visibility.updateStream(
            chapterIndex: 0, paragraphIndex: 4, isVisible: true,
            segmentRenderToken: ch0Token, expectedSegmentRenderToken: ch0Token,
            streamResetToken: resetToken, mountedChapterIndices: [0, 1]
        )
        let activeWhilePeeking = visibility.updateStream(
            chapterIndex: 1, paragraphIndex: 0, isVisible: true,
            segmentRenderToken: ch1Token, expectedSegmentRenderToken: ch1Token,
            streamResetToken: resetToken, mountedChapterIndices: [0, 1]
        )
        XCTAssertEqual(activeWhilePeeking, .init(chapterIndex: 0, paragraphIndex: 4))

        // Paragraph 0 of chapter 1 becoming 100% visible at bottom records for chapter 1 without wiping chapter 0.
        vm.markAIParagraphVisible(0, text: "第1章第0段正文内容。", chapterIndex: 1)
        XCTAssertTrue(vm.aiReadContextText.contains("第0章第4段正文内容。"))

        // Scroll forward into chapter 1, then oscillate back to chapter 0:
        // chapter 0 must retain both its visibleAIParagraphs and its non-zero charOffset!
        vm.activateScrolledVerticalChapter(to: 1, initialParagraphIndex: 0)
        XCTAssertEqual(vm.currentChapterIndex, 1)
        XCTAssertEqual(vm.aiReadContextText, "第1章第0段正文内容。")

        vm.activateScrolledVerticalChapter(to: 0)
        XCTAssertEqual(vm.currentChapterIndex, 0)
        XCTAssertEqual(vm.currentVerticalParagraphIndex, 4)
        XCTAssertEqual(vm.currentCharOffset, savedCh0Offset)
        XCTAssertTrue(vm.aiReadContextText.contains("第0章第0段正文内容。"))
        XCTAssertTrue(vm.aiReadContextText.contains("第0章第4段正文内容。"))

        // Append chapters 2..8 so tail segments exceed maxVerticalTailSegments (6) and verify contiguous sequence.
        for _ in 2...8 {
            await vm.appendNextVerticalChapterIfNeeded()
        }
        let mountedIndices = vm.verticalStreamChapters.map(\.chapterIndex)
        XCTAssertEqual(
            mountedIndices,
            Array(2...8),
            "Trimming excess vertical segments must promote contiguously without dropping chapter 2 between head and tail"
        )
        // Promoted head chapter (2) is not fullAttributedTextChapterIndex (0), so offset resolution still treats it as a stream segment.
        vm.activateScrolledVerticalChapter(to: 2, initialParagraphIndex: 3)
        XCTAssertTrue(vm.isInVerticalTailSegment)
        XCTAssertGreaterThan(vm.currentCharOffset, 0)
    }

    func testInBookSearchAppliesWebNovelSmartFormatterAndPreservesNonBMPScriptConversionOffsets() throws {
        let smartConfig = WebNovelSmartFormatConfig(isEnabled: true)
        let rawWebNovel = """
        笔趣阁最新章节请访问 www.example.com
        "你真的要去青云山?"少年问道:"目标就在前面...""怕什么,现在出发!"
        PS：求月票求推荐票！
        """

        // 1. Search path with smart formatter enabled matches normal chapter loading 1:1
        let normalPrepared = ChapterBodyText.prepare(
            rawWebNovel,
            rules: [],
            bookTitle: "测试书",
            scriptMode: .original,
            searchMatch: nil,
            smartFormatConfig: smartConfig
        )
        let matches = ChapterBodyText.searchMatches(
            chapterIndex: 0,
            chapterTitle: "第一章",
            content: rawWebNovel,
            needle: "现在出发",
            scriptMode: .original,
            smartFormatConfig: smartConfig
        )
        let splitMatch = try XCTUnwrap(matches.first)
        let searchPrepared = ChapterBodyText.prepare(
            rawWebNovel,
            rules: [],
            bookTitle: "测试书",
            scriptMode: .original,
            searchMatch: splitMatch,
            smartFormatConfig: smartConfig
        )
        XCTAssertEqual(
            searchPrepared.cleanedText,
            normalPrepared.cleanedText,
            "searchMatch != nil path must run WebNovelSmartFormatter identically to normal chapter loading"
        )
        XCTAssertFalse(searchPrepared.displayText.contains("笔趣阁"))
        XCTAssertFalse(searchPrepared.displayText.contains("求月票"))
        let splitPos = try XCTUnwrap(searchPrepared.searchPosition)
        let splitParas = ChapterBodyText.paragraphs(in: searchPrepared.displayText)
        XCTAssertEqual(splitPos.paragraphIndex, 1, "Cramped second dialogue must land on split paragraph index 1")
        let locatedSplitSlice = (splitParas[splitPos.paragraphIndex].text as NSString)
            .substring(with: NSRange(location: splitPos.localUTF16Offset, length: ("现在出发" as NSString).length))
        XCTAssertEqual(locatedSplitSlice, "现在出发")

        // Also verify pre-pipeline match (e.g. raw searchMatch without smartFormat) still resolves after smart formatting
        let rawMatches = ChapterBodyText.searchMatches(
            chapterIndex: 0,
            chapterTitle: "第一章",
            content: rawWebNovel,
            needle: "现在出发",
            scriptMode: .original,
            smartFormatConfig: WebNovelSmartFormatConfig(isEnabled: false)
        )
        let rawMatchPrepared = ChapterBodyText.prepare(
            rawWebNovel,
            rules: [],
            bookTitle: "测试书",
            scriptMode: .original,
            searchMatch: try XCTUnwrap(rawMatches.first),
            smartFormatConfig: smartConfig
        )
        XCTAssertEqual(rawMatchPrepared.cleanedText, normalPrepared.cleanedText)
        XCTAssertEqual(rawMatchPrepared.searchPosition, splitPos)

        // 2. Non-BMP Simplified <-> Traditional conversion where UTF-16 code-unit length changes:
        // "𫖯" (U+2B5AF, 2 UTF-16 units) -> Traditional "頫" (U+982B, 1 UTF-16 unit)
        // "鮻" (U+9BBB, 1 UTF-16 unit) -> Simplified "𫚕" (U+2B695, 2 UTF-16 units)
        let simpNonBMP = "首段引子。\n𫖯后𫖯后头发与目标在此。"
        let convertedTradSample = ChineseScriptMode.traditional.convert(simpNonBMP)
        let tradMatches = ChapterBodyText.searchMatches(
            chapterIndex: 0,
            chapterTitle: "第一章",
            content: simpNonBMP,
            needle: "目标",
            scriptMode: .traditional,
            smartFormatConfig: WebNovelSmartFormatConfig(isEnabled: false)
        )
        let tradMatch = try XCTUnwrap(tradMatches.first)
        let tradPrepared = ChapterBodyText.prepare(
            simpNonBMP,
            rules: [],
            bookTitle: "测试书",
            scriptMode: .traditional,
            searchMatch: tradMatch,
            smartFormatConfig: WebNovelSmartFormatConfig(isEnabled: false)
        )
        XCTAssertEqual(tradPrepared.displayText, convertedTradSample)
        let tradPos = try XCTUnwrap(tradPrepared.searchPosition)
        let tradParas = ChapterBodyText.paragraphs(in: tradPrepared.displayText)
        let expectedTradNeedle = ChineseScriptMode.traditional.convert("目标")
        let actualTradHit = (tradParas[tradPos.paragraphIndex].text as NSString).substring(
            with: NSRange(location: tradPos.localUTF16Offset, length: (expectedTradNeedle as NSString).length)
        )
        XCTAssertEqual(actualTradHit, expectedTradNeedle)

        // Reverse expansion (BMP 1 UTF-16 unit -> non-BMP 2 UTF-16 units in .simplified)
        let tradToExpand = "鮻魚鮻魚與目標終點"
        let simpMatches = ChapterBodyText.searchMatches(
            chapterIndex: 0,
            chapterTitle: "第一章",
            content: tradToExpand,
            needle: "目標",
            scriptMode: .simplified,
            smartFormatConfig: WebNovelSmartFormatConfig(isEnabled: false)
        )
        let simpMatch = try XCTUnwrap(simpMatches.first)
        let simpPrepared = ChapterBodyText.prepare(
            tradToExpand,
            rules: [],
            bookTitle: "测试书",
            scriptMode: .simplified,
            searchMatch: simpMatch,
            smartFormatConfig: WebNovelSmartFormatConfig(isEnabled: false)
        )
        let simpPos = try XCTUnwrap(simpPrepared.searchPosition)
        let simpParas = ChapterBodyText.paragraphs(in: simpPrepared.displayText)
        let expectedSimpNeedle = ChineseScriptMode.simplified.convert("目標")
        let actualSimpHit = (simpParas[simpPos.paragraphIndex].text as NSString).substring(
            with: NSRange(location: simpPos.localUTF16Offset, length: (expectedSimpNeedle as NSString).length)
        )
        XCTAssertEqual(actualSimpHit, expectedSimpNeedle)
    }

    // MARK: - Helpers

    private func waitUntilCollectorIdle(_ collector: AICompanionAutoCollector, bookID: UUID) async throws {
        for _ in 0..<200 {
            if !collector.isCollecting(bookID: bookID) {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for AICompanionAutoCollector to finish")
    }

    private func makeMockCompanionStore(replies: [String]) throws -> (AIReadingCompanionStore, Batch5MockAIFixture) {
        let suite = "test.batch5.ai.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let host = UUID().uuidString.lowercased() + ".batch5.ai.test"
        let profile = AICompanionProfile(
            id: UUID().uuidString,
            name: "batch5-test",
            apiProtocol: .openAIChatCompletions,
            baseURL: "https://" + host + "/v1",
            modelName: "test-model"
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "ai.companion.profiles.v2")
        defaults.set(profile.id, forKey: "ai.companion.activeProfileID")

        let encodedReplies: [(Int, Data)] = replies.map { text in
            let payload: [String: Any] = [
                "choices": [
                    ["message": ["content": text]]
                ]
            ]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
            return (200, data)
        }
        let fixture = Batch5MockAIFixture(encodedReplies)
        Batch5MockURLProtocol.register(fixture, host: host)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Batch5MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = AIReadingCompanionStore(defaults: defaults, session: session)
        store.apiKey = "test-batch5-key"

        addTeardownBlock { @MainActor in
            store.apiKey = ""
            defaults.removePersistentDomain(forName: suite)
            session.invalidateAndCancel()
            Batch5MockURLProtocol.remove(host: host)
        }
        return (store, fixture)
    }
}

private final class Batch5MockAIFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Int, Data)]
    private var bodies: [String] = []

    init(_ replies: [(Int, Data)]) {
        self.replies = replies
    }

    var requestBodies: [String] {
        lock.withLock { bodies }
    }

    func next(_ request: URLRequest) -> (Int, Data) {
        let bodyData = request.httpBody ?? Self.readStream(request.httpBodyStream)
        let bodyString = String(data: bodyData, encoding: .utf8) ?? ""
        return lock.withLock {
            bodies.append(bodyString)
            return replies.isEmpty ? (500, Data()) : replies.removeFirst()
        }
    }

    private static func readStream(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 {
                out.append(buffer, count: read)
            } else {
                break
            }
        }
        return out
    }
}

private final class Batch5MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: Batch5MockAIFixture] = [:]

    static func register(_ fixture: Batch5MockAIFixture, host: String) {
        lock.withLock { fixtures[host] = fixture }
    }

    static func remove(host: String) {
        _ = lock.withLock { fixtures.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let fixture = Self.lock.withLock({ Self.fixtures[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let (status, data) = fixture.next(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
