import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite @MainActor
struct MediaSwitchingTests {
    @Test func initialPayloadBelongsToItsOriginalChapterAndIsUsedOnce() async {
        let resources = ChapterMediaResources(initial: "A initial", chapterIndex: 0)
        var shown = ""
        var resolved: [Int] = []
        await resources.bootstrap(at: 1, use: { shown = $0 }, resolve: {
            resolved.append(1); shown = "B resolved"
        })
        #expect(shown == "B resolved")
        await resources.bootstrap(at: 0, use: { shown = $0 }, resolve: {
            resolved.append(0); shown = "A resolved"
        })
        #expect(shown == "A resolved")
        #expect(resolved == [1, 0], "A mismatched first bootstrap must consume the stale initial payload too")
    }

    @Test func mangaPrivacyResumeAfterLeavingInitialChapterKeepsBImages() async {
        let a = [LegadoProvider.ResolvedMangaImage(index: 0, url: URL(string: "https://media.test/A.jpg")!, headers: [:])]
        let b = [LegadoProvider.ResolvedMangaImage(index: 0, url: URL(string: "https://media.test/B.jpg")!, headers: [:])]
        let resources = ChapterMediaResources(initial: a, chapterIndex: 0)
        let loads = MediaLoadSession()
        var shown: [LegadoProvider.ResolvedMangaImage] = []
        var savedChapter = 0
        var resolved: [Int] = []
        await resources.bootstrap(at: 0, use: {
            shown = $0; resources.commit($0, at: 0)
        }, resolve: { Issue.record("Initial A images should be used on the first opening") })
        #expect(shown == a)
        resources.beginChapter()
        let bEpoch = loads.begin()
        await loads.load(epoch: bEpoch, resolve: { resolved.append(1); return b }, success: {
            shown = $0; savedChapter = 1; resources.commit($0, at: 1)
        }, failure: { _ in Issue.record("B should resolve") })
        resources.pauseForPrivacy()
        _ = loads.begin()
        #expect(resources.takePrivacyResume(at: 0) == nil, "A cannot claim B's suspended images")
        await resources.bootstrap(at: savedChapter, use: {
            shown = $0; resources.commit($0, at: savedChapter)
        }, resolve: {
            resolved.append(1); shown = b; resources.commit(b, at: 1)
        })
        #expect(shown == b)
        #expect(savedChapter == 1)
        #expect(resolved.first == 1, "Leaving initial A resolves B through the chapter resolver")
    }

    @Test func videoPrivacyResumeDuringPendingCReloadsCommittedBAndRejectsLateC() async {
        let a = LegadoProvider.ResolvedVideoStream(url: URL(string: "https://media.test/A.mp4")!, headers: [:], rawSpec: "A")
        let b = LegadoProvider.ResolvedVideoStream(url: URL(string: "https://media.test/B.mp4")!, headers: [:], rawSpec: "B")
        let c = LegadoProvider.ResolvedVideoStream(url: URL(string: "https://media.test/C.mp4")!, headers: [:], rawSpec: "C")
        let resources = ChapterMediaResources(initial: a, chapterIndex: 0)
        let loads = MediaLoadSession()
        let pendingC = MediaResolutionGate<LegadoProvider.ResolvedVideoStream>()
        var shown: LegadoProvider.ResolvedVideoStream?
        var savedChapter = 0
        var resolved: [Int] = []
        var lateCommits = 0
        await resources.bootstrap(at: 0, use: {
            shown = $0; resources.commit($0, at: 0)
        }, resolve: { Issue.record("Initial A stream should be used on first opening") })
        resources.beginChapter()
        let bEpoch = loads.begin()
        await loads.load(epoch: bEpoch, resolve: { resolved.append(1); return b }, success: {
            shown = $0; savedChapter = 1; resources.commit($0, at: 1)
        }, failure: { _ in Issue.record("B should resolve") })
        resources.beginChapter()
        shown = nil
        let cEpoch = loads.begin()
        let cTask = Task {
            await loads.load(epoch: cEpoch, resolve: { try await pendingC.value() }, success: {
                lateCommits += 1; shown = $0; savedChapter = 2; resources.commit($0, at: 2)
            }, failure: { _ in Issue.record("The old C request must be discarded") })
        }
        await pendingC.waitUntilStarted()
        resources.pauseForPrivacy()
        _ = loads.begin()
        #expect(resources.takePrivacyResume(at: 2) == nil)
        #expect(resources.takePrivacyResume(at: 1) == nil, "Starting C cleared B's previous live stream")
        await resources.bootstrap(at: savedChapter, use: {
            shown = $0; resources.commit($0, at: savedChapter)
        }, resolve: {
            let epoch = loads.begin()
            await loads.load(epoch: epoch, resolve: { resolved.append(1); return b }, success: {
                shown = $0; resources.commit($0, at: 1)
            }, failure: { _ in Issue.record("Explicit resume should re-resolve committed B") })
        })
        pendingC.succeed(c)
        await cTask.value
        #expect(shown == b)
        #expect(savedChapter == 1)
        #expect(resolved == [1, 1], "Resume resolves B again instead of relabeling initial A")
        #expect(lateCommits == 0)
    }

