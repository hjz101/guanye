import Foundation
import SwiftData
import Testing
@testable import NovelReader

@MainActor
struct ReaderViewModelTests {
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
        await pending.value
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
        await pending.value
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
        await pending.value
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
