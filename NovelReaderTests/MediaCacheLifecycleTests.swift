import Foundation
import Network
import UIKit
import XCTest
@testable import NovelReader

final class MediaCacheLifecycleTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNwaDjwHwAFBAKAPJ4DgAAAAABJRU5ErkJggg==")!

    func testCoverOneCancelledSubscriberDoesNotCancelOtherSubscriber() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        let firstFinished = XCTestExpectation(description: "cancelled subscriber returned promptly")
        let first = Task {
            let image = await cache.loadImage(for: fixture.url.absoluteString)
            firstFinished.fulfill()
            return image
        }
        await fulfillment(of: [fixture.started], timeout: 2)
        let second = Task { await cache.loadImage(for: fixture.url.absoluteString) }
        try await Task.sleep(for: .milliseconds(60))
        first.cancel()
        await fulfillment(of: [firstFinished], timeout: 0.5)
        fixture.respond(png, mime: "image/png")
        let cancelled = await first.value
        XCTAssertNil(cancelled)
        let survivor = await second.value
        XCTAssertNotNil(survivor)
        XCTAssertEqual(fixture.requestCount, 1)
        XCTAssertEqual(fixture.stopCount, 0)
    }

    func testCoverLastSubscriberCancelsTransportAndDoesNotRetry() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        let task = Task { await cache.loadImage(for: fixture.url.absoluteString) }
        await fulfillment(of: [fixture.started], timeout: 2)
        task.cancel()
        await fulfillment(of: [fixture.stopped], timeout: 0.5)
        fixture.respond(png, mime: "image/png")
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        XCTAssertEqual(fixture.requestCount, 1)
        XCTAssertEqual(cache.diskCacheSizeBytes(), 0)
    }

    func testMangaSubscribersShareTransportAndLastCancellationStopsIt() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = MangaImageCache(directory: fixture.directory, session: fixture.session)
        let image = LegadoProvider.ResolvedMangaImage(index: 0, url: fixture.url, headers: [:])
        let first = Task { try await cache.fetchImage(image) }
        await fulfillment(of: [fixture.started], timeout: 2)
        let second = Task { try await cache.fetchImage(image) }
        try await Task.sleep(for: .milliseconds(60))
        first.cancel()
        do { _ = try await first.value; XCTFail("Cancelled caller returned an image") } catch { }
        fixture.respond(png, mime: "image/png")
        _ = try await second.value
        XCTAssertEqual(fixture.requestCount, 1)
        XCTAssertEqual(fixture.stopCount, 0)
    }

    func testMangaLastSubscriberCancelsTransport() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = MangaImageCache(directory: fixture.directory, session: fixture.session)
        let image = LegadoProvider.ResolvedMangaImage(index: 0, url: fixture.url, headers: [:])
        let task = Task { try await cache.fetchImage(image) }
        await fulfillment(of: [fixture.started], timeout: 2)
        task.cancel()
        await fulfillment(of: [fixture.stopped], timeout: 2)
        do { _ = try await task.value; XCTFail("Cancelled caller succeeded") } catch { }
    }

    func testClearCancelsActiveCoverAndDoesNotRestoreMemoryOrDisk() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        let task = Task { await cache.loadImage(for: fixture.url.absoluteString) }
        await fulfillment(of: [fixture.started], timeout: 2)
        cache.clearCache()
        await fulfillment(of: [fixture.stopped], timeout: 0.5)
        fixture.respond(png, mime: "image/png")
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        XCTAssertNil(cache.memoryImage(for: fixture.url.absoluteString))
        XCTAssertEqual(cache.diskCacheSizeBytes(), 0)
    }

    func testPreCancelledCoverCallerDoesNotStartNetwork() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        fixture.respond(png, mime: "image/png")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await cache.loadImage(for: fixture.url.absoluteString)
        }
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        XCTAssertEqual(fixture.requestCount, 0)
    }
    func testAudioOneCancelledSubscriberLeavesSharedDownloadRunning() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, allowLoopbackForTesting: true)
        let book = UUID()
        let stream = LegadoProvider.ResolvedAudioStream(url: server.url, headers: ["Cookie": "one"])
        let cancelledReturned = XCTestExpectation(description: "audio caller cancelled promptly")
        let first = Task {
            do {
                let value = try await cache.downloadEpisode(bookID: book, chapterIndex: 0, stream: stream)
                cancelledReturned.fulfill()
                return value
            } catch { cancelledReturned.fulfill(); throw error }
        }
        await fulfillment(of: [server.started], timeout: 2)
        let second = Task { try await cache.downloadEpisode(bookID: book, chapterIndex: 0, stream: stream) }
        try await Task.sleep(for: .milliseconds(60))
        first.cancel()
        await fulfillment(of: [cancelledReturned], timeout: 0.5)
        server.respond(wav)
        do { _ = try await first.value; XCTFail("Cancelled audio caller succeeded") } catch { }
        let survivor = try await second.value
        XCTAssertNotNil(survivor)
        XCTAssertEqual(server.requestCount, 1)
        XCTAssertEqual(server.cancelCount, 0)
        XCTAssertEqual(cache.cachedIndices(for: book), [0])
    }

    func testAudioLastSubscriberCancelsTransport() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, allowLoopbackForTesting: true)
        let stream = LegadoProvider.ResolvedAudioStream(url: server.url, headers: [:])
        let task = Task { try await cache.downloadEpisode(bookID: UUID(), chapterIndex: 0, stream: stream) }
        await fulfillment(of: [server.started], timeout: 2)
        task.cancel()
        await fulfillment(of: [server.cancelled], timeout: 1)
        server.respond(wav)
        do { _ = try await task.value; XCTFail("Cancelled download succeeded") } catch { }
        XCTAssertEqual(cache.diskCacheSizeBytes(), 0)
    }

    func testAudioAuthorizationChangesAndABADoNotJoinOrOverwriteOldDownload() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, allowLoopbackForTesting: true)
        let book = UUID()
        let a = LegadoProvider.ResolvedAudioStream(url: server.url, headers: ["Cookie": "account=A"])
        let b = LegadoProvider.ResolvedAudioStream(url: server.url, headers: ["Cookie": "account=B"])
        let first = Task { try await cache.downloadEpisode(bookID: book, chapterIndex: 0, stream: a) }
        try await waitForRequests(1, from: server)
        let second = Task { try await cache.downloadEpisode(bookID: book, chapterIndex: 0, stream: b) }
        try await waitForRequests(2, from: server)
        let third = Task { try await cache.downloadEpisode(bookID: book, chapterIndex: 0, stream: a) }
        try await waitForRequests(3, from: server)
        XCTAssertTrue(server.requestHeader(at: 0).contains("account=A"))
        XCTAssertTrue(server.requestHeader(at: 1).contains("account=B"))
        server.respond(wav, toRequestAt: 2)
        let latestValue = try await third.value
        let latest = try XCTUnwrap(latestValue)
        server.respond(wav + wav, toRequestAt: 0)
        server.respond(wav + wav, toRequestAt: 1)
        do { _ = try await first.value; XCTFail("Old A revision published") } catch { }
        do { _ = try await second.value; XCTFail("Old B revision published") } catch { }
        XCTAssertEqual(try Data(contentsOf: latest), wav)
        XCTAssertEqual(cache.cachedFileURL(bookID: book, chapterIndex: 0), latest)
    }

    func testPlaybackLeaseProtectsAudioUntilReleasedAndRefreshesIndices() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, byteLimit: Int64(wav.count), allowLoopbackForTesting: true)
        let book = UUID()
        let folder = cache.bookFolder(for: book)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent("ep_00000.wav")
        try wav.write(to: old)
        var playing = cache.playbackFile(bookID: book, chapterIndex: 0)
        XCTAssertEqual(playing?.url, old)
        server.respond(wav)
        _ = try await cache.downloadEpisode(bookID: book, chapterIndex: 1, stream: .init(url: server.url, headers: [:]))
        XCTAssertEqual(cache.cachedIndices(for: book), [0, 1])
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        playing = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(cache.cachedIndices(for: book), [1])
    }

    func testClearingOneAudioBookLeavesOtherBooksDownloadAlive() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, allowLoopbackForTesting: true)
        let clearedBook = UUID()
        let survivingBook = UUID()
        let stream = LegadoProvider.ResolvedAudioStream(url: server.url, headers: [:])
        let first = Task { try await cache.downloadEpisode(bookID: clearedBook, chapterIndex: 0, stream: stream) }
        try await waitForRequests(1, from: server)
        let second = Task { try await cache.downloadEpisode(bookID: survivingBook, chapterIndex: 0, stream: stream) }
        try await waitForRequests(2, from: server)
        cache.clearCache(for: clearedBook)
        do { _ = try await first.value; XCTFail("Cleared book caller succeeded") } catch { }
        await fulfillment(of: [server.cancelled], timeout: 1)
        server.respond(wav)
        let survivor = try await second.value
        XCTAssertNotNil(survivor)
        XCTAssertEqual(cache.cachedIndices(for: clearedBook), [])
        XCTAssertEqual(cache.cachedIndices(for: survivingBook), [0])
        XCTAssertEqual(server.cancelCount, 1)
    }

    func testCancelledOldFlightCannotRemoveFreshSameKeyOrPublish() async throws {
        let flights = SharedMediaFlights<Int>()
        let old = MediaWorkGate()
        let fresh = MediaWorkGate()
        let publications = MediaPublicationRecorder()
        let first = Task {
            try await flights.value(for: "same") { token in
                defer { old.finished.fulfill() }
                await old.wait()
                try token.commit { publications.append(1) }
                return 1
            }
        }
        await fulfillment(of: [old.started], timeout: 1)
        first.cancel()
        do { _ = try await first.value; XCTFail("Cancelled subscriber succeeded") } catch { }
        let second = Task {
            try await flights.value(for: "same") { token in
                await fresh.wait()
                try token.commit { publications.append(2) }
                return 2
            }
        }
        await fulfillment(of: [fresh.started], timeout: 1)
        old.release()
        await fulfillment(of: [old.finished], timeout: 1)
        let third = Task { try await flights.value(for: "same") { _ in 999 } }
        try await Task.sleep(for: .milliseconds(30))
        fresh.release()
        let secondValue = try await second.value
        let thirdValue = try await third.value
        XCTAssertEqual(secondValue, 2)
        XCTAssertEqual(thirdValue, 2)
        XCTAssertEqual(publications.values, [2])
    }

    func testClearInvalidatesWorkerThatIgnoresCancellationBeforeDiskPublication() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = MediaDiskStore(directory: directory) { $0.pathExtension == "img" }
        let flights = SharedMediaFlights<Int>()
        let gate = MediaWorkGate()
        let payload = png
        let task = Task {
            try await flights.value(for: "clear") { token in
                defer { gate.finished.fulfill() }
                await gate.wait()
                try token.commit { _ = try disk.write(payload, to: directory.appendingPathComponent("late.img")) }
                return 1
            }
        }
        await fulfillment(of: [gate.started], timeout: 1)
        flights.clear { disk.clear() }
        do { _ = try await task.value; XCTFail("Cleared subscriber succeeded") } catch { }
        gate.release()
        await fulfillment(of: [gate.finished], timeout: 1)
        XCTAssertEqual(disk.sizeBytes(), 0)
    }

    func testImmediatelyFinishedFlightsAllowSameKeyReentry() async throws {
        let flights = SharedMediaFlights<Int>()
        for index in 0..<100 {
            let value = try await flights.value(for: "same") { _ in index }
            XCTAssertEqual(value, index)
        }
    }

    func testCancellationAndCompletionRaceResumesSubscriberOnce() async throws {
        let flights = SharedMediaFlights<Int>()
        for _ in 0..<30 {
            let gate = MediaWorkGate()
            let caller = Task {
                try await flights.value(for: "race") { _ in
                    defer { gate.finished.fulfill() }
                    await gate.wait()
                    return 1
                }
            }
            await fulfillment(of: [gate.started], timeout: 1)
            await withTaskGroup(of: Void.self) { group in
                group.addTask { caller.cancel() }
                group.addTask { gate.release() }
            }
            _ = try? await caller.value
            await fulfillment(of: [gate.finished], timeout: 1)
        }
    }

    func testCorruptCoverDiskEntryIsReplacedWithDecodedNetworkImage() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        let request = try XCTUnwrap(CoverImageCache.parseCoverRequest(fixture.url.absoluteString))
        let file = cache.diskURL(for: request.cacheKey)
        try Data("invalid png".utf8).write(to: file)
        fixture.respond(png, mime: "image/png")
        let image = await cache.loadImage(for: fixture.url.absoluteString)
        XCTAssertNotNil(image)
        XCTAssertEqual(fixture.requestCount, 1)
        XCTAssertEqual(try Data(contentsOf: file), png)
    }

    func testMangaIdentityUsesHeadersAndPreCancelledCallerStartsNoRequest() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = MangaImageCache(directory: fixture.directory, session: fixture.session)
        let a = LegadoProvider.ResolvedMangaImage(index: 0, url: fixture.url, headers: ["Cookie": "A"])
        let b = LegadoProvider.ResolvedMangaImage(index: 0, url: fixture.url, headers: ["Cookie": "B"])
        let equivalent = LegadoProvider.ResolvedMangaImage(index: 0, url: fixture.url, headers: ["cookie": "A"])
        XCTAssertNotEqual(cache.cacheKey(for: a), cache.cacheKey(for: b))
        XCTAssertEqual(cache.cacheKey(for: a), cache.cacheKey(for: equivalent))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await cache.fetchImage(a)
        }
        do { _ = try await task.value; XCTFail("Pre-cancelled manga caller succeeded") } catch { }
        XCTAssertEqual(fixture.requestCount, 0)
    }

    func testAudioPreCancelledCallerStartsNoRequest() async throws {
        let server = try await MediaHTTPFixture()
        defer { server.close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = AudioEpisodeCache(directory: directory, allowLoopbackForTesting: true)
        let stream = LegadoProvider.ResolvedAudioStream(url: server.url, headers: [:])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await cache.downloadEpisode(bookID: UUID(), chapterIndex: 0, stream: stream)
        }
        do { _ = try await task.value; XCTFail("Pre-cancelled audio caller succeeded") } catch { }
        XCTAssertEqual(server.requestCount, 0)
    }

    func testCoverDiskHitsAreTouchedAndOldestFileIsEvicted() async throws {
        let fixture = MediaNetworkFixture()
        defer { fixture.close() }
        let cache = CoverImageCache(directory: fixture.directory, session: fixture.session)
        var files: [URL] = []
        for index in 0..<500 {
            let raw = "https://old.test/\(index).png"
            let parsed = try XCTUnwrap(CoverImageCache.parseCoverRequest(raw))
            let file = cache.diskURL(for: parsed.cacheKey)
            try png.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index))], ofItemAtPath: file.path)
            files.append(file)
        }
        let touched = await cache.loadImage(for: "https://old.test/0.png")
        XCTAssertNotNil(touched)
        fixture.respond(png, mime: "image/png")
        let downloaded = await cache.loadImage(for: fixture.url.absoluteString)
        XCTAssertNotNil(downloaded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[1].path))
        let remaining = try FileManager.default.contentsOfDirectory(at: fixture.directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(remaining.filter { $0.pathExtension == "img" }.count, 500)
    }

    func testDiskLRUProtectsPinnedAudioAndConvergesWhenUnpinned() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = MediaDiskStore(directory: directory, byteLimit: 4000, fileLimit: 1) { $0.pathExtension == "wav" }
        let first = directory.appendingPathComponent("first.wav")
        let second = directory.appendingPathComponent("second.wav")
        _ = try disk.write(wav, to: first)
        XCTAssertEqual(disk.find(in: directory, prefix: "first.", pin: true), first)
        _ = try disk.write(wav, to: second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        disk.unpin(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(disk.sizeBytes(), Int64(wav.count))
    }

    func testDiskRejectsOversizedFileWithoutEvictingExistingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = MediaDiskStore(directory: directory, byteLimit: Int64(png.count), fileLimit: 2) { $0.pathExtension == "img" }
        let first = directory.appendingPathComponent("first.img")
        let oversized = directory.appendingPathComponent("large.img")
        _ = try disk.write(png, to: first)
        let result = try disk.write(png + png, to: oversized)
        XCTAssertNil(result)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oversized.path))
    }

    func testDiskStartupPrunesOnlyItsRegularFinalFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = directory.appendingPathComponent("old.img")
        let new = directory.appendingPathComponent("new.img")
        let temp = directory.appendingPathComponent("pending.img.tmp")
        let folder = directory.appendingPathComponent("folder.img")
        try png.write(to: old); try png.write(to: new); try png.write(to: temp)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: old.path)
        let disk = MediaDiskStore(directory: directory, byteLimit: Int64(png.count), fileLimit: 1) { $0.pathExtension == "img" }
        XCTAssertEqual(disk.allFiles(), [new])
        XCTAssertTrue(FileManager.default.fileExists(atPath: temp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testDiskTargetRevisionRejectsOldAuthorizedDownload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = MediaDiskStore(directory: directory) { $0.pathExtension == "img" }
        let target = directory.appendingPathComponent("chapter").path
        let old = disk.reserve(target: target, identity: "account A")
        let current = disk.reserve(target: target, identity: "account B")
        let file = directory.appendingPathComponent("cover.img")
        _ = try disk.write(png, to: file, revision: current)
        XCTAssertThrowsError(try disk.write(png + png, to: file, revision: old))
        XCTAssertEqual(disk.read(file), png)
        disk.clear()
        XCTAssertThrowsError(try disk.write(png, to: file, revision: current))
        XCTAssertEqual(disk.sizeBytes(), 0)
    }

    func testCoverIdentityIncludesEffectiveHeadersAndFallbackReferer() throws {
        let a = try XCTUnwrap(CoverImageCache.parseCoverRequest(#"https://img.example/book.png,{"headers":{"Cookie":"account=A"}}"#, fallbackReferer: "https://source.example/a"))
        let b = try XCTUnwrap(CoverImageCache.parseCoverRequest(#"https://img.example/book.png,{"headers":{"Cookie":"account=B"}}"#, fallbackReferer: "https://source.example/a"))
        let c = try XCTUnwrap(CoverImageCache.parseCoverRequest(#"https://img.example/book.png,{"headers":{"Cookie":"account=A"}}"#, fallbackReferer: "https://source.example/b"))
        XCTAssertNotEqual(a.cacheKey, b.cacheKey, "Different authorized requests must never share pixels")
        XCTAssertNotEqual(a.cacheKey, c.cacheKey, "Fallback Referer participates in the final request")
        XCTAssertFalse(a.cacheKey.contains("account=A"))
    }

    func testEquivalentCoverHeaderCaseAndOrderShareIdentity() throws {
        let a = try XCTUnwrap(CoverImageCache.parseCoverRequest(#"https://img.example/book.png,{"headers":{"Cookie":"a","Referer":"https://ref.example/"}}"#))
        let b = try XCTUnwrap(CoverImageCache.parseCoverRequest(#"https://img.example/book.png,{"headers":{"referer":"https://ref.example/","cookie":"a"}}"#))
        XCTAssertEqual(a.cacheKey, b.cacheKey)
    }

    private func waitForRequests(_ count: Int, from server: MediaHTTPFixture) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while server.requestCount < count {
            guard ContinuousClock.now < deadline else {
                throw URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey:
                    "HTTP fixture received \(server.requestCount) of \(count) expected requests"])
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(server.requestCount, count)
    }
}

private final class MediaWorkGate: @unchecked Sendable {
    let started = XCTestExpectation(description: "worker started")
    let finished = XCTestExpectation(description: "worker finished")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            started.fulfill()
        }
    }
    func release() {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }
}

private final class MediaPublicationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    var values: [Int] { lock.withLock { storage } }
    func append(_ value: Int) { lock.withLock { storage.append(value) } }
}

private final class MediaNetworkFixture: @unchecked Sendable {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = URL(string: "https://media-\(UUID().uuidString).test/image.png")!
    let started = XCTestExpectation(description: "transport started")
    let stopped = XCTestExpectation(description: "transport cancelled")
    let session: URLSession
    private let lock = NSLock()
    private var pending: [ObjectIdentifier: MediaURLProtocol] = [:]
    private var payload: (Data, String)?
    private var starts = 0
    private var stops = 0

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MediaURLProtocol.self]
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        MediaURLProtocol.register(self)
    }

    var requestCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }

    func attach(_ transport: MediaURLProtocol) {
        let (first, data) = lock.withLock {
            starts += 1
            pending[ObjectIdentifier(transport)] = transport
            return (starts == 1, payload)
        }
        if first { started.fulfill() }
        if let data { transport.respond(data.0, mime: data.1) }
    }

    func detach(_ transport: MediaURLProtocol) {
        let first = lock.withLock {
            guard pending.removeValue(forKey: ObjectIdentifier(transport)) != nil else { return false }
            stops += 1
            return stops == 1
        }
        if first { stopped.fulfill() }
    }

    func respond(_ data: Data, mime: String) {
        let transports = lock.withLock {
            payload = (data, mime)
            let values = Array(pending.values)
            pending.removeAll()
            return values
        }
        for transport in transports { transport.respond(data, mime: mime) }
    }

    func close() {
        session.invalidateAndCancel()
        MediaURLProtocol.unregister(self)
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class MediaURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: MediaNetworkFixture] = [:]

    static func register(_ fixture: MediaNetworkFixture) {
        lock.withLock { fixtures[fixture.url.host!] = fixture }
    }
    static func unregister(_ fixture: MediaNetworkFixture) {
        _ = lock.withLock { fixtures.removeValue(forKey: fixture.url.host!) }
    }
    private var fixture: MediaNetworkFixture? {
        Self.lock.withLock { Self.fixtures[request.url?.host ?? ""] }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { fixture?.attach(self) }
    override func stopLoading() { fixture?.detach(self) }

    func respond(_ data: Data, mime: String) {
        guard let url = request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private extension MediaCacheLifecycleTests {
    var wav: Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        text("RIFF"); number(UInt32(1636)); text("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(UInt32(8000)); number(UInt32(16000))
        number(UInt16(2)); number(UInt16(16)); text("data"); number(UInt32(1600))
        data.append(Data(repeating: 0, count: 1600))
        return data
    }
}

/// Real loopback HTTP keeps URLSession.download cancellation and temporary-file handling intact.
private final class MediaHTTPFixture: @unchecked Sendable {
    let started = XCTestExpectation(description: "HTTP request received")
    let cancelled = XCTestExpectation(description: "HTTP peer cancelled")
    private let listener: NWListener
    private let queue = DispatchQueue(label: "MediaHTTPFixture")
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var waiting: Set<ObjectIdentifier> = []
    private var requests = 0
    private var cancellations = 0
    private var payload: Data?
    private var received: [(NWConnection, String)] = []

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/episode.wav")! }
    var requestCount: Int { queue.sync { requests } }
    var cancelCount: Int { queue.sync { cancellations } }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.connections[ObjectIdentifier(connection)] = connection
            connection.start(queue: self.queue)
            self.receiveHeader(connection, accumulated: Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume(); self.listener.stateUpdateHandler = nil
                case let .failed(error): continuation.resume(throwing: error); self.listener.stateUpdateHandler = nil
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func receiveHeader(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var header = accumulated
            if let data { header.append(data) }
            if header.range(of: Data("\r\n\r\n".utf8)) != nil {
                self.requests += 1
                self.received.append((connection, String(decoding: header, as: UTF8.self)))
                self.waiting.insert(ObjectIdentifier(connection))
                if self.requests == 1 { self.started.fulfill() }
                if let payload = self.payload { self.send(payload, to: connection) }
                else { self.watchCancellation(connection) }
            } else if !complete && error == nil { self.receiveHeader(connection, accumulated: header) }
        }
    }

    private func watchCancellation(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, complete, error in
            guard let self else { return }
            if complete || error != nil {
                if self.waiting.remove(ObjectIdentifier(connection)) != nil {
                    self.cancellations += 1
                    if self.cancellations == 1 { self.cancelled.fulfill() }
                }
                connection.cancel()
            } else { self.watchCancellation(connection) }
        }
    }

    private func send(_ data: Data, to connection: NWConnection) {
        guard waiting.remove(ObjectIdentifier(connection)) != nil else { return }
        var response = Data("HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(data)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    func respond(_ data: Data) {
        queue.async {
            self.payload = data
            for connection in self.connections.values { self.send(data, to: connection) }
        }
    }

    func requestHeader(at index: Int) -> String { queue.sync { received.indices.contains(index) ? received[index].1 : "" } }
    func respond(_ data: Data, toRequestAt index: Int) {
        queue.async {
            if self.received.indices.contains(index) { self.send(data, to: self.received[index].0) }
        }
    }

    func close() {
        queue.sync {
            listener.cancel()
            for connection in connections.values { connection.cancel() }
            connections.removeAll()
        }
    }
}
