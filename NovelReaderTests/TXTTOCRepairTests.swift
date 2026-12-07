import XCTest
import SwiftData
@testable import NovelReader

final class TXTTOCRepairTests: XCTestCase {
    func testRuleScannerKeepsAbsoluteUTF8OffsetsAndWholeHeadingLines() throws {
        let text = "开篇😀\n第一章 起点\n甲乙\n第二章 重复\n末尾\n"
        let chapters = try TXTChapterScanner.scan(text, rule: .chinese)
        XCTAssertEqual(chapters.map(\.title), ["序言", "第一章 起点", "第二章 重复"])
        XCTAssertEqual(chapters.map(\.byteOffset), [0, 11, 35])
        let custom = try TXTChapterScanner.scan("前言\n  Part A  \n正文\nPart A\n再见", rule: .custom("^ *Part A *$"))
        XCTAssertEqual(custom.map(\.title), ["序言", "Part A", "Part A"])
        XCTAssertEqual(custom.map(\.index), [0, 1, 2])
    }

    func testRunawayCustomRuleIsRejectedInsteadOfExplodingTheDirectory() throws {
        // `.+` matches every non-empty line: without a cap this materializes a chapter per line.
        let text = (0..<(TXTChapterScanner.maximumChapters + 5)).map { "第\($0)行内容" }.joined(separator: "\n")
        XCTAssertThrowsError(try TXTChapterScanner.scan(text, rule: .custom(".+"))) { error in
            guard case TXTRepairError.tooManyChapters(let count) = error else {
                return XCTFail("期望章节数超限，实际 \(error)")
            }
            XCTAssertGreaterThan(count, TXTChapterScanner.maximumChapters)
        }
        // Exactly at the cap must still work: the bound exists to prevent runaway matches,
        // not to reject legitimately large books.
        let atCap = (0..<TXTChapterScanner.maximumChapters).map { "第\($0)行内容" }.joined(separator: "\n")
        XCTAssertEqual(try TXTChapterScanner.scan(atCap, rule: .custom(".+")).count, TXTChapterScanner.maximumChapters)
    }

    func testAutomaticRuleKeepsImportFallbackAndEmptyFileBehavior() throws {
        for text in ["", "没有标题😀\n正文", "序\nChapter 1 A\nbody\nChapter 2 B\nend"] {
            XCTAssertEqual(try TXTChapterScanner.scan(text, rule: .automatic), LocalTXTProvider.splitChapters(utf8Text: text))
        }
        XCTAssertEqual(try TXTChapterScanner.scan("chapter 1 one\nbody\nCHAPTER 2 two", rule: .english).map(\.title), ["chapter 1 one", "CHAPTER 2 two"])
    }

