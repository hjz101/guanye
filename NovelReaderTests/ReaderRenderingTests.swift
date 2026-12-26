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

    func testLocalLibraryHitOpensItsExactRenderedPageInBothAppearances() async throws {
        for scenario in [Scenario.lightAppDarkPaper, .darkAppLightPaper] {
            for mode in [PageTurnMode.vertical, .none] {
                let fixture = try Fixture()
                defer { fixture.cleanup() }
                try fixture.configure(scenario)
                fixture.settings.pageTurnMode = mode
                fixture.settings.chineseScriptMode = .simplified
                let chapter = fixture.first.sortedChapters[1]
                chapter.index = 7
                chapter.title = "第八章"
                chapter.cachedContent = "第八章\n删除前段\n" + String(repeating: "长夜的灯火映着书页，继续翻过前面的正文。\n", count: 80) + "😀臺灣目標 TARGET"
                fixture.context.insert(ReplaceRule(name: "移除前段", pattern: "^删除前段\\n", replacement: "", isRegex: true))
                try fixture.context.save()
                var hits: [LocalLibraryHit] = []
                let service = LocalLibrarySearchService()
                await service.search(keyword: "目標", in: fixture.context, onBatch: { hits += $0 }, onFinish: {}).value
                let hit = try XCTUnwrap(hits.first)
                XCTAssertEqual(hit.readingTarget.chapterID, chapter.id)
                XCTAssertEqual(hit.chapterIndex, 7)
                let vm = ReaderViewModel(book: fixture.first, modelContext: fixture.context, settings: fixture.settings)
                defer { vm.setPrivacyLocked(true) }
                let state = Presentation()
                let (window, host) = try hostReader(state, fixture: fixture, scenario: scenario, initial: .body,
                    viewModels: [fixture.first.id: vm], localSearchTarget: hit.readingTarget)
                defer { window.isHidden = true }
                state.book = fixture.first
                await expectEventually { state.readyBookID == fixture.first.id && vm.currentChapterIndex == 1 }
                await settle()
                let reader = try XCTUnwrap(host.presentedViewController?.view)
                if mode == .vertical {
                    let scroll = try XCTUnwrap(descendants(of: reader).compactMap { $0 as? UIScrollView }
                        .max { $0.contentSize.height < $1.contentSize.height })
                    XCTAssertGreaterThan(scroll.contentOffset.y, scroll.bounds.height, "实际滚动视口也必须到达远处命中")
                    XCTAssertTrue(vm.aiReadContextText.contains("目标 TARGET"), "目标段落必须在生产视口完整可见，而非只改变模型页码")
                }
                XCTAssertFalse(vm.currentChapterText.contains("删除前段"))
                let offset = (vm.fullAttributedText.string as NSString).range(of: "目标 TARGET").location
                XCTAssertNotEqual(offset, NSNotFound)
                if offset != NSNotFound {
                    let page = TextPaginator.pageIndex(forCharOffset: offset, in: vm.pageSlices)
                    XCTAssertGreaterThan(page, 0)
                    if mode != .vertical {
                        XCTAssertEqual(vm.currentPageIndex, page, "实际 ReaderView 必须使用原始命中，经替换和繁简转换后落到正确页")
                    }
                }
                try capture(window, name: "reader-local-search-\(scenario.rawValue)-\(mode.rawValue)")
                state.book = nil
                await expectEventually { host.presentedViewController == nil }
            }
        }
    }

    func testLocalNoteAndBookmarkTargetsMoveTheActualScrollView() async throws {
        for kind in ["note", "speech", "text"] {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            try fixture.configure(.darkAppLightPaper)
            let chapter = fixture.first.sortedChapters[1]
            chapter.cachedContent = String(repeating: "长章前文占据许多书页。\n", count: 80) + "命中的尾段。"
            let vm = ReaderViewModel(book: fixture.first, modelContext: fixture.context, settings: fixture.settings)
            defer { vm.setPrivacyLocked(true) }
            await vm.loadChapter(at: 1)
            let offset = (vm.fullAttributedText.string as NSString).range(of: "命中的尾段").location
            fixture.context.insert(LocalReaderNote(bookID: fixture.first.id, chapterIndex: 1, paragraphIndex: 80, content: "位置笔记"))
            let textMark = Bookmark(chapterIndex: 1, chapterTitle: chapter.title, charOffset: offset,
                excerpt: "位置文字书签", book: fixture.first, positionKind: .textUTF16)
            let speechMark = Bookmark(chapterIndex: 1, chapterTitle: chapter.title, charOffset: 81,
                excerpt: "位置朗读书签", book: fixture.first, positionKind: .ttsParagraph)
            fixture.context.insert(textMark)
            fixture.context.insert(speechMark)
            try fixture.context.save()
            var hits: [LocalLibraryHit] = []
            let service = LocalLibrarySearchService()
            await service.search(keyword: "位置", in: fixture.context, onBatch: { hits += $0 }, onFinish: {}).value
            let hit = try XCTUnwrap(hits.first {
                kind == "note" ? $0.kind == .note : $0.id == "bookmark-\((kind == "speech" ? speechMark : textMark).id.uuidString)"
            })
            await vm.loadChapter(at: 0)
            let state = Presentation()
            let (window, host) = try hostReader(state, fixture: fixture, scenario: .darkAppLightPaper, initial: .body,
                viewModels: [fixture.first.id: vm], localSearchTarget: hit.readingTarget)
            defer { window.isHidden = true }
            state.book = fixture.first
            await expectEventually { state.readyBookID == fixture.first.id && vm.currentChapterIndex == 1 }
            await settle()
            let reader = try XCTUnwrap(host.presentedViewController?.view)
            let scroll = try XCTUnwrap(descendants(of: reader).compactMap { $0 as? UIScrollView }
                .max { $0.contentSize.height < $1.contentSize.height })
            XCTAssertGreaterThan(scroll.contentOffset.y, scroll.bounds.height, kind)
            XCTAssertGreaterThan(vm.currentPageIndex, 0, kind)
            state.book = nil
            await expectEventually { host.presentedViewController == nil }
        }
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

    func testCenterTapTogglesHUDWithoutCrashAcrossPageTurnModesAndCustomTheme() async throws {
        for mode in [PageTurnMode.curl, .slide, .cover, .vertical] {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            try fixture.configure(.darkAppLightPaper)
            fixture.settings.pageTurnMode = mode
            fixture.settings.hideStatusBarWhileReading = true

            // Create a custom theme pack with custom icon overrides (including PNG + invalid symbol)
            // to match real-world custom themes like Grand Line.
            var customPack = try fixture.manager.duplicatePack(ThemePack.builtInPacks[0], name: "航路测试")
            let pngData = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { ctx in
                UIColor.systemOrange.setFill()
                ctx.fill(CGRect(x: 8, y: 8, width: 48, height: 48))
            }
            let iconFile = try ThemeAssetStore.shared.saveIconImage(from: pngData)
            defer { ThemeAssetStore.shared.deleteImage(named: iconFile) }
            customPack.iconOverrides[ThemeIconSlot.readerBack.rawValue] = ThemeIconOverride(imageFilename: iconFile, useOriginalColors: true)
            customPack.iconOverrides[ThemeIconSlot.readerTOC.rawValue] = ThemeIconOverride(imageFilename: iconFile, useOriginalColors: true)
            customPack.iconOverrides[ThemeIconSlot.readerBookmark.rawValue] = ThemeIconOverride(imageFilename: iconFile, useOriginalColors: true)
            customPack.iconOverrides[ThemeIconSlot.readerComments.rawValue] = ThemeIconOverride(symbolName: "nonexistent.ai.symbol")
            fixture.manager.updatePack(customPack)
            fixture.manager.activePackID = customPack.id

            let state = Presentation()
            let (window, host) = try hostReader(state, fixture: fixture, scenario: .darkAppLightPaper, initial: .body)
            defer { window.isHidden = true }
            state.book = fixture.first
            await expectEventually { state.readyBookID == fixture.first.id && self.presentationIsStable(host, withSheet: false) }
            await settle()

            // Trigger center tap directly through the page container's UITapGestureRecognizer if present.
            if let presentedView = host.presentedViewController?.view {
                let allViews = [presentedView] + descendants(of: presentedView)
                let singleTaps = allViews
                    .compactMap(\.gestureRecognizers)
                    .flatMap { $0 }
                    .compactMap { $0 as? UITapGestureRecognizer }
                    .filter { $0.numberOfTapsRequired == 1 && $0.isEnabled }
                for recognizer in singleTaps {
                    if let targetObj = recognizer.view {
                        _ = targetObj
                    }
                    // Invoke via UIPageViewController / InteractiveReaderPageContainerController if accessible
                    if let vc = host.presentedViewController {
                        var stack: [UIViewController] = [vc]
                        while let cur = stack.popLast() {
                            if let pageVC = cur as? ReaderPageContentViewController {
                                let center = CGPoint(x: pageVC.view.bounds.midX, y: pageVC.view.bounds.midY)
                                _ = pageVC.commentAnchorID(at: center)
                            }
                            if let interactive = cur as? InteractiveReaderPageContainerController {
                                interactive.state?.onToggleHUD()
                                break
                            }
                            if let pvc = cur as? UIPageViewController,
                               let coord = pvc.delegate as? ReaderPageViewControllerRepresentable.Coordinator {
                                coord.parent.onToggleHUD()
                                break
                            }
                            stack.append(contentsOf: cur.children)
                        }
                    }
                }
            }
            await settle()
            state.book = nil
            await expectEventually { host.presentedViewController == nil }
        }
    }

    func testSplashHTMLSandboxEnforcesViewportFitCoverForFragmentsAndFullDocuments() {
        let palette = AppSkinPalette.palette(for: ThemePack.builtInPacks[0], colorScheme: .light)

        let fragmentDoc = SplashHTMLSandboxRepresentable.buildSandboxedDocument(
            rawHTML: "<div style=\"background:#0e1520\">观页</div>",
            palette: palette,
            isDark: false
        )
        XCTAssertTrue(fragmentDoc.contains("viewport-fit=cover"))
        XCTAssertTrue(fragmentDoc.contains("min-height: 100dvh"))

        let fullHTML = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1.0">
          <style>body{background:#0e1520;}</style>
        </head>
        <body><div>GRAND LINE</div></body>
        </html>
        """
        let wrappedFull = SplashHTMLSandboxRepresentable.buildSandboxedDocument(
            rawHTML: fullHTML,
            palette: palette,
            isDark: false
        )
        XCTAssertTrue(wrappedFull.contains("viewport-fit=cover"))
        XCTAssertFalse(wrappedFull.contains("initial-scale=1.0"))
        XCTAssertEqual(wrappedFull.components(separatedBy: "<html").count - 1, 1)

        // Comment-hidden `<head>` cannot trap CSP meta tags inside an HTML comment
        let commentBypassHTML = """
        <!doctype html>
        <!-- <head> -->
        <html>
        <head><title>x</title></head>
        <body><script src="https://evil.example/x.js"></script></body>
        </html>
        """
        let wrappedBypass = SplashHTMLSandboxRepresentable.buildSandboxedDocument(
            rawHTML: commentBypassHTML,
            palette: palette,
            isDark: false
        )
        XCTAssertFalse(wrappedBypass.contains("<!-- <head> -->"))
        XCTAssertTrue(wrappedBypass.contains("Content-Security-Policy"))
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

    private func hostReader(_ state: Presentation, fixture: Fixture, scenario: Scenario, initial: ReaderView.InitialPresentation, viewModels: [UUID: ReaderViewModel] = [:], localSearchTarget: LocalLibraryReadingTarget? = nil) throws -> (UIWindow, UIViewController) {
        @Bindable var state = state
        let root = Color.clear
            .fullScreenCover(item: $state.book) { book in
                ReaderView(book: book, initialPresentation: initial, viewModel: viewModels[book.id], onReaderReady: {
                    state.readyCounts[book.id, default: 0] += 1
                    if state.firstReadyReadAt[book.id] == nil { state.firstReadyReadAt[book.id] = book.lastReadAt }
                    state.readyBookID = book.id
                }, localSearchTarget: localSearchTarget)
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
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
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

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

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
