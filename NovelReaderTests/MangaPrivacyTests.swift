import Observation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class MangaPrivacyTests: XCTestCase {
    func testInitiallyLockedMangaWaitsForExplicitReloadInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            let privacy = PrivacyState(locked: true)
            let gate = ChapterGate()
            let (window, _) = try host(fixture, privacy: privacy, gate: gate, scheme: scheme)
            await settle()
            XCTAssertEqual(gate.requests, 0)
            privacy.locked = false
            await settle()
            XCTAssertEqual(gate.requests, 0, "Unlock must not automatically resume loading")
            XCTAssertTrue(fixture.book.chapters.isEmpty)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            let name = "manga-awaiting-reload-\(scheme)"
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MediaPlayerAcceptance", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
            print("Media player acceptance: \(directory.path)")
            window.isHidden = true
        }
    }

    func testLockAndUnlockRejectLateTOCAndReopeningStartsFreshRequest() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let privacy = PrivacyState(locked: false)
        let gate = ChapterGate()
        let (window, _) = try host(fixture, privacy: privacy, gate: gate, scheme: .light)
        await wait { gate.requests == 1 }
        privacy.locked = true
        await settle()
        privacy.locked = false
        await settle()
        gate.resolve(title: "旧目录迟到结果")
        await settle()
        XCTAssertEqual(gate.requests, 1, "Unlock must not create another request")
        XCTAssertTrue(try fixture.context.fetch(FetchDescriptor<Chapter>()).isEmpty)
        XCTAssertEqual(fixture.book.totalChapters, 0)
        XCTAssertEqual(fixture.book.currentChapterIndex, 0)
        XCTAssertEqual(fixture.book.unreadUpdateCount, 3)
        XCTAssertEqual(fixture.book.lastReadAt, fixture.originalReadAt)
        window.isHidden = true

        // An explicit new opening owns a new view/load generation and may commit new data.
        let (reopened, _) = try host(fixture, privacy: privacy, gate: gate, scheme: .light)
        defer { reopened.isHidden = true }
        await wait { gate.requests == 2 }
        gate.resolve(title: "新目录")
        await settle()
        XCTAssertEqual(fixture.book.chapters.map(\.title), ["新目录"])
        XCTAssertEqual(fixture.book.totalChapters, 1)
    }

    func testLivePrivacyGateRejectsTOCBeforeEnvironmentRefresh() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let privacy = PrivacyState(locked: false)
        let gate = ChapterGate()
        let (window, _) = try host(fixture, privacy: privacy, gate: gate, scheme: .dark)
        defer { window.isHidden = true }
        await wait { gate.requests == 1 }
        fixture.player.setPrivacyLocked(true)
        gate.resolve(title: "锁定后的迟到目录")
        await settle()
        fixture.player.setPrivacyLocked(false)
        await settle()
        XCTAssertTrue(try fixture.context.fetch(FetchDescriptor<Chapter>()).isEmpty)
        XCTAssertEqual(fixture.book.totalChapters, 0)
        XCTAssertEqual(gate.requests, 1)
    }

    func testRapidLockUnlockRejectsTOCWithoutEnvironmentLockUpdate() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let privacy = PrivacyState(locked: false)
        let gate = ChapterGate()
        let (window, _) = try host(fixture, privacy: privacy, gate: gate, scheme: .light)
        defer { window.isHidden = true }
        await wait { gate.requests == 1 }
        fixture.player.setPrivacyLocked(true)
        fixture.player.setPrivacyLocked(false)
        gate.resolve(title: "快速锁解后的旧目录")
        await settle()
        XCTAssertFalse(privacy.locked, "The environment flag never observed the transient lock")
        XCTAssertTrue(try fixture.context.fetch(FetchDescriptor<Chapter>()).isEmpty)
        XCTAssertEqual(fixture.book.totalChapters, 0)
        XCTAssertEqual(fixture.book.lastReadAt, fixture.originalReadAt)
        XCTAssertEqual(fixture.book.unreadUpdateCount, 3)
        XCTAssertEqual(gate.requests, 1)
    }

    private func host(_ fixture: Fixture, privacy: PrivacyState, gate: ChapterGate, scheme: ColorScheme) throws -> (UIWindow, UIViewController) {
        let settings = ReaderSettingsStore(defaults: UserDefaults(suiteName: fixture.suite)!)
        let root = PrivacyManga(book: fixture.book, privacy: privacy, gate: gate)
            .environment(fixture.manager).environment(fixture.player)
            .environment(settings)
            .environment(\.colorScheme, scheme).modelContainer(fixture.container)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }
    private func wait(_ predicate: () -> Bool) async {
        for _ in 0..<1_000 {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertTrue(predicate(), "Manga fixture did not reach the expected state")
    }

    @MainActor @Observable
    fileprivate final class PrivacyState {
        var locked: Bool
        init(locked: Bool) { self.locked = locked }
    }

    @MainActor
    private final class ChapterGate {
        var requests = 0
        private var pending: CheckedContinuation<[ChapterMeta], Never>?
        func load() async -> [ChapterMeta] {
            requests += 1
            return await withCheckedContinuation { pending = $0 }
        }
        func resolve(title: String) {
            pending?.resume(returning: [ChapterMeta(index: 0, title: title, url: "fixture")])
            pending = nil
        }
    }

    private struct PrivacyManga: View {
        let book: Book
        let privacy: PrivacyState
        let gate: ChapterGate
        var body: some View {
            MangaReaderView(book: book, chapterResolver: { _ in await gate.load() })
                .environment(\.appPrivacyLocked, privacy.locked)
        }
    }

    @MainActor
    private final class Fixture {
        let root: URL
        let suite: String
        let manager: ThemeManager
        let player: TTSPlayer
        let container: ModelContainer
        let context: ModelContext
        let book = Book(title: "风起长安 · 漫画验收", sourceType: .legadoManga)
        let originalReadAt = Date(timeIntervalSince1970: 1_790_000_000)
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            suite = "test.manga.privacy." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets")))
            player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self])
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            context = ModelContext(container)
            book.lastReadAt = originalReadAt
            book.unreadUpdateCount = 3
            context.insert(book)
        }
        func cleanup() {
            player.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