    @Test func onlyNewestSuccessfulVideoLoadCommitsBookProgress() async throws {
        let schema = Schema([Book.self, Chapter.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let book = Book(title: "video", sourceType: .legadoVideo)
        context.insert(book)
        try context.save()
        let loads = MediaLoadSession()
        let old = MediaResolutionGate<String>()
        let latest = MediaResolutionGate<String>()
        var stream = "initial"
        var commits: [Int] = []
        let oldEpoch = loads.begin()
        let first = Task {
            await loads.load(epoch: oldEpoch, resolve: { try await old.value() }, success: { value in
                stream = value; book.currentChapterIndex = 1; commits.append(1); try? context.save()
            }, failure: { _ in stream = "old error" })
        }
        await old.waitUntilStarted()
        let latestEpoch = loads.begin()
        let second = Task {
            await loads.load(epoch: latestEpoch, resolve: { try await latest.value() }, success: { value in
                stream = value; book.currentChapterIndex = 2; commits.append(2); try? context.save()
            }, failure: { _ in stream = "new error" })
        }
        await latest.waitUntilStarted()
        latest.succeed("B")
        await second.value
        old.succeed("A")
        await first.value
        #expect(stream == "B")
        #expect(commits == [2])
        #expect(book.currentChapterIndex == 2)
    }

    @Test func oldErrorAndDisappearCannotPublishState() async {
        let loads = MediaLoadSession()
        let old = MediaResolutionGate<Int>()
        var errors = 0
        var loading = true
        let epoch = loads.begin()
        let task = Task {
            await loads.load(epoch: epoch, resolve: { try await old.value() }, success: { _ in loading = false }, failure: { _ in errors += 1; loading = false })
        }
        await old.waitUntilStarted()
        _ = loads.begin() // A newer chapter is loading, or the view has disappeared.
        old.fail()
        await task.value
        #expect(errors == 0)
        #expect(loading)
    }

    @Test func jumpInvalidatesInProgressMangaAppend() async {
        let loads = MediaLoadSession()
        let append = MediaResolutionGate<[Int]>()
        let jump = MediaResolutionGate<[Int]>()
        var sections = [0]
        var progress = 0
        let oldEpoch = loads.begin()
        let oldTask = Task {
            await loads.load(epoch: oldEpoch, resolve: { try await append.value() }, success: { sections += $0 }, failure: { _ in sections = [-1] })
        }
        await append.waitUntilStarted()
        let newEpoch = loads.begin()
        let jumpTask = Task {
            await loads.load(epoch: newEpoch, resolve: { try await jump.value() }, success: { sections = $0; progress = 5 }, failure: { _ in sections = [-2] })
        }
        await jump.waitUntilStarted()
        jump.succeed([5])
        await jumpTask.value
        append.succeed([1])
        await oldTask.value
        #expect(sections == [5])
        #expect(progress == 5)
    }

    @Test func cancelledParentCannotPublishEvenWhenResolverIgnoresCancellation() async {
        let loads = MediaLoadSession()
        let resolver = MediaResolutionGate<Int>()
        var commits = 0
        let epoch = loads.begin()
        let task = Task {
            await loads.load(epoch: epoch, resolve: { try await resolver.value() }, success: { _ in commits += 1 }, failure: { _ in commits += 10 })
        }
        await resolver.waitUntilStarted()
        task.cancel()
        resolver.succeed(1)
        await task.value
        #expect(commits == 0)
    }
}

@MainActor
private final class MediaResolutionGate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            for waiter in startWaiters { waiter.resume() }
            startWaiters.removeAll()
        }
    }
    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func succeed(_ value: Value) { continuation?.resume(returning: value); continuation = nil }
    func fail() { continuation?.resume(throwing: URLError(.badServerResponse)); continuation = nil }
}
