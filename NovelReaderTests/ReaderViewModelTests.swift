import Foundation
import SwiftData
import Testing
@testable import NovelReader

@MainActor
struct ReaderViewModelTests {
    @Test(arguments: [false, true])
    func openingSentenceSurvivesLoadingWithCommentsSearchAndCompletePagination(hasDuplicateHeading: Bool) async throws {
        let title = "第一章 风雪夜归人"
        let body = "风雪夜归人。\n" + String(repeating: "长夜的灯火映着书页，读者继续翻阅下一段正文。\n", count: 60) + "😀完整尾文 TARGET"
        let raw = (hasDuplicateHeading ? title + "\n" : "") + body
        let shift = hasDuplicateHeading ? 1 : 0
        let fixture = try ReaderFixture { _ in
            ParsedStructuredChapter(plainText: raw, comments: ChapterCommentsBundle(anchors: [
                CommentAnchor(id: "opening", paragraphIndex: shift, kind: .paragraph, count: 2, previewText: "开篇"),
                CommentAnchor(id: "tail", paragraphIndex: 61 + shift, kind: .paragraph, count: 3, previewText: "尾文")
            ]))
        }
        defer { fixture.cleanDefaults() }
        fixture.vm.chapters[0].title = title
        await fixture.vm.loadChapter(at: 0)
        #expect(fixture.vm.errorMessage == nil)
        #expect(fixture.vm.currentChapterText == body)
        #expect(fixture.vm.chapterComments.anchor(withID: "opening")?.paragraphIndex == 0)
        #expect(fixture.vm.chapterComments.anchor(withID: "tail")?.paragraphIndex == 61)

        let attributed = fixture.vm.fullAttributedText
        let openingOffset = (attributed.string as NSString).range(of: "风雪夜归人。").location
        #expect(openingOffset != NSNotFound)
        if openingOffset != NSNotFound {
            #expect(attributed.attribute(.novelParagraphIndex, at: openingOffset, effectiveRange: nil) as? Int == 0)
        }
        var textBeforeComment: [String: String] = [:]
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            if let id = attributes[.novelCommentAnchorID] as? String {
                textBeforeComment[id] = (attributed.string as NSString).substring(to: range.location)
            }
        }
        #expect(textBeforeComment["opening"]?.hasSuffix("风雪夜归人。") == true)
        #expect(textBeforeComment["tail"]?.hasSuffix("😀完整尾文 TARGET") == true)
        #expect(fixture.vm.pageSlices.count > 1)
        let reassembled = fixture.vm.pageSlices.map { attributed.attributedSubstring(from: $0.range).string }.joined()
        #expect(reassembled == attributed.string)
        #expect(reassembled.contains("风雪夜归人。"))
        #expect(reassembled.contains("😀完整尾文 TARGET"))
        #expect(fixture.vm.pageSlices.last.map { NSMaxRange($0.range) } == attributed.length)

        let openingMatch = try #require(ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: title, content: raw, needle: "风雪夜归人").first)
        #expect(openingMatch.bodyParagraphIndex == 0)
        #expect(openingMatch.localHitRange == NSRange(location: 0, length: 5))
        await fixture.vm.loadSearchMatch(openingMatch)
        #expect(fixture.vm.currentPageIndex == 0)

