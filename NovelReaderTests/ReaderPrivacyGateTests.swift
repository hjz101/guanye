import Foundation
import SwiftData
import Testing
@testable import NovelReader

@MainActor
struct ReaderPrivacyGateTests {
    @Test func privacyLockFlushesConfirmedPageBeforeTheDebounceAndReopensAtThatPage() async throws {
        for useLiveGate in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("privacy-progress-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let fixture = try PrivacyReaderFixture(storageURL: root.appendingPathComponent("reader.store"))
            defer { fixture.cleanup() }
            fixture.book.sourceType = .customAPI
            fixture.settings.pageTurnMode = .cover
            var liveState = (isLocked: false, generation: UInt64(0))
            let body = String(repeating: "已显示的阅读位置必须在隐私锁时保留。\n", count: 500)
            let vm = fixture.makeViewModel(privacyStateProvider: { liveState }) { _ in Self.content(body) }
            await vm.loadInitialChapter()
            vm.preloadTask?.cancel()
            vm.deferIntraChapterPersistence = true
            let page = try #require(vm.pageSlices.indices.last)
            #expect(page > 0)
            vm.handlePageChanged(to: page)
            let offset = vm.currentCharOffset
            #expect(vm.hasPendingProgressSave)
            #expect(fixture.book.currentCharOffset != offset)
            if useLiveGate {
                liveState = (true, 1)
                _ = vm.currentPrivacyGeneration()
            } else {
                vm.setPrivacyLocked(true)
            }
            #expect(!vm.hasPendingProgressSave)
            let freshContext = ModelContext(fixture.context.container)
            let saved = try #require(freshContext.fetch(FetchDescriptor<Book>()).first)
            #expect(saved.currentChapterIndex == 0)
            #expect(saved.currentCharOffset == offset)
            #expect(saved.lastFinishedChapterIndex == 0)
            let reopened = ReaderViewModel(book: saved, modelContext: freshContext, settings: fixture.settings,
                                           chapterResolver: { _ in Self.content(body) })
            await reopened.loadInitialChapter()
            reopened.preloadTask?.cancel()
            #expect(reopened.currentPageIndex == page)
            #expect(reopened.currentCharOffset == offset)
        }
    }

    @Test func privacyLockDoesNotSaveAnUnrenderedOrFailedPosition() throws {
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        let vm = fixture.makeViewModel { _ in Self.content("正文") }
        vm.currentChapterIndex = 2
        vm.currentCharOffset = 999
        vm.hasPendingProgressSave = true
        vm.errorMessage = "加载失败"
        vm.setPrivacyLocked(true)
        #expect(fixture.book.currentChapterIndex == 0)
        #expect(fixture.book.currentCharOffset == 0)
    }

    @Test func privacyLockFlushesLastConfirmedPageWhileAnotherChapterIsLoading() async throws {
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        fixture.settings.pageTurnMode = .cover
        let gate = PrivacyRequestGate<ParsedStructuredChapter>()
        let vm = fixture.makeViewModel { chapter in
            if chapter.index == 1 { return try await gate.resolve() }
            return Self.content(String(repeating: "最后确认的位置来自已显示的这一章。\n", count: 300))
        }
        await vm.loadInitialChapter()
        vm.preloadTask?.cancel()
        vm.deferIntraChapterPersistence = true
        vm.handlePageChanged(to: 1)
        let offset = vm.currentCharOffset
        #expect(offset > 0 && vm.hasPendingProgressSave)
        let pending = Task { await vm.loadChapter(at: 1) }
        await gate.waitUntilRequested()
        vm.setPrivacyLocked(true)
        #expect(fixture.book.currentChapterIndex == 0)
        #expect(fixture.book.currentCharOffset == offset)
        #expect(!vm.hasPendingProgressSave)
        gate.finish(.success(Self.content("尚未显示的下一章")))
        _ = await pending.value
        #expect(fixture.book.currentChapterIndex == 0)
        #expect(fixture.book.currentCharOffset == offset)
    }

