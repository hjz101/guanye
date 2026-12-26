import Foundation
import Testing
import SwiftUI
import UIKit
@testable import NovelReader

@MainActor
struct WidgetSnapshotTests {
    @Test(.timeLimit(.minutes(1))) func mountedBookshelfObserverPublishesChapterChangesWithoutCountChanges() async throws {
        let probe = WidgetPublicationProbe()
        let publisher = ReadingWidgetSnapshotPublisher(sleep: {}, thumbnail: { _ in nil }, save: { probe.record($0) })
        let book = Book(title: "Observed", sourceType: .localTXT, totalChapters: 10)
        let host = UIHostingController(rootView: Color.clear.modifier(ReadingWidgetSnapshotModifier(books: [book], publisher: publisher)))
        let windowScene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: windowScene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        #expect(await probe.waitForCount(1))
        book.currentChapterIndex = 6
        book.lastReadAt = Date(timeIntervalSince1970: 1234)
        #expect(await probe.waitForCount(2))
        #expect(probe.publications.last?.first?.progress == 0.7)
        #expect(probe.publications.last?.first?.updatedAt == Date(timeIntervalSince1970: 1234))
    }

    @Test func recentMappingSortsTopThreeAndReflectsSameCountReadingChanges() {
        let books = (0..<4).map { index in
            Book(title: "Book \(index)", author: "Author", sourceType: index == 1 ? .localAudio : .localTXT, totalChapters: 10, lastReadAt: Date(timeIntervalSince1970: Double(index)))
        }
        books[1].chapters = [Chapter(index: 0, title: "Opening"), Chapter(index: 1, title: "Next")]
        let initial = ReadingWidgetBookInput.recent(from: books)
        #expect(initial.map(\.title) == ["Book 3", "Book 2", "Book 1"])
        books[1].lastReadAt = Date(timeIntervalSince1970: 10)
        books[1].currentChapterIndex = 1
        let changed = ReadingWidgetBookInput.recent(from: books)
        #expect(changed != initial)
        #expect(changed.first?.chapterTitle == "Next")
        #expect(changed.first?.progress == 0.2)
        #expect(changed.first?.isAudio == true)
        books[1].chapters[1].title = "Renamed chapter"
        #expect(ReadingWidgetBookInput.recent(from: books) != changed)
        #expect(ReadingWidgetBookInput.recent(from: Array(books.prefix(1))).count == 1)
    }

    @Test func debouncePublishesOnlyFinalReadingStateAndDeletionRemovesBook() async {
        let suite = "WidgetSnapshotTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let delay = ManualWidgetDelay()
        var reloads = 0
        let publisher = ReadingWidgetSnapshotPublisher(
            sleep: { await delay.sleep() },
            thumbnail: { _ in nil },
            save: { ReadingWidgetSnapshotStore.save($0, defaults: defaults, reload: { reloads += 1 }) }
        )
        let book = Book(title: "Novel", sourceType: .localTXT, totalChapters: 10)
        let first = publisher.update(ReadingWidgetBookInput.recent(from: [book]))
        await delay.waitForCalls(1)
        book.currentChapterIndex = 4
        book.lastReadAt = Date(timeIntervalSince1970: 200)
        let final = publisher.update(ReadingWidgetBookInput.recent(from: [book]))
        await delay.waitForCalls(2)
        await delay.releaseAll()
        await first.value
        await final.value
        #expect(reloads == 1)
        let saved = ReadingWidgetSnapshotStore.load(defaults: defaults)
        #expect(saved.first?.progress == 0.5)
        #expect(saved.first?.updatedAt == Date(timeIntervalSince1970: 200))
        await publisher.flush([])
        #expect(ReadingWidgetSnapshotStore.load(defaults: defaults).isEmpty)
        #expect(reloads == 2)
    }

