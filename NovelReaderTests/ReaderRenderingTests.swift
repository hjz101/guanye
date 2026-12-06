import Observation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Real reader presentations hosted in a test window; these do not exercise system deep-link delivery.
@MainActor
final class ReaderRenderingTests: XCTestCase {
    func testChapterSyncCleanupOnlyClearsItsOwningReaderInstance() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let oldOwner = UUID()
        let newOwner = UUID()
        var receivedChapter: Int?
        fixture.tts.setChapterSyncHandler(owner: oldOwner) { _, _ in XCTFail("旧实例回调不应保留") }
        fixture.tts.setChapterSyncHandler(owner: newOwner) { _, index in receivedChapter = index }
        fixture.tts.clearChapterSyncHandler(owner: oldOwner)
        fixture.tts.onChapterSynced?(fixture.second.id, 1)
        XCTAssertEqual(receivedChapter, 1)
        fixture.tts.clearChapterSyncHandler(owner: newOwner)
        XCTAssertNil(fixture.tts.onChapterSynced)
    }

    func testReaderHUDAndSheetsFollowActualPaperAcrossOppositeAppAppearances() async throws {
        for scenario in Scenario.allCases {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            try fixture.configure(scenario)
            for presentation in [ReaderView.InitialPresentation.hud, .toc, .settings, .search] {
                let state = Presentation()
                let (window, host) = try hostReader(state, fixture: fixture, scenario: scenario, initial: presentation)
                state.book = fixture.first
                await expectEventually { state.readyBookID == fixture.first.id && state.scheme != nil && fixture.first.lastReadAt.timeIntervalSince1970 > 1 }
                await expectEventually { self.presentationIsStable(host, withSheet: presentation != .hud) }
                XCTAssertEqual(state.scheme, scenario.readerIsDark ? .dark : .light)
                XCTAssertEqual(fixture.settings.effectiveIsDark, scenario.readerIsDark)
                XCTAssertNotNil(host.presentedViewController)
                try capture(window, name: "reader-\(scenario.rawValue)-\(presentation)")
                state.book = nil
                await expectEventually { host.presentedViewController == nil }
                window.isHidden = true
            }
        }
    }

    func testItemPresentationReplacesBookModelAndTTSCallbackThenReopensCleanly() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.configure(.lightAppDarkPaper)
        let state = Presentation()
        let (window, host) = try hostReader(state, fixture: fixture, scenario: .lightAppDarkPaper, initial: .hud)
        defer { window.isHidden = true }
        state.book = fixture.first
        await expectEventually { fixture.first.lastReadAt.timeIntervalSince1970 > 1 && state.readyBookID == fixture.first.id }
        fixture.tts.onChapterSynced?(fixture.first.id, 1)
        await expectEventually { fixture.first.currentChapterIndex == 1 }
        state.book = fixture.second
        await expectEventually { fixture.second.lastReadAt.timeIntervalSince1970 > 1 && state.readyBookID == fixture.second.id }
        fixture.tts.onChapterSynced?(fixture.second.id, 1)
        await expectEventually { fixture.second.currentChapterIndex == 1 }
        XCTAssertEqual(fixture.first.currentChapterIndex, 1)
        fixture.tts.onChapterSynced?(fixture.first.id, 0)
        await settle()
        XCTAssertEqual(fixture.first.currentChapterIndex, 1)
        XCTAssertEqual(fixture.second.currentChapterIndex, 1)
        try capture(window, name: "reader-item-replaced-with-B")
        state.book = nil
        await expectEventually { host.presentedViewController == nil }
        state.readyBookID = nil
        fixture.second.currentChapterIndex = 0
        fixture.second.lastReadAt = Date(timeIntervalSince1970: 0)
        state.book = fixture.second
        await expectEventually { fixture.second.lastReadAt.timeIntervalSince1970 > 1 && state.readyBookID == fixture.second.id }
        fixture.tts.onChapterSynced?(fixture.second.id, 1)
        await expectEventually { fixture.second.currentChapterIndex == 1 }
        state.book = nil
        await expectEventually { host.presentedViewController == nil }
    }

    func testHundredTTSPositionChangesKeepProductionChapterStylesUnchanged() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.configure(.darkAppLightPaper)
        let state = Presentation()
        let vm = ReaderViewModel(book: fixture.first, modelContext: fixture.context, settings: fixture.settings)
        let (window, host) = try hostReader(state, fixture: fixture, scenario: .darkAppLightPaper, initial: .body, viewModels: [fixture.first.id: vm])
        defer { window.isHidden = true }
        state.book = fixture.first
        await expectEventually { !vm.currentChapterText.isEmpty && state.readyBookID == fixture.first.id }
        let builds = vm.verticalStyling.buildCount
        let compilations = vm.verticalStyling.ruleCompilationCount
        XCTAssertGreaterThan(compilations, 0)
        for index in 0..<100 {
            fixture.tts.currentParagraphIndex = index
            await Task.yield()
        }
        await settle()
        XCTAssertEqual(vm.verticalStyling.buildCount, builds)
        XCTAssertEqual(vm.verticalStyling.ruleCompilationCount, compilations)
        state.book = nil
        await expectEventually { host.presentedViewController == nil }
    }

    func testLatePreviousPresentationCannotRebindTTSAfterTheNewBookLoads() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.configure(.lightAppDarkPaper)
        let gate = ChapterGate()
        let oldVM = ReaderViewModel(book: fixture.first, modelContext: fixture.context, settings: fixture.settings, chapterResolver: { _ in try await gate.resolve() })
        var newChapterRequests: [Int: Int] = [:]
        let newVM = ReaderViewModel(book: fixture.second, modelContext: fixture.context, settings: fixture.settings, chapterResolver: { chapter in
            newChapterRequests[chapter.index, default: 0] += 1
            return ParsedStructuredChapter(plainText: chapter.cachedContent ?? "", comments: .empty)
        })
        let state = Presentation()
        let (window, host) = try hostReader(state, fixture: fixture, scenario: .lightAppDarkPaper, initial: .hud, viewModels: [fixture.first.id: oldVM, fixture.second.id: newVM])
        defer { window.isHidden = true }
        state.book = fixture.first
        await expectEventually { gate.requested }
        await expectEventually { self.presentationIsStable(host, withSheet: false) }
        state.book = fixture.second
        await expectEventually { fixture.second.lastReadAt.timeIntervalSince1970 > 1 && state.readyCounts[fixture.second.id, default: 0] >= 2 }
        XCTAssertEqual(newChapterRequests[0], 1)
        XCTAssertEqual(fixture.second.lastReadAt, state.firstReadyReadAt[fixture.second.id])
        XCTAssertNotNil(fixture.tts.onChapterSynced)
        gate.finish()
        await settle()
        XCTAssertTrue(oldVM.currentChapterText.isEmpty)
        fixture.tts.onChapterSynced?(fixture.second.id, 1)
        await expectEventually { fixture.second.currentChapterIndex == 1 }
        state.book = nil
        await expectEventually { host.presentedViewController == nil }
    }

    func testPrivacyEnvironmentInvalidatesBootstrapWithoutResumingAfterUnlock() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.configure(.lightAppDarkPaper)
        let gate = ChapterGate()
        let vm = ReaderViewModel(book: fixture.first, modelContext: fixture.context, settings: fixture.settings, chapterResolver: { _ in try await gate.resolve() })
        let state = Presentation()
        let (window, host) = try hostReader(state, fixture: fixture, scenario: .lightAppDarkPaper, initial: .body, viewModels: [fixture.first.id: vm])
        defer { window.isHidden = true }
        state.book = fixture.first
        await expectEventually { gate.requested && self.presentationIsStable(host, withSheet: false) }
        state.privacyLocked = true
        await expectEventually { vm.isPrivacyLocked }
        state.privacyLocked = false
        await expectEventually { !vm.isPrivacyLocked }
        gate.finish()
        await settle()
        XCTAssertTrue(vm.currentChapterText.isEmpty)
        XCTAssertNil(fixture.tts.onChapterSynced)
        XCTAssertEqual(vm.errorMessage, "阅读已暂停，请重试")
        XCTAssertEqual(fixture.first.lastReadAt, Date(timeIntervalSince1970: 0))
        try capture(window, name: "reader-privacy-paused-retry")
        state.book = nil
        await expectEventually { host.presentedViewController == nil }
    }

    private enum Scenario: String, CaseIterable {
        case lightAppDarkPaper, darkAppLightPaper, lightBaseLinkedDarkPaper
        var appScheme: ColorScheme { self == .darkAppLightPaper ? .dark : .light }
        var readerIsDark: Bool { self != .darkAppLightPaper }
    }

    @Observable final class Presentation {
        var book: Book?
        var scheme: ColorScheme?
        var readyBookID: UUID?
        @ObservationIgnored var readyCounts: [UUID: Int] = [:]
        @ObservationIgnored var firstReadyReadAt: [UUID: Date] = [:]
        var privacyLocked = false
    }

    private struct SchemeProbe: View {
        @Environment(\.colorScheme) var scheme
        let report: (ColorScheme) -> Void
        var body: some View {
            Color.clear.onAppear { report(scheme) }.onChange(of: scheme) { _, value in report(value) }
        }
    }

    private func hostReader(_ state: Presentation, fixture: Fixture, scenario: Scenario, initial: ReaderView.InitialPresentation, viewModels: [UUID: ReaderViewModel] = [:]) throws -> (UIWindow, UIViewController) {
        @Bindable var state = state
        let root = Color.clear
            .fullScreenCover(item: $state.book) { book in
                ReaderView(book: book, initialPresentation: initial, viewModel: viewModels[book.id], onReaderReady: {
                    state.readyCounts[book.id, default: 0] += 1
                    if state.firstReadyReadAt[book.id] == nil { state.firstReadyReadAt[book.id] = book.lastReadAt }
                    state.readyBookID = book.id
                })
                    .id(book.id)
                    .background(SchemeProbe { state.scheme = $0 })
                    .environment(\.appPrivacyLocked, state.privacyLocked)
            }
            .environment(fixture.settings).environment(fixture.manager).environment(fixture.api).environment(fixture.tts)
            .modelContainer(fixture.container)
            .preferredColorScheme(scenario.appScheme)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // UIKit detents use scene geometry; a cropped phone-sized iPad window clips real sheets.
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = scenario.appScheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    private func expectEventually(file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async {
        let result = await wait(predicate)
        XCTAssertTrue(result, file: file, line: line)
    }

    private func presentationIsStable(_ host: UIViewController, withSheet: Bool) -> Bool {
        guard let cover = host.presentedViewController,
              cover.viewIfLoaded?.window != nil,
              !cover.isBeingPresented,
              !cover.isBeingDismissed,
              cover.transitionCoordinator == nil else { return false }
        guard withSheet else { return true }
        guard let sheet = cover.presentedViewController,
              sheet.viewIfLoaded?.window != nil,
              !sheet.isBeingPresented,
              !sheet.isBeingDismissed,
              sheet.transitionCoordinator == nil else { return false }
        return true
    }

    private func wait(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return predicate()
    }
    private func settle() async { try? await Task.sleep(nanoseconds: 500_000_000) }

    private func capture(_ window: UIWindow, name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Task10-Reader-QA", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
        print("Reader acceptance: \(directory.path)")
    }

    @MainActor private final class Fixture {
        let suite = "test.reader.rendering." + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let defaults: UserDefaults
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let api: CustomAPIConfigStore
        let tts: TTSPlayer
        let container: ModelContainer
        let context: ModelContext
        let first: Book
        let second: Book
        init() throws {
            defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root)
            let rules = HighlightRuleStore(defaults: defaults)
            rules.rules = [HighlightRule(name: "铜鱼符", pattern: "铜鱼符", style: .underline)]
            settings = ReaderSettingsStore(defaults: defaults, themeManager: manager, highlightRuleStore: rules)
            settings.pageTurnMode = .vertical
            settings.keepScreenAwake = false
            settings.hideStatusBarWhileReading = false
            api = CustomAPIConfigStore(defaults: defaults)
            tts = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
            container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, BookSourceRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            context = ModelContext(container)
            first = Book(title: "长安夜雨 A", sourceType: .localTXT, totalChapters: 2, lastReadAt: Date(timeIntervalSince1970: 0))
            second = Book(title: "灯下旧书 B", sourceType: .localTXT, totalChapters: 2, lastReadAt: Date(timeIntervalSince1970: 0))
            for book in [first, second] {
                context.insert(book)
                book.chapters = (0..<2).map { index in
                    Chapter(index: index, title: "第\(index + 1)章 · \(book.title)", cachedContent: "灯火落在书页上，铜鱼符映着一线微光。\n他说：“夜深了，读完这段再休息。”\n窗外的风掠过长安城，故事还没有结束。", book: book)
                }
            }
            try context.save()
        }
        func configure(_ scenario: Scenario) throws {
            settings.followThemePaperColors = scenario == .lightBaseLinkedDarkPaper
            settings.theme = scenario == .lightAppDarkPaper ? .dark : .paper
            if scenario == .lightBaseLinkedDarkPaper {
                var pack = try manager.duplicatePack(ThemePack.builtInPacks[0], name: "深纸浅基底")
                pack.readerPaper.linkPaperColors = true
                pack.readerPaper.lightBackgroundHex = "#171614"
                pack.readerPaper.lightTextHex = "#E9E0CF"
                manager.updatePack(pack)
            }
        }
        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    @MainActor private final class ChapterGate {
        var requested = false
        private var continuation: CheckedContinuation<ParsedStructuredChapter, Error>?
        func resolve() async throws -> ParsedStructuredChapter {
            requested = true
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }
        func finish() {
            continuation?.resume(returning: ParsedStructuredChapter(plainText: "A 的旧正文", comments: .empty))
            continuation = nil
        }
    }
}