    @Test func liveLockAndUnlockInvalidatesAChapterWithoutLeavingTheReaderLocked() async throws {
        let gate = PrivacyRequestGate<ParsedStructuredChapter>()
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        var liveState = (isLocked: false, generation: UInt64(0))
        var requests = 0
        let vm = fixture.makeViewModel(privacyStateProvider: { liveState }) { _ in
            requests += 1
            return requests == 1 ? try await gate.resolve() : Self.content("显式重试后的正文")
        }
        let savedAt = fixture.book.lastReadAt
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        liveState = (true, 1)
        liveState = (false, 1)
        gate.finish(.success(Self.content("锁定周期之前的迟到正文")))
        await pending.value
        #expect(vm.currentChapterText.isEmpty)
        #expect(fixture.book.lastReadAt == savedAt)
        #expect(!vm.isLoading && !vm.isPrivacyLocked)
        #expect(vm.errorMessage == "阅读已暂停，请重试")
        await vm.loadInitialChapter()
        #expect(requests == 2)
        #expect(vm.currentChapterText == "显式重试后的正文")
        #expect(vm.errorMessage == nil)
    }

    @Test func liveLockAndUnlockInvalidatesADirectoryWithoutLeavingTheReaderLocked() async throws {
        let gate = PrivacyRequestGate<[ChapterMeta]>()
        let fixture = try PrivacyReaderFixture(emptyOnline: true)
        defer { fixture.cleanup() }
        var liveState = (isLocked: false, generation: UInt64(0))
        var requests = 0
        var bodyRequests = 0
        let directory = [ChapterMeta(index: 0, title: "显式重试后的目录", url: "retry")]
        let vm = fixture.makeViewModel(chapterListResolver: {
            requests += 1
            return requests == 1 ? try await gate.resolve() : directory
        }, privacyStateProvider: { liveState }) { _ in
            bodyRequests += 1
            return Self.content("显式重试后的正文")
        }
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        liveState = (true, 1)
        liveState = (false, 1)
        gate.finish(.success(directory))
        await pending.value
        #expect(vm.chapters.isEmpty && fixture.book.chapters.isEmpty)
        #expect(try fixture.context.fetchCount(FetchDescriptor<Chapter>()) == 0)
        #expect(fixture.book.totalChapters == 0 && bodyRequests == 0)
        #expect(!vm.isLoading && !vm.isPrivacyLocked)
        #expect(vm.errorMessage == "阅读已暂停，请重试")
        await vm.loadInitialChapter()
        #expect(requests == 2 && bodyRequests == 1)
        #expect(vm.currentChapterText == "显式重试后的正文")
        #expect(vm.errorMessage == nil)
    }

    @Test func liveLockRejectsAChapterBeforeItsEnvironmentUpdateArrives() async throws {
        let gate = PrivacyRequestGate<ParsedStructuredChapter>()
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        final class LockBox: @unchecked Sendable { var locked = false }
        let liveLock = LockBox()
        let vm = fixture.makeViewModel(privacyStateProvider: { (liveLock.locked, liveLock.locked ? 1 : 0) }) { _ in try await gate.resolve() }
        let savedAt = fixture.book.lastReadAt
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        liveLock.locked = true
        gate.finish(.success(Self.content("实时锁定后的迟到正文")))
        await pending.value
        #expect(vm.currentChapterText.isEmpty)
        #expect(fixture.book.lastReadAt == savedAt)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == "阅读已暂停，请重试")
        #expect(vm.isPrivacyLocked)
    }

    @Test func liveLockRejectsAMissingDirectoryBeforeItsEnvironmentUpdateArrives() async throws {
        let gate = PrivacyRequestGate<[ChapterMeta]>()
        let fixture = try PrivacyReaderFixture(emptyOnline: true)
        defer { fixture.cleanup() }
        final class LockBox: @unchecked Sendable { var locked = false }
        let liveLock = LockBox()
        var bodyRequests = 0
        let vm = fixture.makeViewModel(chapterListResolver: { try await gate.resolve() }, privacyStateProvider: { (liveLock.locked, liveLock.locked ? 1 : 0) }) { _ in
            bodyRequests += 1
            return Self.content("不应加载的正文")
        }
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        liveLock.locked = true
        gate.finish(.success([ChapterMeta(index: 0, title: "实时锁定后的目录", url: "late")]))
        await pending.value
        #expect(vm.chapters.isEmpty)
        #expect(fixture.book.chapters.isEmpty)
        #expect(try fixture.context.fetchCount(FetchDescriptor<Chapter>()) == 0)
        #expect(fixture.book.totalChapters == 0)
        #expect(bodyRequests == 0)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == "阅读已暂停，请重试")
    }

