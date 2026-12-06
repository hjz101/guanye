import Observation
import SwiftData
import SwiftUI
import UIKit
import Vision
import XCTest
@testable import NovelReader

/// Production hosted views; these fixtures verify rendering and presentation, not device playback or gestures.
@MainActor
final class MediaPlayerRenderingTests: XCTestCase {
    func testVideoErrorHUDRendersInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            let book = Book(title: "长安十二时辰 · 视频验收", sourceType: .legadoVideo)
            fixture.context.insert(book)
            let (window, _) = try hostView(VideoPlayerView(book: book), fixture: fixture, scheme: scheme)
            defer { window.isHidden = true }
            await settle()
            let image = try capture(window, name: "video-error-\(scheme)")
            let text = try visibleText(in: image)
            XCTAssertTrue(text.contains("当前作品暂无可播放剧集"), text)
            XCTAssertTrue(text.contains("重试当前集"), text)
        }
    }

    func testAudioNotesPresentRealNativeListInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.prepareAudioNotes()
        for scheme in [ColorScheme.light, .dark] {
            let (window, host) = try hostView(AudiobookPlayerView(showAudioNotes: true), fixture: fixture, scheme: scheme)
            await settle()
            let presented = try XCTUnwrap(host.presentedViewController, "The production audio notes sheet must be presented")
            let lists = descendants(of: presented.view).filter { $0 is UICollectionView || $0 is UITableView }
            XCTAssertFalse(lists.isEmpty, "The notes retain a native List and its swipe-action container")
            let image = try capture(window, name: "audio-notes-\(scheme)")
            let text = try visibleText(in: image)
            XCTAssertTrue(text.contains("声音时间点笔记"), text)
            XCTAssertTrue(text.contains("风雪夜归人"), text)
            await withCheckedContinuation { continuation in
                presented.dismiss(animated: false) { continuation.resume() }
            }
            window.isHidden = true
        }
    }

    func testVideoInitiallyLockedDoesNotBootstrapWhenUnlocked() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            let privacy = PrivacyState()
            let book = Book(title: "隐私暂停的视频", sourceType: .legadoVideo)
            fixture.context.insert(book)
            let (window, _) = try hostView(PrivacyVideo(book: book, privacy: privacy), fixture: fixture, scheme: scheme)
            defer { window.isHidden = true }
            await settle()
            privacy.locked = false
            await settle()
            let image = try capture(window, name: "video-unlocked-awaiting-play-\(scheme)")
            // On iPad the controls occupy a small fraction of the full screenshot.
            // Recognize the actual center overlay at its native pixel resolution.
            let text = try visibleText(in: image, normalizedCrop: CGRect(x: 0.2, y: 0.35, width: 0.6, height: 0.3))
            XCTAssertTrue(text.contains("视频播放已暂停"), text)
            XCTAssertTrue(text.contains("继续视频"), text)
            XCTAssertFalse(text.contains("当前作品暂无可播放剧集"), "Unlock must wait for explicit Play instead of bootstrapping the video")
        }
    }

    func testRapidVideoLockUnlockRejectsLateTOCWithoutEnvironmentUpdate() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let book = Book(title: "快速锁解的视频", sourceType: .legadoVideo)
        book.unreadUpdateCount = 3
        let originalReadAt = Date(timeIntervalSince1970: 1_790_000_000)
        book.lastReadAt = originalReadAt
        fixture.context.insert(book)
        let gate = ChapterGate()
        let (window, _) = try hostView(VideoPlayerView(book: book, chapterResolver: { _ in await gate.load() }), fixture: fixture, scheme: .dark)
        defer { window.isHidden = true }
        for _ in 0..<1_000 where gate.requests == 0 {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertEqual(gate.requests, 1)
        fixture.player.setPrivacyLocked(true)
        fixture.player.setPrivacyLocked(false)
        gate.resolve()
        await settle()
        XCTAssertTrue(try fixture.context.fetch(FetchDescriptor<Chapter>()).isEmpty)
        XCTAssertEqual(book.totalChapters, 0)
        XCTAssertEqual(book.lastReadAt, originalReadAt)
        XCTAssertEqual(book.unreadUpdateCount, 3)
        XCTAssertEqual(gate.requests, 1)
    }

    private func hostView<V: View>(_ view: V, fixture: Fixture, scheme: ColorScheme) throws -> (UIWindow, UIViewController) {
        let root = view.environment(fixture.manager).environment(fixture.settings).environment(fixture.player)
            .environment(\.colorScheme, scheme).modelContainer(fixture.container)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    // A hosted unit-test view has no external accessibility client. Inspect actual rendered text.
    private func visibleText(in image: UIImage, normalizedCrop: CGRect? = nil) throws -> String {
        var cgImage = try XCTUnwrap(image.cgImage)
        if let crop = normalizedCrop {
            let bounds = CGRect(x: crop.minX * CGFloat(cgImage.width), y: crop.minY * CGFloat(cgImage.height),
                                width: crop.width * CGFloat(cgImage.width), height: crop.height * CGFloat(cgImage.height))
            cgImage = try XCTUnwrap(cgImage.cropping(to: bounds))
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }
            .joined().replacingOccurrences(of: " ", with: "") ?? ""
    }

    private func capture(_ window: UIWindow, name: String) throws -> UIImage {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MediaPlayerAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
        print("Media player acceptance: \(directory.path)")
        return image
    }

    @Observable
    fileprivate final class PrivacyState { var locked = true }

    private struct PrivacyVideo: View {
        let book: Book
        let privacy: PrivacyState
        var body: some View { VideoPlayerView(book: book).environment(\.appPrivacyLocked, privacy.locked) }
    }

    @MainActor
    private final class ChapterGate {
        var requests = 0
        private var pending: CheckedContinuation<[ChapterMeta], Never>?
        func load() async -> [ChapterMeta] {
            requests += 1
            return await withCheckedContinuation { pending = $0 }
        }
        func resolve() {
            pending?.resume(returning: [ChapterMeta(index: 0, title: "旧目录", url: "fixture")])
            pending = nil
        }
    }

    @MainActor
    private final class Fixture {
        let root: URL
        let suite: String
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let player: TTSPlayer
        let container: ModelContainer
        let context: ModelContext

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            suite = "test.media.rendering." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets")))
            settings = ReaderSettingsStore(defaults: defaults)
            let config = TTSEngineConfigStore(defaults: defaults)
            config.activeEngine = .system
            player = TTSPlayer(engineConfig: config)
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                                 ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            context = ModelContext(container)
        }

        func prepareAudioNotes() {
            let book = Book(title: "雪中书简", author: "顾行舟", sourceType: .localTXT)
            let chapter = Chapter(index: 0, title: "第一章 · 风雪夜归人", url: "0", book: book)
            chapter.cachedContent = "灯火照见归途，也照见旧日的书页。"
            let note = Bookmark(chapterIndex: 0, chapterTitle: chapter.title, charOffset: 125,
                                excerpt: "灯火照见归途，也照见旧日的书页。", book: book)
            context.insert(book); context.insert(chapter); context.insert(note)
            player.startBookPlayback(book: book, chapters: [chapter], chapterIndex: 0, chapterTitle: chapter.title,
                text: chapter.cachedContent!, modelContext: context, settings: settings,
                apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true))
            player.togglePlayPause()
        }

        func cleanup() {
            player.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