    func testInvalidNoMatchCancellationAndDeadlineLeaveNoPartialDirectory() throws {
        XCTAssertThrowsError(try TXTChapterScanner.scan("正文", rule: .custom("[")))
        XCTAssertThrowsError(try TXTChapterScanner.scan("正文", rule: .chinese))
        XCTAssertThrowsError(try TXTChapterScanner.scan("正文", rule: .custom("a\nb")))
        let cancellation = TXTScanCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try TXTChapterScanner.scan("第一章 开始", rule: .chinese, cancellation: cancellation))
        XCTAssertThrowsError(try TXTChapterScanner.scan("第一章 开始", rule: .chinese, timeout: 0))
    }

    func testPathologicalRegexStopsInsideSingleBoundedLine() throws {
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(try TXTChapterScanner.scan(String(repeating: "a", count: 500) + "!", rule: .custom("^(a+)+$"), timeout: 0.03))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1.0)
    }

    func testCancellationIsObservedWhileScanningAndBuildingAProvenanceMap() throws {
        let cancellation = TXTScanCancellation()
        let text = String(repeating: "第一章 很长的小说😀\n正文\n", count: 100_000)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { cancellation.cancel() }
        XCTAssertThrowsError(try TXTChapterScanner.scan(text, rule: .chinese, cancellation: cancellation)) { error in
            XCTAssertTrue(error is CancellationError)
        }
        let mapCancellation = TXTScanCancellation()
        let data = Data(("标题\na" + String(repeating: "😀", count: 200_000)).utf8)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { mapCancellation.cancel() }
        XCTAssertThrowsError(try TXTSourceMap(data: data, chapter: ChapterMeta(index: 0, title: "标题", byteLength: data.count), rules: [], bookTitle: "书", scriptMode: .original, cancellation: mapCancellation)) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor func testNormalBookmarkAndReadingProgressUseRenderedUTF16AtRepeatedBodyOccurrence() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        let note = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "重复😀", content: "批注气泡")
        fixture.context.insert(note)
        try fixture.context.save()
        let oldMap = try TXTSourceMap(data: fixture.data, chapter: ChapterMeta(index: 0, title: "正文", byteLength: fixture.data.count), rules: [], bookTitle: fixture.book.title, scriptMode: .original)
        let snapshot = try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings)
        let rendered = TXTRepairPreview.render(oldMap, counts: [3: 1], snapshot: snapshot)
        let offset = try XCTUnwrap(ChapterBodyText.renderedOffset(for: ChapterBodyPosition(paragraphIndex: 3, localUTF16Offset: 2), in: rendered))
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: offset, excerpt: "第二次😀", book: fixture.book, positionKind: .textUTF16)
        fixture.context.insert(mark)
        fixture.book.currentCharOffset = offset
        try fixture.context.save()
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertTrue(preview.canApply)
        let expected = try XCTUnwrap(ChapterBodyText.renderedOffset(for: ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 2), in: XCTUnwrap(preview.renderedChapter(1))))
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(mark.chapterIndex, 1)
        XCTAssertEqual(mark.charOffset, expected)
        XCTAssertEqual(fixture.book.currentChapterIndex, 1)
        XCTAssertEqual(fixture.book.currentCharOffset, expected)
        XCTAssertEqual(note.paragraphIndex, 0)
    }

    func testSourceMapTracksTrimEmptyLinesEmojiReplacementAndConversionAtSecondOccurrence() throws {
        let data = Data("第一章 标题\n\n  水印甲😀體  \n\n　水印甲😀體\n尾声".utf8)
        let chapter = ChapterMeta(index: 0, title: "第一章 标题", byteLength: data.count)
        let rules = [ReplaceRuleSnapshot(name: "净化", pattern: "水印", replacement: "", isRegex: false, isEnabled: true, scope: "")]
        let map = try TXTSourceMap(data: data, chapter: chapter, rules: rules, bookTitle: "书", scriptMode: .simplified)
        XCTAssertEqual(map.text, "甲😀体\n甲😀体\n尾声")
        let second = try XCTUnwrap(map.anchor(paragraphIndex: 1, kind: .textUTF16))
        XCTAssertEqual(second.absoluteUTF8, 49)
        XCTAssertEqual(map.position(for: second), ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: 0))
        let afterEmoji = try XCTUnwrap(map.anchor(bodyUTF16Offset: 8))
        XCTAssertEqual(afterEmoji.absoluteUTF8, 56)
        XCTAssertEqual(map.position(for: afterEmoji)?.paragraphIndex, 1)
    }

    func testSourceMapTailIsAfterLastScalarAndGeneratedReplacementNeedsConfirmation() throws {
        let data = Data("标题\n甲😀\n乙".utf8)
        let chapter = ChapterMeta(index: 0, title: "标题", byteLength: data.count)
        let map = try TXTSourceMap(data: data, chapter: chapter, rules: [], bookTitle: "书", scriptMode: .original)
        let tail = try XCTUnwrap(map.anchor(bodyUTF16Offset: map.text.utf16.count))
        XCTAssertEqual(map.position(for: tail), ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: 1))
        let generated = try TXTSourceMap(data: data, chapter: chapter, rules: [ReplaceRuleSnapshot(name: "替换", pattern: "甲😀", replacement: "新增段落内容", isRegex: false, isEnabled: true, scope: "")], bookTitle: "书", scriptMode: .original)
        XCTAssertNil(generated.anchor(bodyUTF16Offset: 2), "Generated output has no unique inverse source character")
    }

    @MainActor func testFullyReplacedParagraphCanBeExplicitlyResolvedInNewDirectory() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        fixture.context.insert(ReplaceRule(name: "净化替换", pattern: "重复😀", replacement: "全新正文", isRegex: false))
        let note = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "全新正文", content: "仍需保留")
        fixture.context.insert(note)
        try fixture.context.save()
        var preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        let issue = try XCTUnwrap(preview.issues.first(where: { $0.record.recordID == note.id }))
        let candidate = try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .textUTF16).first)
        preview.resolve(issue.id, with: candidate.anchor)
        XCTAssertTrue(preview.canApply)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(note.chapterIndex, 1)
        XCTAssertEqual(note.paragraphIndex, 0)
        XCTAssertEqual(note.content, "仍需保留")
    }

    @MainActor func testMergingChaptersKeepsChapterReviewAtOriginalChapterStart() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        fixture.book.chapters.forEach { fixture.context.delete($0) }
        fixture.book.chapters = []
        fixture.context.insert(Chapter(index: 0, title: "Part A", byteLength: 18, book: fixture.book))
        fixture.context.insert(Chapter(index: 1, title: "Part B", byteOffset: 18, byteLength: fixture.data.count - 18, book: fixture.book))
        fixture.book.totalChapters = 2
        let note = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 1, paragraphIndex: -1, content: "原 B 的章评")
        fixture.context.insert(note)
        try fixture.context.save()
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .automatic, storageRoot: fixture.root)
        XCTAssertTrue(preview.canApply)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(fixture.book.totalChapters, 1)
        XCTAssertEqual(note.chapterIndex, 0)
        XCTAssertEqual(note.paragraphIndex, -1)
        XCTAssertEqual(note.content, "原 B 的章评")
    }

    @MainActor func testSplitRelocatesRepeatedParagraphNotesAndTTSWithoutChangingRecordIdentity() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        let note = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "重复😀", content: "第二次出现", highlightColorHex: "#B83D2B", createdAt: Date(timeIntervalSince1970: 1234))
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: 4, excerpt: "声音标记", book: fixture.book, positionKind: .ttsParagraph)
        fixture.context.insert(note)
        fixture.context.insert(mark)
        try fixture.context.save()
        let noteID = note.id
        let markID = mark.id
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertTrue(preview.issues.isEmpty)
        XCTAssertEqual(fixture.book.totalChapters, 1, "Preview must be read only")
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(fixture.book.sortedChapters.map(\.title), ["Part A", "Part B"])
        XCTAssertEqual(note.id, noteID)
        XCTAssertEqual(note.chapterIndex, 1)
        XCTAssertEqual(note.paragraphIndex, 0)
        XCTAssertEqual(note.content, "第二次出现")
        XCTAssertEqual(note.highlightColorHex, "#B83D2B")
        XCTAssertEqual(note.createdAt, Date(timeIntervalSince1970: 1234))
        XCTAssertEqual(mark.id, markID)
        XCTAssertEqual(mark.chapterIndex, 1)
        XCTAssertEqual(mark.charOffset, 1, "TTS chunk zero is the chapter title")
        XCTAssertEqual(mark.positionKind, .ttsParagraph)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.data)
        let refreshed = try await LocalTXTProvider(storageRoot: fixture.root).fetchChapters(for: BookDescriptor(book: fixture.book))
        XCTAssertEqual(refreshed.map(\.title), ["Part A", "Part B"])
    }

    @MainActor func testUnknownLegacyBookmarkRequiresExplicitResolutionAndKeepsChapterReviewSemantics() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: 1, excerpt: "旧摘录", note: "旧备注", book: fixture.book)
        let review = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: -1, content: "章评")
        fixture.context.insert(mark)
        fixture.context.insert(review)
        try fixture.context.save()
        var preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertFalse(preview.canApply)
        let issue = try XCTUnwrap(preview.issues.first)
        XCTAssertEqual(issue.record.excerpt, "旧摘录")
        XCTAssertEqual(issue.record.note, "旧备注")
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        let candidate = try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .textUTF16).first)
        preview.resolve(issue.id, with: candidate.anchor)
        XCTAssertTrue(preview.canApply)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(mark.chapterIndex, 1)
        XCTAssertEqual(mark.positionKind, .textUTF16)
        XCTAssertEqual(review.paragraphIndex, -1)
        XCTAssertEqual(review.chapterIndex, 0)
    }

    @MainActor func testPreviewRejectsChangedMarksRulesSettingsAndFile() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        fixture.book.currentCharOffset = 3
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        fixture.book.currentCharOffset = 0
        fixture.settings.chineseScriptMode = .traditional
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        fixture.settings.chineseScriptMode = .original
        fixture.context.insert(ReplaceRule(name: "改变定位", pattern: "重复", replacement: "新文", isRegex: false))
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        try (fixture.data + Data("变化".utf8)).write(to: fixture.file)
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        XCTAssertEqual(fixture.book.sortedChapters.map(\.title), ["正文"])
    }

    @MainActor func testFailedSaveRollsBackDirectoryRuleAndAllPositions() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        let oldIDs = fixture.book.sortedChapters.map(\.id)
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        enum DiskFailure: Error { case full }
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root, save: { _ in throw DiskFailure.full }))
        XCTAssertEqual(fixture.book.sortedChapters.map(\.id), oldIDs)
        XCTAssertEqual(fixture.book.totalChapters, 1)
        XCTAssertNil(fixture.book.txtChapterConfigurationData)
        XCTAssertEqual(fixture.book.currentChapterIndex, 0)
        XCTAssertEqual(fixture.book.currentCharOffset, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.data)
    }

    @MainActor func testLateOldChapterCompletionCannotOverwriteRepairedReader() async throws {
        let fixture = try RepairFixture()
        defer { fixture.cleanup() }
        var completion: CheckedContinuation<ParsedStructuredChapter, Never>?
        var requests = 0
        let reader = ReaderViewModel(book: fixture.book, modelContext: fixture.context, settings: fixture.settings, chapterResolver: { _ in
            requests += 1
            if requests == 1 { return await withCheckedContinuation { completion = $0 } }
            return ParsedStructuredChapter(plainText: "新目录正文", comments: .empty)
        })
        defer { reader.invalidateTXTDirectory() }
        let oldTask = Task { await reader.loadChapter(at: 0) }
        for _ in 0..<100 where completion == nil { await Task.yield() }
        XCTAssertNotNil(completion)
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        completion?.resume(returning: ParsedStructuredChapter(plainText: "迟到的旧正文", comments: .empty))
        _ = await oldTask.value
        for _ in 0..<100 where reader.currentChapterText.isEmpty { await Task.yield() }
        XCTAssertEqual(reader.chapters.map(\.title), ["Part A", "Part B"])
        XCTAssertEqual(reader.currentChapterText, "新目录正文")
    }

    @MainActor func testNewChapterPurificationRequiresVisibleResolutionForTypedBookmarkAndProgress() async throws {
        let fixture = try RepairFixture(text: "Part A\nkeep\nPart B\ntarget")
        defer { fixture.cleanup() }
        fixture.context.insert(ReplaceRule(name: "新章上下文净化", pattern: #"\Atarget\z"#, replacement: "全新正文", isRegex: true))
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: 24, excerpt: "target", note: "保留备注",
            createdAt: Date(timeIntervalSince1970: 1234), book: fixture.book, positionKind: .textUTF16)
        fixture.context.insert(mark)
        fixture.book.currentCharOffset = 24
        try fixture.context.save()
        let before = try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings)
        var preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertEqual(preview.sourceMaps[1]?.text, "全新正文")
        XCTAssertEqual(Set(preview.issues.map(\.record.id)), ["progress", "bookmark:" + mark.id.uuidString])
        XCTAssertEqual(preview.unresolvedCount, 2)
        XCTAssertFalse(preview.canApply)
        for record in preview.records { XCTAssertNil(preview.destination(record)) }
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        XCTAssertEqual(try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings), before)

        let target = try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .textUTF16).first)
        preview.resolve("progress", with: TXTSourceAnchor(absoluteUTF8: 21, positionKind: .textUTF16))
        preview.resolve("progress", with: try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .ttsParagraph).first).anchor)
        XCTAssertEqual(preview.unresolvedCount, 2, "Neither a missing source character nor a TTS target is valid reading progress")
        preview.resolve("progress", with: target.anchor)
        XCTAssertEqual(preview.unresolvedCount, 1)
        XCTAssertFalse(preview.canApply)
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        XCTAssertEqual(try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings), before)
        preview.resolve("bookmark:" + mark.id.uuidString, with: target.anchor)
        XCTAssertTrue(preview.canApply)
        XCTAssertEqual(preview.unresolvedCount, 0)
        let rendered = try XCTUnwrap(preview.renderedChapter(1))
        let expectedOffset = (rendered.string as NSString).range(of: "全新正文").location
        XCTAssertNotEqual(expectedOffset, NSNotFound)
        XCTAssertGreaterThan(expectedOffset, 0, "This is an explicit body choice, not a chapter-title fallback")
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(fixture.book.currentChapterIndex, 1)
        XCTAssertEqual(fixture.book.currentCharOffset, expectedOffset)
        XCTAssertEqual(mark.chapterIndex, 1)
        XCTAssertEqual(mark.charOffset, expectedOffset)
        XCTAssertEqual(mark.positionKind, .textUTF16)
        XCTAssertEqual(mark.id, before.records.first(where: { $0.kind == .bookmark })?.recordID)
        XCTAssertEqual(mark.excerpt, "target")
        XCTAssertEqual(mark.note, "保留备注")
        XCTAssertEqual(mark.createdAt, Date(timeIntervalSince1970: 1234))
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.data)
    }

    @MainActor func testNewChapterPurificationRequiresExplicitTTSParagraphDestination() async throws {
        let fixture = try RepairFixture(text: "Part A\nkeep\nPart B\ntarget")
        defer { fixture.cleanup() }
        fixture.context.insert(ReplaceRule(name: "新章上下文净化", pattern: #"\Atarget\z"#, replacement: "全新正文", isRegex: true))
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "正文", charOffset: 4, excerpt: "target", note: "朗读备注",
            createdAt: Date(timeIntervalSince1970: 2345), book: fixture.book, positionKind: .ttsParagraph)
        fixture.context.insert(mark)
        try fixture.context.save()
        let before = try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings)
        var preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        let record = try XCTUnwrap(preview.records.first { $0.recordID == mark.id })
        XCTAssertEqual(preview.issues.map(\.id), [record.id])
        XCTAssertEqual(preview.unresolvedCount, 1)
        XCTAssertFalse(preview.canApply)
        XCTAssertNil(preview.destination(record))
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        XCTAssertEqual(try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings), before)
        preview.resolve(record.id, with: try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .ttsParagraph).first).anchor)
        XCTAssertTrue(preview.canApply)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(mark.chapterIndex, 1)
        XCTAssertEqual(mark.charOffset, 1, "The confirmed first body paragraph follows the TTS title")
        XCTAssertEqual(mark.positionKind, .ttsParagraph)
        XCTAssertEqual(mark.id, record.recordID)
        XCTAssertEqual(mark.excerpt, "target")
        XCTAssertEqual(mark.note, "朗读备注")
        XCTAssertEqual(mark.createdAt, Date(timeIntervalSince1970: 2345))
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.data)
    }

    @MainActor func testNewChapterPurificationExposesParagraphNotesAndPreservesConfirmedNotesAndChapterReview() async throws {
        let fixture = try RepairFixture(text: "Part A\nkeep\nPart B\ntarget")
        defer { fixture.cleanup() }
        fixture.context.insert(ReplaceRule(name: "新章上下文净化", pattern: #"\Atarget\z"#, replacement: "全新正文", isRegex: true))
        let notes = [
            LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "target", content: "划线批注", highlightColorHex: "#B83D2B", createdAt: Date(timeIntervalSince1970: 3456)),
            LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: 3, paragraphExcerpt: "target", content: "段评", createdAt: Date(timeIntervalSince1970: 4567))
        ]
        let review = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 0, paragraphIndex: -1, content: "保持整章语义")
        (notes + [review]).forEach { fixture.context.insert($0) }
        try fixture.context.save()
        let before = try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings)
        var preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertEqual(Set(preview.issues.compactMap { $0.record.recordID }), Set(notes.map(\.id)))
        XCTAssertEqual(preview.unresolvedCount, 2)
        XCTAssertFalse(preview.canApply)
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root))
        XCTAssertEqual(try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings), before)
        for (index, note) in notes.enumerated() {
            let record = try XCTUnwrap(preview.records.first { $0.recordID == note.id })
            XCTAssertNil(preview.destination(record))
            preview.resolve(record.id, with: try XCTUnwrap(preview.manualCandidates(chapterIndex: 1, positionKind: .textUTF16).first).anchor)
            XCTAssertEqual(preview.unresolvedCount, 1 - index)
        }
        XCTAssertTrue(preview.canApply)
        enum DiskFailure: Error { case full }
        XCTAssertThrowsError(try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root, save: { _ in throw DiskFailure.full }))
        XCTAssertEqual(try TXTRepairSnapshot(book: fixture.book, context: fixture.context, settings: fixture.settings), before)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        for note in notes {
            let original = try XCTUnwrap(before.records.first { $0.recordID == note.id })
            XCTAssertEqual(note.chapterIndex, 1)
            XCTAssertEqual(note.paragraphIndex, 0)
            XCTAssertEqual(note.paragraphExcerpt, original.excerpt)
            XCTAssertEqual(note.content, original.note)
            XCTAssertEqual(note.highlightColorHex, original.color)
            XCTAssertEqual(note.createdAt, original.createdAt)
        }
        XCTAssertEqual(review.paragraphIndex, -1)
        XCTAssertEqual(review.chapterIndex, 0)
        XCTAssertEqual(review.content, "保持整章语义")
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.data)
    }

    @MainActor func testTrueTitleAndChapterReviewRemainValidWhenNewBodyHasNoProvenance() async throws {
        let fixture = try RepairFixture(text: "Part A\nkeep\nPart B\ntarget")
        defer { fixture.cleanup() }
        fixture.book.chapters.forEach { fixture.context.delete($0) }
        fixture.book.chapters = []
        fixture.context.insert(Chapter(index: 0, title: "Part A", byteLength: 12, book: fixture.book))
        fixture.context.insert(Chapter(index: 1, title: "Part B", byteOffset: 12, byteLength: 13, book: fixture.book))
        fixture.book.totalChapters = 2
        fixture.book.currentChapterIndex = 1
        let textTitle = Bookmark(chapterIndex: 1, chapterTitle: "Part B", charOffset: 0, excerpt: "", book: fixture.book, positionKind: .textUTF16)
        let ttsTitle = Bookmark(chapterIndex: 1, chapterTitle: "Part B", charOffset: 0, excerpt: "", book: fixture.book, positionKind: .ttsParagraph)
        let review = LocalReaderNote(bookID: fixture.book.id, chapterIndex: 1, paragraphIndex: -1, content: "新章章评")
        fixture.context.insert(textTitle)
        fixture.context.insert(ttsTitle)
        fixture.context.insert(review)
        fixture.context.insert(ReplaceRule(name: "净化", pattern: #"\Atarget\z"#, replacement: "全新正文", isRegex: true))
        try fixture.context.save()
        let preview = try await TXTTOCRepair.preview(book: fixture.book, context: fixture.context, settings: fixture.settings, rule: .custom("^Part [AB]$"), storageRoot: fixture.root)
        XCTAssertTrue(preview.issues.isEmpty)
        XCTAssertEqual(preview.unresolvedCount, 0)
        XCTAssertTrue(preview.canApply)
        try TXTTOCRepair.apply(preview, to: fixture.book, context: fixture.context, settings: fixture.settings, storageRoot: fixture.root)
        XCTAssertEqual(textTitle.charOffset, 0)
        XCTAssertEqual(ttsTitle.charOffset, 0)
        XCTAssertEqual(textTitle.chapterIndex, 1)
        XCTAssertEqual(ttsTitle.chapterIndex, 1)
        XCTAssertEqual(fixture.book.currentChapterIndex, 1)
        XCTAssertEqual(fixture.book.currentCharOffset, 0)
        XCTAssertEqual(review.chapterIndex, 1)
        XCTAssertEqual(review.paragraphIndex, -1)
    }

    func testRemovedOrGeneratedSourceCannotFallForwardToAnotherBodyCharacter() throws {
        let data = Data("标题\ntarget\nlater".utf8)
        let chapter = ChapterMeta(index: 0, title: "标题", byteLength: data.count)
        for replacement in ["", "全新正文\n"] {
            let map = try TXTSourceMap(data: data, chapter: chapter, rules: [ReplaceRuleSnapshot(name: "净化", pattern: "target\n", replacement: replacement, isRegex: false, isEnabled: true, scope: "")], bookTitle: "书", scriptMode: .original)
            XCTAssertNil(map.position(for: TXTSourceAnchor(absoluteUTF8: 7, positionKind: .textUTF16)))
            XCTAssertNil(map.position(for: TXTSourceAnchor(absoluteUTF8: 9, positionKind: .ttsParagraph)))
        }
    }

    func testRemovedSuffixStartIsNotMistakenForAnExplicitBodyEndBoundary() throws {
        let data = Data("标题\nkeeptarget".utf8)
        let chapter = ChapterMeta(index: 0, title: "标题", byteLength: data.count)
        let original = try TXTSourceMap(data: data, chapter: chapter, rules: [], bookTitle: "书", scriptMode: .original)
        let removed = try XCTUnwrap(original.anchor(bodyUTF16Offset: 4))
        let shortened = try TXTSourceMap(data: data, chapter: chapter, rules: [ReplaceRuleSnapshot(name: "移除尾部", pattern: "target", replacement: "", isRegex: false, isEnabled: true, scope: "")], bookTitle: "书", scriptMode: .original)
        XCTAssertNil(shortened.position(for: removed), "The first removed character shares a byte offset with the surviving prefix's end, but it is not a confirmed end boundary")
        let end = try XCTUnwrap(shortened.anchor(bodyUTF16Offset: 4))
        XCTAssertEqual(shortened.position(for: end), ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 4))
        XCTAssertEqual(original.position(for: try XCTUnwrap(original.anchor(bodyUTF16Offset: 10))), ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 10))
    }
}

@MainActor private final class RepairFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "test.toc.repair." + UUID().uuidString
    let data: Data
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let settings: ReaderSettingsStore
    let book = Book(title: "目录修复", sourceType: .localTXT, totalChapters: 1)
    var file: URL { LocalFileStorage.normalizedTXTURL(for: book.id, root: root) }
    init(text: String = "Part A\n重复😀\nPart B\n重复😀\n") throws {
        data = Data(text.utf8)
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, ReplaceRule.self, ReadingSession.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        settings = ReaderSettingsStore(defaults: UserDefaults(suiteName: suite)!)
        _ = try LocalFileStorage.bookDirectory(for: book.id, root: root)
        try data.write(to: file)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "正文", byteOffset: 0, byteLength: data.count, book: book))
        try context.save()
    }
    func cleanup() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}