    @Test func lockInvalidatesASuspendedChapterEvenAfterUnlock() async throws {
        let gate = PrivacyRequestGate<ParsedStructuredChapter>()
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        let vm = fixture.makeViewModel { chapter in
            chapter.index == 1 ? try await gate.resolve() : Self.content("正文 \(chapter.index)")
        }
        await vm.loadChapter(at: 0)
        let text = vm.currentChapterText
        let token = vm.renderToken
        let savedAt = fixture.book.lastReadAt
        let pending = Task { await vm.loadChapter(at: 1) }
        await gate.waitUntilRequested()
        vm.setPrivacyLocked(true)
        #expect(!vm.isLoading)
        vm.setPrivacyLocked(false)
        gate.finish(.success(Self.content("锁定前的迟到正文")))
        _ = await pending.value
        #expect(vm.currentChapterIndex == 0)
        #expect(vm.currentChapterText == text)
        #expect(vm.renderToken == token)
        #expect(fixture.book.currentChapterIndex == 0)
        #expect(fixture.book.lastReadAt == savedAt)
        #expect(vm.errorMessage == nil)
        await vm.loadChapter(at: 2)
        #expect(vm.currentChapterIndex == 2)
    }

    @Test func missingDirectoryCannotInsertOrBootstrapAfterLockAndUnlock() async throws {
        let gate = PrivacyRequestGate<[ChapterMeta]>()
        let fixture = try PrivacyReaderFixture(emptyOnline: true)
        defer { fixture.cleanup() }
        var listRequests = 0
        var bodyRequests = 0
        let fetched = [ChapterMeta(index: 0, title: "新目录", url: "chapter-0")]
        let vm = fixture.makeViewModel(chapterListResolver: {
            listRequests += 1
            return listRequests == 1 ? try await gate.resolve() : fetched
        }, resolver: { _ in
            bodyRequests += 1
            return Self.content("新正文")
        })
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        vm.setPrivacyLocked(true)
        vm.setPrivacyLocked(false)
        gate.finish(.success(fetched))
        await pending.value
        #expect(vm.chapters.isEmpty)
        #expect(fixture.book.chapters.isEmpty)
        #expect(try fixture.context.fetchCount(FetchDescriptor<Chapter>()) == 0)
        #expect(fixture.book.totalChapters == 0)
        #expect(bodyRequests == 0)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == "阅读已暂停，请重试")
        await vm.loadInitialChapter()
        #expect(listRequests == 2)
        #expect(bodyRequests == 1)
        #expect(vm.currentChapterText == "新正文")
    }

    @Test func lockedEntryPointsDoNotStartRequestsAndUnlockDoesNotResumeThem() async throws {
        let fixture = try PrivacyReaderFixture(emptyOnline: true)
        defer { fixture.cleanup() }
        var requests = 0
        let vm = fixture.makeViewModel(chapterListResolver: {
            requests += 1
            return [ChapterMeta(index: 0, title: "目录", url: "chapter-0")]
        }) { _ in Self.content("正文") }
        vm.setPrivacyLocked(true)
        await vm.loadInitialChapter()
        await vm.refreshTOC()
        vm.startBatchCache(limit: nil)
        #expect(requests == 0)
        #expect(vm.chapters.isEmpty)
        #expect(!vm.isLoading && !vm.isRefreshingTOC && !vm.isBatchCaching)
        vm.setPrivacyLocked(false)
        await Task.yield()
        #expect(requests == 0)
        #expect(vm.currentChapterText.isEmpty)
    }

