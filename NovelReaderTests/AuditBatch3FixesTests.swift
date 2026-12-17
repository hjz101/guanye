import AVFoundation
import CryptoKit
import Foundation
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class AuditBatch3FixesTests: XCTestCase {

    private func makeTestURL(host: String, path: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        return components.url!
    }

    // MARK: - 1. Landscape Safe Area Viewport & Render Cache

    func testLandscapeSafeAreaMarginsAndViewportConsistency() {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 22,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )

        let portraitMargins = ReaderPageRenderCache.effectiveHorizontalMargins(
            config: config,
            safeLeft: 0,
            safeRight: 0
        )
        XCTAssertEqual(portraitMargins.left, 22, accuracy: 0.01)
        XCTAssertEqual(portraitMargins.right, 22, accuracy: 0.01)
        XCTAssertEqual(portraitMargins.extraLeft, 0, accuracy: 0.01)
        XCTAssertEqual(portraitMargins.extraRight, 0, accuracy: 0.01)

        let landscapeMargins = ReaderPageRenderCache.effectiveHorizontalMargins(
            config: config,
            safeLeft: 59,
            safeRight: 59
        )
        XCTAssertEqual(landscapeMargins.left, 59, accuracy: 0.01)
        XCTAssertEqual(landscapeMargins.right, 59, accuracy: 0.01)
        XCTAssertEqual(landscapeMargins.extraLeft, 37, accuracy: 0.01)
        XCTAssertEqual(landscapeMargins.extraRight, 37, accuracy: 0.01)

        let bounds = CGSize(width: 852, height: 393)
        let insets = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)
        let available = ReaderPageRenderCache.availableViewportSize(
            boundsSize: bounds,
            safeAreaInsets: insets,
            config: config
        )
        XCTAssertEqual(available.width, 852 - 74, accuracy: 0.01)
        XCTAssertEqual(available.height, 393 - 21, accuracy: 0.01)

        let token = UUID()
        let keyPortrait = ReaderPageRenderCache.cacheKey(
            renderToken: token,
            pageIndex: 0,
            boundaryRole: .current,
            size: bounds,
            scale: 3,
            safeTop: 0,
            safeBottom: 21,
            safeLeft: 0,
            safeRight: 0,
            highlightedParagraphIndex: nil,
            paragraphHighlightsSignature: "",
            ttsSpokenParagraphIndex: nil
        )
        let keyLandscape = ReaderPageRenderCache.cacheKey(
            renderToken: token,
            pageIndex: 0,
            boundaryRole: .current,
            size: bounds,
            scale: 3,
            safeTop: 0,
            safeBottom: 21,
            safeLeft: 59,
            safeRight: 59,
            highlightedParagraphIndex: nil,
            paragraphHighlightsSignature: "",
            ttsSpokenParagraphIndex: nil
        )
        XCTAssertNotNil(keyPortrait)
        XCTAssertNotNil(keyLandscape)
        XCTAssertNotEqual(keyPortrait, keyLandscape, "Cache key must incorporate horizontal safe area insets")
    }

    // MARK: - 2. Audio Session Conflict Guard & ShortDrama Epoch Rotation

    func testAmbientAudioSessionStaysGuardedWhileTTSSessionIsActiveEvenWhenPaused() {
        let ambient = AmbientSoundPlayer.shared
        let originalPlayback = ambient.isTTSPlaying
        let originalSession = ambient.isTTSSessionActive
        defer {
            ambient.setTTSPlaybackActive(originalPlayback)
            ambient.setTTSSessionActive(originalSession)
        }

        ambient.setTTSPlaybackActive(false)
        ambient.setTTSSessionActive(true)
        XCTAssertFalse(
            ambient.shouldConfigureAmbientAudioSession,
            "AmbientSoundPlayer must not override AVAudioSession while TTS session is active (even if paused)"
        )

        ambient.setTTSSessionActive(false)
        XCTAssertTrue(ambient.shouldConfigureAmbientAudioSession)
    }

    func testShortDramaBindStreamRotatesEpochAndIgnoresStaleFailureCallback() async throws {
        let engine = ShortDramaPlayerEngine(
            makePlayer: { AVPlayer() },
            makeAsset: { AVURLAsset(url: $0.url) }
        )
        defer { engine.teardown() }

        let urlA = makeTestURL(host: "localhost", path: "/drama/a.m3u8")
        let urlB = makeTestURL(host: "localhost", path: "/drama/b.m3u8")
        let streamA = LegadoProvider.ResolvedVideoStream(url: urlA, headers: [:], rawSpec: urlA.absoluteString)
        let streamB = LegadoProvider.ResolvedVideoStream(url: urlB, headers: [:], rawSpec: urlB.absoluteString)

        engine.configure(episodeCount: 2, initialIndex: 0, initialStream: streamA) { _ in streamA }
        engine.activateEpisode(at: 0, autoPlay: false)
        try await Task.sleep(for: .milliseconds(80))

        let slot = try XCTUnwrap(engine.slots[0])
        let oldEpoch = slot.loadEpoch

        engine.bindStream(streamB, to: slot, isActive: true, resumeAt: nil, autoPlay: false)
        XCTAssertNotEqual(slot.loadEpoch, oldEpoch, "bindStream must unconditionally rotate slot.loadEpoch")

        engine.handleObservedItemStatus(
            .failed,
            errorDesc: "stale failure from previous item",
            itemDuration: 0,
            slotIndex: 0,
            epoch: oldEpoch
        )
        XCTAssertNil(engine.errorMessage, "Stale failure callback from previous epoch must be ignored")
    }

    // MARK: - 3. WebDAV Streaming SHA-256 Digest Cache

    func testTXTDirectoryIdentityStreamingSHA256MatchesCryptoKitAndInvalidatesOnChange() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AuditBatch3TXT-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("normalized.txt")
        // 192 KB payload spanning 3x 64 KB streaming chunks
        let payloadV1 = Data((0..<(192 * 1024)).map { UInt8($0 & 0xFF) })
        try payloadV1.write(to: fileURL)

        TXTDirectoryIdentity.clearFileDigestCache()
        XCTAssertNil(TXTDirectoryIdentity.cachedFileSHA256IfPresent(at: fileURL))

        let expectedV1 = SHA256.hash(data: payloadV1).map { String(format: "%02x", $0) }.joined()
        let computedV1 = TXTDirectoryIdentity.fileSHA256(at: fileURL)
        XCTAssertEqual(computedV1, expectedV1)
        XCTAssertEqual(TXTDirectoryIdentity.cachedFileSHA256IfPresent(at: fileURL), expectedV1)

        // Modify file content and bump modification date to verify cache invalidation
        let payloadV2 = payloadV1 + Data("extra-chapter-tail".utf8)
        try payloadV2.write(to: fileURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)],
            ofItemAtPath: fileURL.path
        )

        let expectedV2 = SHA256.hash(data: payloadV2).map { String(format: "%02x", $0) }.joined()
        XCTAssertNil(TXTDirectoryIdentity.cachedFileSHA256IfPresent(at: fileURL))
        XCTAssertEqual(TXTDirectoryIdentity.fileSHA256(at: fileURL), expectedV2)
        XCTAssertEqual(TXTDirectoryIdentity.cachedFileSHA256IfPresent(at: fileURL), expectedV2)
    }

    // MARK: - 4. OPDS Streaming Download Size Guard

    func testOPDSDownloadToFileEnforcesMaximumBytesAndStreamsValidFiles() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditBatch3OPDSProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let smallBody = Data([0x50, 0x4b, 0x03, 0x04]) + Data(repeating: 0x41, count: 60)
        let largeBody = Data([0x50, 0x4b, 0x03, 0x04]) + Data(repeating: 0x42, count: 1024)
        AuditBatch3OPDSProtocol.install([
            "/small.epub": smallBody,
            "/large.epub": largeBody
        ])

        let valid = try await OPDSClient.downloadToFile(
            url: makeTestURL(host: "batch3.opds.local", path: "/small.epub"),
            mediaType: "application/epub+zip",
            expectedExtensions: ["epub"],
            maximumBytes: 256,
            session: session
        )
        defer { try? FileManager.default.removeItem(at: valid.fileURL) }
        XCTAssertEqual(valid.extension, "epub")
        XCTAssertEqual(try Data(contentsOf: valid.fileURL), smallBody)

        do {
            let unexpected = try await OPDSClient.downloadToFile(
                url: makeTestURL(host: "batch3.opds.local", path: "/large.epub"),
                mediaType: "application/epub+zip",
                expectedExtensions: ["epub"],
                maximumBytes: 256,
                session: session
            )
            try? FileManager.default.removeItem(at: unexpected.fileURL)
            XCTFail("Expected exceededSizeLimit when payload exceeds maximumBytes")
        } catch let error as OPDSClientError {
            XCTAssertEqual(error, .exceededSizeLimit)
        }
    }

    // MARK: - 5. TTS Offline Audio Cache Existence Check & LRU Eviction + Manga Cache

    func testTTSOfflineAudioCacheHasAudioAndEnforcesDiskLimits() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AuditBatch3TTS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = TTSOfflineAudioCache(directory: dir, byteLimit: 90, fileLimit: 2)
        XCTAssertFalse(cache.hasAudio(forKey: "seg-1"))

        let d1 = Data(repeating: 0x11, count: 40)
        let d2 = Data(repeating: 0x22, count: 40)
        let d3 = Data(repeating: 0x33, count: 40)

        await cache.saveAudioAsync(d1, forKey: "seg-1")
        XCTAssertTrue(cache.hasAudio(forKey: "seg-1"))
        let loaded1 = await cache.loadAudioAsync(forKey: "seg-1")
        XCTAssertEqual(loaded1, d1)

        try await Task.sleep(for: .milliseconds(30))
        await cache.saveAudioAsync(d2, forKey: "seg-2")
        try await Task.sleep(for: .milliseconds(30))
        await cache.saveAudioAsync(d3, forKey: "seg-3")

        XCTAssertLessThanOrEqual(cache.cachedSegmentCount(), 2)
        XCTAssertLessThanOrEqual(cache.totalCachedBytes(), 90)
        XCTAssertTrue(cache.hasAudio(forKey: "seg-3"))
        XCTAssertFalse(cache.hasAudio(forKey: "seg-1"), "Oldest segment should be evicted by LRU byte/file limit")
    }

    func testMangaImageCacheCachedChapterImagesVerifiesDiskFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AuditBatch3Manga-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = MangaImageCache(directory: dir)
        let localPageURL = dir.appendingPathComponent("page0.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]).write(to: localPageURL)

        let bookID = UUID()
        let book = BookDescriptor(
            id: bookID,
            title: "测试漫画",
            sourceType: .legadoManga,
            sourceIdentifier: "manga-local-source",
            bookURL: "book/1",
            tocURL: ""
        )
        let chapter = ChapterMeta(index: 0, title: "第1话", url: "book/1/ch1")
        let images = [LegadoProvider.ResolvedMangaImage(index: 0, url: localPageURL, headers: [:])]

        try cache.registerChapter(images, for: book, chapter: chapter)
        let cached = cache.cachedChapterImages(for: book, chapter: chapter)
        XCTAssertEqual(cached?.count, 1)

        try FileManager.default.removeItem(at: localPageURL)
        XCTAssertNil(cache.cachedChapterImages(for: book, chapter: chapter))
    }
}

private final class AuditBatch3OPDSProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bodies: [String: Data] = [:]

    static func install(_ fixtures: [String: Data]) {
        lock.withLock { bodies = fixtures }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "batch3.opds.local"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let data = Self.lock.withLock({ Self.bodies[url.path] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: [
                "Content-Type": "application/epub+zip",
                "Content-Length": "\(data.count)"
            ]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