        let tailMatch = try #require(ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: title, content: raw, needle: "完整尾文").first)
        #expect(tailMatch.bodyParagraphIndex == 61)
        #expect(tailMatch.localHitRange == NSRange(location: 2, length: 4))
        let tailOffset = (fixture.vm.fullAttributedText.string as NSString).range(of: "完整尾文 TARGET").location
        let tailPage = TextPaginator.pageIndex(forCharOffset: tailOffset, in: fixture.vm.pageSlices)
        #expect(tailPage > 0)
        await fixture.vm.loadSearchMatch(tailMatch)
        #expect(fixture.vm.currentPageIndex == tailPage)
        #expect(fixture.vm.book.currentCharOffset == fixture.vm.pageSlices[tailPage].range.location)
    }

    @Test(arguments: [false, true])
    func cachedAdjacentPreviewKeepsTheOpeningSentence(hasDuplicateHeading: Bool) async throws {
        let fixture = try ReaderFixture { _ in ReaderFixture.content("Current") }
        defer { fixture.cleanDefaults() }
        let title = "第一章 风雪夜归人"
        fixture.vm.chapters[1].title = title
        fixture.vm.chapters[1].cachedContent = (hasDuplicateHeading ? title + "\n" : "") + "风雪夜归人。\n第二段正文。"
        await fixture.vm.loadChapter(at: 0)
        for _ in 0..<500 {
            if fixture.vm.nextChapterFirstPage != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let preview = try #require(fixture.vm.nextChapterFirstPage)
        let opening = (preview.pageAttributedText.string as NSString).range(of: "风雪夜归人。")
        #expect(opening.location != NSNotFound)
        if opening.location != NSNotFound {
            #expect(preview.pageAttributedText.attribute(.novelParagraphIndex, at: opening.location, effectiveRange: nil) as? Int == 0)
        }
        #expect(preview.pageAttributedText.string.contains("第二段正文。"))
    }

    @Test func firstLocalNotesSaveThroughTheCommentSheetSubmissionEntry() async throws {
        for source in [BookSourceType.localTXT, .localEPUB] {
            for paragraphIndex in [-1, 0] {
                let fixture = try ReaderFixture(sourceType: source, includeInitialNote: false) { _ in
                    ParsedStructuredChapter(plainText: "第一段正文。\n第二段正文。", comments: .empty)
                }
                defer { fixture.cleanDefaults() }
                await fixture.vm.loadChapter(at: 0)
                #expect(fixture.vm.chapterComments.anchors.isEmpty)
                let anchor = paragraphIndex == -1 ? fixture.vm.chapterCommentAnchor()
                    : fixture.vm.paragraphCommentAnchor(for: 0, paragraphText: "第一段正文。")
                let selection = fixture.vm.commentSelection(for: anchor)
                #expect(fixture.vm.commentAnchor(for: selection)?.paragraphIndex == paragraphIndex)
                fixture.vm.submitLocalNote("  首次批注  ", for: selection)
                let saved = try fixture.context.fetch(FetchDescriptor<LocalReaderNote>())
                #expect(saved.count == 1)
                #expect(saved.first?.chapterIndex == 0)
                #expect(saved.first?.paragraphIndex == paragraphIndex)
                #expect(saved.first?.content == "首次批注")
                #expect(fixture.vm.commentAnchor(for: selection)?.count == 1)
                await fixture.vm.loadChapter(at: 0)
                #expect(fixture.vm.localNotes(for: paragraphIndex).map(\.content) == ["首次批注"])
            }
        }
    }

    @Test func oldCommentSheetCannotWriteToAnotherChapterOrAfterReturning() async throws {
        let fixture = try ReaderFixture { _ in
            ParsedStructuredChapter(plainText: "第一段正文。", comments: .empty)
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let selection = fixture.vm.commentSelection(for: fixture.vm.paragraphCommentAnchor(for: 0, paragraphText: "第一段正文。"))
        await fixture.vm.loadChapter(at: 1)
        fixture.vm.addLocalNote(paragraphIndex: 0, excerpt: "新章节", content: "B 的批注")
        #expect(fixture.vm.commentAnchor(for: selection) == nil)
        fixture.vm.submitLocalNote("旧 sheet 的迟到提交", for: selection)
        #expect(fixture.vm.localNotes(for: 0).map(\.content) == ["B 的批注"])
        await fixture.vm.loadChapter(at: 0)
        #expect(fixture.vm.commentAnchor(for: selection) == nil)
        fixture.vm.submitLocalNote("返回 A 后的旧提交", for: selection)
        #expect(fixture.vm.localNotes(for: 0).map(\.content) == ["Original note"])
        #expect(try fixture.context.fetchCount(FetchDescriptor<LocalReaderNote>()) == 2)
    }

    @Test func searchSkipsMatchingTitleAndCommentBeforeItsBodyHit() async throws {
        let body = "春天\n" + String(repeating: "前面的正文没有目标词，翻过这些书页才能到达命中段。\n", count: 60) + "春天正文 TARGET"
        let fixture = try ReaderFixture { _ in
            ParsedStructuredChapter(plainText: body, comments: ChapterCommentsBundle(anchors: [CommentAnchor(id: "god", paragraphIndex: 0, kind: .godComment, count: 1, previewText: "春天评论")]))
        }
        defer { fixture.cleanDefaults() }
        fixture.vm.chapters[0].title = "春天"
        await fixture.vm.loadChapter(at: 0)
        let bodyOffset = (fixture.vm.fullAttributedText.string as NSString).range(of: "春天正文 TARGET").location
        let targetPage = TextPaginator.pageIndex(forCharOffset: bodyOffset, in: fixture.vm.pageSlices)
        #expect(targetPage > 0)
        let match = try #require(ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: "春天", content: body, needle: "春天").first)
        #expect(match.bodyParagraphIndex == 60)
        await fixture.vm.loadSearchMatch(match)
        #expect(fixture.vm.currentPageIndex == targetPage)
        #expect(fixture.vm.book.currentCharOffset == fixture.vm.pageSlices[targetPage].range.location)
    }

    @Test func failedSearchChapterDoesNotMoveThePreviouslyDisplayedPage() async throws {
        let body = String(repeating: "旧章节前面的正文。\n", count: 60) + "春天在旧章节末尾"
        let fixture = try ReaderFixture { chapter in
            if chapter.index == 2 { throw ReaderFixtureError.unavailable }
            return ParsedStructuredChapter(plainText: body, comments: .empty)
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let committed = CommittedReaderState(fixture.vm)
        let match = try #require(ChapterBodyText.searchMatches(chapterIndex: 2, chapterTitle: "Chapter 2", content: body, needle: "春天").first)
        await fixture.vm.loadSearchMatch(match)
        committed.expectUnchanged(fixture.vm)
    }

    @Test func lateSearchResultCannotRepositionANewerCommittedChapter() async throws {
        let gate = ReaderChapterGate()
        let body = String(repeating: "搜索章节的前文。\n", count: 60) + "春天 SEARCH"
        let fixture = try ReaderFixture { chapter in
            chapter.index == 1 ? try await gate.resolve() : ReaderFixture.content(chapter.index == 0 ? "A" : "C")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let match = try #require(ChapterBodyText.searchMatches(chapterIndex: 1, chapterTitle: "Chapter 1", content: body, needle: "春天").first)
        let pending = Task { await fixture.vm.loadSearchMatch(match) }
        await gate.waitUntilRequested()
        await fixture.vm.loadChapter(at: 2)
        let committed = CommittedReaderState(fixture.vm)
        gate.finish(ParsedStructuredChapter(plainText: body, comments: .empty))
        await pending.value
        committed.expectUnchanged(fixture.vm)
    }

    @Test func cancelledSearchCannotRepositionTheCommittedChapter() async throws {
        let gate = ReaderChapterGate()
        let fixture = try ReaderFixture { chapter in
            chapter.index == 1 ? try await gate.resolve() : ReaderFixture.content("A")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let committed = CommittedReaderState(fixture.vm)
        let body = "春天 SEARCH"
        let match = try #require(ChapterBodyText.searchMatches(chapterIndex: 1, chapterTitle: "Chapter 1", content: body, needle: "春天").first)
        let pending = Task { await fixture.vm.loadSearchMatch(match) }
        await gate.waitUntilRequested()
        pending.cancel()
        gate.finish(ParsedStructuredChapter(plainText: body, comments: .empty))
        await pending.value
        committed.expectUnchanged(fixture.vm)
        #expect(!fixture.vm.isLoading)
        #expect(fixture.vm.errorMessage == nil)
    }

    @Test func failedCandidatePaginationPreservesTheCommittedChapter() async throws {
        let fixture = try ReaderFixture { chapter in ReaderFixture.content(chapter.index == 0 ? "A" : "B") }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let committed = CommittedReaderState(fixture.vm)
        fixture.vm.viewportSize = CGSize(width: 320, height: 0)
        await fixture.vm.loadChapter(at: 1)
        committed.expectUnchanged(fixture.vm)
        #expect(fixture.vm.errorMessage != nil)
        #expect(!fixture.vm.isLoading)
    }

    @Test func paginationRecoveryClearsOnlyItsOwnErrorAndRestoresSaving() async throws {
        let fixture = try ReaderFixture { chapter in
            if chapter.index == 2 { throw ReaderFixtureError.unavailable }
            return ReaderFixture.content("A")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let committed = CommittedReaderState(fixture.vm)
        fixture.vm.viewportSize = CGSize(width: 320, height: 0)
        fixture.vm.repaginate(preservingOffset: true)
        committed.expectUnchanged(fixture.vm)
        #expect(fixture.vm.errorMessage != nil)
        fixture.vm.viewportSize = CGSize(width: 320, height: 480)
        fixture.vm.repaginate(preservingOffset: true)
        #expect(fixture.vm.errorMessage == nil)
        fixture.vm.handlePageChanged(to: 1)
        #expect(fixture.vm.book.currentCharOffset == fixture.vm.pageSlices[1].range.location)
        await fixture.vm.loadChapter(at: 2)
        let chapterError = fixture.vm.errorMessage
        #expect(chapterError != nil)
        fixture.vm.repaginate(preservingOffset: true)
        #expect(fixture.vm.errorMessage == chapterError)
    }

    @Test func failedNewerRequestAndLateOlderRequestPreserveLastCommittedChapter() async throws {
        let gate = ReaderChapterGate()
        let fixture = try ReaderFixture { chapter in
            if chapter.index == 1 { return try await gate.resolve() }
            if chapter.index == 2 { throw ReaderFixtureError.unavailable }
            return ReaderFixture.content("A")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        #expect(fixture.vm.pageSlices.count > 1)
        fixture.vm.handlePageChanged(to: 1)
        let committed = CommittedReaderState(fixture.vm)
        let pending = Task { await fixture.vm.loadChapter(at: 1, targetCharOffset: 200, jumpToLastPage: true) }
        await gate.waitUntilRequested()
        committed.expectUnchanged(fixture.vm)
        await fixture.vm.loadChapter(at: 2)
        #expect(fixture.vm.errorMessage != nil)
        committed.expectUnchanged(fixture.vm)
        gate.finish(ReaderFixture.content("Late B"))
        _ = await pending.value
        committed.expectUnchanged(fixture.vm)
        #expect(!fixture.vm.isLoading)
        let savedOffset = fixture.vm.book.currentCharOffset
        fixture.vm.handlePageChanged(to: 0)
        #expect(fixture.vm.book.currentCharOffset == savedOffset)
    }

    @Test func onlyNewestSuccessfulChapterCommitsWhenRequestsFinishOutOfOrder() async throws {
        let gate = ReaderChapterGate()
        let fixture = try ReaderFixture { chapter in
            if chapter.index == 1 { return try await gate.resolve() }
            return ReaderFixture.content(chapter.index == 0 ? "A" : "C")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let pending = Task { await fixture.vm.loadChapter(at: 1) }
        await gate.waitUntilRequested()
        await fixture.vm.loadChapter(at: 2)
        #expect(fixture.vm.currentChapterIndex == 2)
        #expect(fixture.vm.currentChapterText.hasPrefix("C"))
        let committed = CommittedReaderState(fixture.vm)
        gate.finish(ReaderFixture.content("Late B"))
        _ = await pending.value
        committed.expectUnchanged(fixture.vm)
        #expect(fixture.vm.errorMessage == nil)
        #expect(!fixture.vm.isLoading)
    }

    @Test func cancelledResolverCannotCommitAndClearsItsLoadingState() async throws {
        let gate = ReaderChapterGate()
        let fixture = try ReaderFixture { chapter in
            chapter.index == 1 ? try await gate.resolve() : ReaderFixture.content("A")
        }
        defer { fixture.cleanDefaults() }
        await fixture.vm.loadChapter(at: 0)
        let committed = CommittedReaderState(fixture.vm)
        let pending = Task { await fixture.vm.loadChapter(at: 1) }
        await gate.waitUntilRequested()
        pending.cancel()
        gate.finish(ReaderFixture.content("Cancelled B"))
        _ = await pending.value
        committed.expectUnchanged(fixture.vm)
        #expect(!fixture.vm.isLoading)
        #expect(fixture.vm.errorMessage == nil)
        fixture.vm.handlePageChanged(to: 1)
        #expect(fixture.vm.book.currentCharOffset == fixture.vm.pageSlices[1].range.location)
    }

    @Test func successfulMediaHandoffsReleaseTheInFlightSaveGuard() async throws {
        for media in ["https://media.test/episode.mp3", "https://media.test/movie.mp4", "<img src='https://media.test/page.jpg'>"] {
            let fixture = try ReaderFixture(sourceType: .legadoSource) { chapter in
                chapter.index == 0 ? ReaderFixture.content("A") : ParsedStructuredChapter(plainText: media, comments: .empty)
            }
            defer { fixture.cleanDefaults() }
            await fixture.vm.loadChapter(at: 0)
            await fixture.vm.loadChapter(at: 1)
            #expect(fixture.vm.book.currentChapterIndex == 1)
            #expect(fixture.vm.detectedAudioStream != nil || fixture.vm.detectedVideoStream != nil || fixture.vm.detectedMangaImages != nil)
            #expect(!fixture.vm.isLoading)
            fixture.vm.book.currentCharOffset = 999
            fixture.vm.handlePageChanged(to: 0)
            #expect(fixture.vm.book.currentCharOffset == 0)
        }
    }

    @Test func refreshCurrentChapterRecoversFromErrorAndIgnoreCacheBypassesStaleCacheSafely() async throws {
        var attempt = 0
        let fixture = try ReaderFixture(sourceType: .legadoSource) { _ in
            attempt += 1
            if attempt == 1 {
                throw ReaderFixtureError.unavailable
            }
            return ReaderFixture.content("Refreshed")
        }
        defer { fixture.cleanDefaults() }

        await fixture.vm.loadChapter(at: 0)
        #expect(fixture.vm.errorMessage != nil)

        await fixture.vm.refreshCurrentChapter()
        #expect(attempt == 2)
        #expect(fixture.vm.errorMessage == nil)
        #expect(fixture.vm.currentChapterText.contains("Refreshed"))

        // Verify resolveStructuredContent(for:ignoreCache: true) skips stale cachedContent
        // and preserves the existing cache if the fresh source lookup fails.
        let chapter = fixture.vm.chapters[0]
        chapter.cachedContent = "Stale broken body"
        let cached = try await fixture.vm.resolveStructuredContent(for: chapter, ignoreCache: false)
        #expect(cached.plainText == "Stale broken body")
        do {
            _ = try await fixture.vm.resolveStructuredContent(for: chapter, ignoreCache: true)
            Issue.record("Expected ignoreCache=true to bypass cachedContent and fail when source config is absent")
        } catch {
            #expect(chapter.cachedContent == "Stale broken body")
        }
    }
}

private enum ReaderFixtureError: Error { case unavailable }

@MainActor
private final class ReaderFixture {
    let vm: ReaderViewModel
    let context: ModelContext
    private let defaults: UserDefaults
    private let suite = "ReaderViewModelTests.\(UUID().uuidString)"

    init(sourceType: BookSourceType = .localTXT, includeInitialNote: Bool = true, resolver: @escaping @MainActor (Chapter) async throws -> ParsedStructuredChapter) throws {
        defaults = UserDefaults(suiteName: suite)!
        let settings = ReaderSettingsStore(defaults: defaults)
        let container = try ModelContainer(for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        let book = Book(title: "Transaction", sourceType: sourceType, sourceIdentifier: "https://source.test", totalChapters: 3)
        context.insert(book)
        book.chapters = (0..<3).map { Chapter(index: $0, title: "Chapter \($0)", cachedContent: "Cached neighbor", book: book) }
        if includeInitialNote {
            context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, paragraphExcerpt: "A", content: "Original note", bookTitle: book.title, chapterTitle: "Chapter 0"))
        }
        try context.save()
        vm = ReaderViewModel(book: book, modelContext: context, settings: settings, chapterResolver: resolver)
        vm.viewportSize = CGSize(width: 320, height: 480)
    }

    static func content(_ label: String) -> ParsedStructuredChapter {
        ParsedStructuredChapter(plainText: String(repeating: "\(label) 正文落雪无声，灯火映着书页。\n", count: 80), comments: ChapterCommentsBundle(anchors: [CommentAnchor(id: label, paragraphIndex: 1, kind: .godComment, count: 1, previewText: "\(label) comment")]))
    }

    func cleanDefaults() { defaults.removePersistentDomain(forName: suite) }
}

@MainActor
private struct CommittedReaderState {
    let index: Int
    let title: String
    let text: String
    let attributed: NSAttributedString
    let pages: [PageSlice]
    let page: Int
    let offset: Int
    let renderToken: UUID
    let commentIDs: [String]
    let noteIDs: [UUID]
    let savedIndex: Int
    let savedOffset: Int
    let savedDate: Date

    init(_ vm: ReaderViewModel) {
        index = vm.currentChapterIndex; title = vm.currentChapterTitle; text = vm.currentChapterText
        attributed = vm.fullAttributedText.copy() as! NSAttributedString
        pages = vm.pageSlices; page = vm.currentPageIndex; offset = vm.currentCharOffset; renderToken = vm.renderToken
        commentIDs = vm.chapterComments.anchors.map(\.id); noteIDs = vm.currentChapterLocalNotes.map(\.id)
        savedIndex = vm.book.currentChapterIndex; savedOffset = vm.book.currentCharOffset; savedDate = vm.book.lastReadAt
    }

    func expectUnchanged(_ vm: ReaderViewModel, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(vm.currentChapterIndex == index, sourceLocation: sourceLocation)
        #expect(vm.currentChapterTitle == title, sourceLocation: sourceLocation)
        #expect(vm.currentChapterText == text, sourceLocation: sourceLocation)
        #expect(vm.fullAttributedText.isEqual(to: attributed), sourceLocation: sourceLocation)
        #expect(vm.pageSlices == pages, sourceLocation: sourceLocation)
        #expect(vm.currentPageIndex == page, sourceLocation: sourceLocation)
        #expect(vm.currentCharOffset == offset, sourceLocation: sourceLocation)
        #expect(vm.renderToken == renderToken, sourceLocation: sourceLocation)
        #expect(vm.chapterComments.anchors.map(\.id) == commentIDs, sourceLocation: sourceLocation)
        #expect(vm.currentChapterLocalNotes.map(\.id) == noteIDs, sourceLocation: sourceLocation)
        #expect(vm.book.currentChapterIndex == savedIndex, sourceLocation: sourceLocation)
        #expect(vm.book.currentCharOffset == savedOffset, sourceLocation: sourceLocation)
        #expect(vm.book.lastReadAt == savedDate, sourceLocation: sourceLocation)
    }
}

@MainActor
private final class ReaderChapterGate {
    private var continuation: CheckedContinuation<ParsedStructuredChapter, Error>?
    private var requested: CheckedContinuation<Void, Never>?
    private var didRequest = false

    func resolve() async throws -> ParsedStructuredChapter {
        didRequest = true
        requested?.resume(); requested = nil
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func waitUntilRequested() async {
        guard !didRequest else { return }
        await withCheckedContinuation { requested = $0 }
    }

    func finish(_ value: ParsedStructuredChapter) {
        continuation?.resume(returning: value); continuation = nil
    }
}