    @Test func cancelledBootstrapCannotPersistItsDirectoryOrPublishAnError() async throws {
        let gate = PrivacyRequestGate<[ChapterMeta]>()
        let fixture = try PrivacyReaderFixture(emptyOnline: true)
        defer { fixture.cleanup() }
        let vm = fixture.makeViewModel(chapterListResolver: { try await gate.resolve() }) { _ in Self.content("正文") }
        let pending = Task { await vm.loadInitialChapter() }
        await gate.waitUntilRequested()
        pending.cancel()
        gate.finish(.success([ChapterMeta(index: 0, title: "迟到目录", url: "chapter-0")]))
        await pending.value
        #expect(vm.chapters.isEmpty)
        #expect(fixture.book.chapters.isEmpty)
        #expect(try fixture.context.fetchCount(FetchDescriptor<Chapter>()) == 0)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == nil)
    }

    @Test func suspendedRefreshCannotMutateExistingMetadataAfterLock() async throws {
        let gate = PrivacyRequestGate<[ChapterMeta]>()
        let fixture = try PrivacyReaderFixture()
        defer { fixture.cleanup() }
        fixture.book.sourceType = .customAPI
        let originalTitles = fixture.book.sortedChapters.map(\.title)
        let originalCount = fixture.book.totalChapters
        let vm = fixture.makeViewModel(chapterListResolver: { try await gate.resolve() }) { _ in Self.content("正文") }
        let pending = Task { await vm.refreshTOC() }
        await gate.waitUntilRequested()
        vm.setPrivacyLocked(true)
        vm.setPrivacyLocked(false)
        gate.finish(.success([ChapterMeta(index: 0, title: "被锁打断的标题", url: "changed"), ChapterMeta(index: 3, title: "被锁打断的新章", url: "new")]))
        await pending.value
        #expect(fixture.book.sortedChapters.map(\.title) == originalTitles)
        #expect(fixture.book.totalChapters == originalCount)
        #expect(vm.tocRefreshMessage == nil)
        #expect(!vm.isRefreshingTOC)
    }

    private static func content(_ text: String) -> ParsedStructuredChapter {
        ParsedStructuredChapter(plainText: text, comments: .empty)
    }
}

@MainActor
private final class PrivacyReaderFixture {
    let suite = "ReaderPrivacyGateTests." + UUID().uuidString
    let defaults: UserDefaults
    let settings: ReaderSettingsStore
    let context: ModelContext
    let book: Book

    init(emptyOnline: Bool = false, storageURL: URL? = nil) throws {
        defaults = UserDefaults(suiteName: suite)!
        settings = ReaderSettingsStore(defaults: defaults)
        let configuration = storageURL.map { ModelConfiguration(url: $0) } ?? ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self, configurations: configuration)
        context = ModelContext(container)
        context.autosaveEnabled = false
        book = Book(title: "锁屏阅读", sourceType: emptyOnline ? .customAPI : .localTXT, sourceIdentifier: "test-reader", totalChapters: emptyOnline ? 0 : 3, lastReadAt: Date(timeIntervalSince1970: 0))
        context.insert(book)
        book.chapters = emptyOnline ? [] : (0..<3).map { Chapter(index: $0, title: "原始第\($0)章", cachedContent: "相邻缓存", book: book) }
        try context.save()
    }

    func makeViewModel(chapterListResolver: (@MainActor () async throws -> [ChapterMeta])? = nil, privacyStateProvider: (@MainActor () -> (isLocked: Bool, generation: UInt64))? = nil, resolver: @escaping @MainActor (Chapter) async throws -> ParsedStructuredChapter) -> ReaderViewModel {
        ReaderViewModel(book: book, modelContext: context, settings: settings, chapterResolver: resolver, chapterListResolver: chapterListResolver, privacyStateProvider: privacyStateProvider)
    }

    func cleanup() { defaults.removePersistentDomain(forName: suite) }
}

@MainActor
private final class PrivacyRequestGate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var requestWaiter: CheckedContinuation<Void, Never>?
    private var requested = false

    func resolve() async throws -> Value {
        requested = true
        requestWaiter?.resume(); requestWaiter = nil
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func waitUntilRequested() async {
        guard !requested else { return }
        await withCheckedContinuation { requestWaiter = $0 }
    }
    func finish(_ result: Result<Value, Error>) {
        continuation?.resume(with: result); continuation = nil
    }
}