    @Test func progressUpdatesReuseCoverAndBackgroundFlushDoesNotPublishTwice() async {
        let thumbnails = WidgetThumbnailProbe()
        let delay = ManualWidgetDelay()
        var publications: [[WidgetBookSnapshot]] = []
        let publisher = ReadingWidgetSnapshotPublisher(
            sleep: { await delay.sleep() },
            thumbnail: { await thumbnails.load($0) },
            save: { publications.append($0) }
        )
        let book = Book(title: "Novel", sourceType: .localTXT, coverLocalPath: "cover.jpg", totalChapters: 10)
        let initial = ReadingWidgetBookInput.recent(from: [book])
        await publisher.flush(initial)
        book.currentChapterIndex = 7
        let changed = ReadingWidgetBookInput.recent(from: [book])
        let pending = publisher.update(changed)
        await delay.waitForCalls(1)
        await publisher.flush(changed)
        await delay.releaseAll()
        await pending.value
        #expect(publications.count == 2)
        #expect(publications.last?.first?.progress == 0.8)
        #expect(publications.last?.first?.coverJPEGData == Data([1, 2, 3]))
        #expect(await thumbnails.count == 1)
        book.coverLocalPath = "new-cover.jpg"
        await publisher.flush(ReadingWidgetBookInput.recent(from: [book]))
        #expect(await thumbnails.count == 2)
    }

    @Test func staleAsynchronousCoverCannotPublishOverNewerBookState() async {
        let coverGate = ManualWidgetDelay()
        var publications: [[WidgetBookSnapshot]] = []
        let publisher = ReadingWidgetSnapshotPublisher(
            sleep: {},
            thumbnail: { _ in await coverGate.sleep(); return Data([1]) },
            save: { publications.append($0) }
        )
        let book = Book(title: "Novel", sourceType: .localTXT, coverLocalPath: "cover.jpg", totalChapters: 10)
        let old = publisher.update(ReadingWidgetBookInput.recent(from: [book]))
        await coverGate.waitForCalls(1)
        book.coverLocalPath = nil
        book.currentChapterIndex = 5
        await publisher.flush(ReadingWidgetBookInput.recent(from: [book]))
        await coverGate.releaseAll()
        await old.value
        #expect(publications.count == 1)
        #expect(publications.first?.first?.progress == 0.6)
        #expect(publications.first?.first?.coverJPEGData == nil)
    }

    @Test func widgetThemePaletteSyncDeduplicatesReloadsAndParsesHex() {
        let suite = "WidgetThemePaletteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var reloads = 0
        let sample = WidgetThemePaletteSnapshot(
            lightCanvasHex: "#EEF4F0",
            darkCanvasHex: "#101815",
            lightInkPrimaryHex: "#1A241E",
            darkInkPrimaryHex: "#E8F0EC",
            lightInkMutedHex: "#55665C",
            darkInkMutedHex: "#8EA096",
            lightAccentHex: "#2A6F5B",
            darkAccentHex: "#5AC4A4"
        )
        #expect(WidgetThemePaletteStore.save(sample, defaults: defaults, reload: { reloads += 1 }) == true)
        #expect(WidgetThemePaletteStore.save(sample, defaults: defaults, reload: { reloads += 1 }) == false)
        #expect(reloads == 1)
        #expect(WidgetThemePaletteStore.load(defaults: defaults) == sample)

        let rgb = WidgetHexColorParser.rgb(from: "#2A6F5B")
        #expect(rgb != nil)
        #expect(abs((rgb?.r ?? 0) - (42.0 / 255.0)) < 0.001)
        #expect(WidgetHexColorParser.rgb(from: "invalid") == nil)

        GuanyeControlActionBridge.enqueueRoute("guanye://audio?action=quote", defaults: defaults)
        #expect(GuanyeControlActionBridge.consumePendingRoute(defaults: defaults)?.absoluteString == "guanye://audio?action=quote")
        #expect(GuanyeControlActionBridge.consumePendingRoute(defaults: defaults) == nil)
    }
}

private actor ManualWidgetDelay {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var callWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var calls = 0

    func sleep() async {
        calls += 1
        let ready = callWaiters.filter { calls >= $0.0 }
        callWaiters.removeAll { calls >= $0.0 }
        ready.forEach { $0.1.resume() }
        await withCheckedContinuation { continuations.append($0) }
    }

    func waitForCalls(_ count: Int) async {
        guard calls < count else { return }
        await withCheckedContinuation { callWaiters.append((count, $0)) }
    }

    func releaseAll() {
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

private actor WidgetThumbnailProbe {
    private(set) var count = 0
    func load(_ url: URL) -> Data {
        count += 1
        return Data([1, 2, 3])
    }
}

@MainActor
private final class WidgetPublicationProbe {
    private(set) var publications: [[WidgetBookSnapshot]] = []

    func record(_ snapshots: [WidgetBookSnapshot]) {
        publications.append(snapshots)
    }

    func waitForCount(_ count: Int) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while publications.count < count, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return publications.count >= count
    }
}
