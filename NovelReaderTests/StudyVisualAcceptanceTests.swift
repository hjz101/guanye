import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Hosted production screens. Images verify appearance; they do not simulate swipe gestures.
@MainActor
final class StudyVisualAcceptanceTests: XCTestCase {
    func testListsSearchSourceTransferSettingsAndQuoteCardsRenderInBothModes() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            try await capture(NavigationStack { ReplaceRulesView() }, fixture, scheme, "rules-empty")
            fixture.insertRules()
            let (window, host) = try mount(NavigationStack { ReplaceRulesView() }, fixture, scheme)
            await settle()
            try snapshot(window, name: "rules-\(scheme)")
            // Drive the native switch when UIKit exposes it, and check the real binding.
            if let toggle = descendants(host.view).compactMap({ $0 as? UISwitch }).first {
                let enabledBefore = fixture.rules.map(\.isEnabled)
                toggle.setOn(!toggle.isOn, animated: false)
                toggle.sendActions(for: .valueChanged)
                await settle()
                XCTAssertNotEqual(fixture.rules.map(\.isEnabled), enabledBefore)
            }
            unmount(window)
            fixture.removeRules()
            try await capture(NavigationStack { BookSourceManagerView() }, fixture, scheme, "sources", bottom: true)
            try await capture(ReaderTOCView(chapters: fixture.chapters, currentChapterIndex: 1, onSelectChapter: { _ in }), fixture, scheme, "toc")
            let matches = ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: fixture.chapters[0].title,
                content: "第一章 雨夜\n\n长安的雨落在纸窗上。她记起了长安旧事。", needle: "长安", limit: 4)
            XCTAssertFalse(matches.isEmpty)
            try await capture(InBookSearchSheet(book: fixture.book, chapters: fixture.chapters,
                initialQuery: "长安", initialMatches: matches, onSelectMatch: { _ in }), fixture, scheme, "search")
            try await capture(SourceSwitchSheet(book: fixture.book, currentChapterTitle: "雨夜",
                initialCandidates: fixture.candidates, onSourceSwitched: {}), fixture, scheme, "switch")
            try await capture(NavigationStack { WiFiTransferView(startsServer: false, initialError: "端口暂不可用，请重试") }, fixture, scheme, "wifi-error")
            try await capture(NavigationStack { CustomAPISettingsView() }, fixture, scheme, "api-settings")
            for style in QuoteCardSheet.CardStyle.allCases {
                try await capture(QuoteCardSheet(excerpt: "一灯如豆，照见万卷书。\n长安的雨落在纸窗上。", noteText: "雨夜重读，记下一页温柔。",
                    bookTitle: "长安夜雨", author: "示例作者", chapterTitle: "第一章 雨夜", date: Date(timeIntervalSince1970: 1_796_515_200), initialStyle: style),
                    fixture, scheme, "quote-\(style.id)")
            }
        }
    }

    func testRealHardcoversAndDiscoverThumbRenderWithAndWithoutLocalCover() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            let palette = fixture.manager.resolvedPalette(colorScheme: scheme)
            let content = VStack(spacing: 24) {
                StudyPageHeader(subtitle: "本地 TXT 与已导入封面", title: "书封材质", palette: palette)
                HStack(alignment: .top, spacing: 16) {
                    ForEach(CoverlessBookStyle.allCases) { style in
                        VStack {
                            HardcoverBookView(book: fixture.book, explicitCoverStyle: style)
                                .frame(width: 100, height: 153)
                            Text(style.displayName).font(.caption2).foregroundStyle(palette.inkSecondary)
                        }
                    }
                }
                HStack(alignment: .top, spacing: 24) {
                    HardcoverBookView(book: fixture.coveredBook).frame(width: 132, height: 198)
                    DiscoverHardcoverThumb(title: "山河入梦", author: "示例作者", coverURL: nil,
                        badge: "更新", palette: palette).frame(width: 132, height: 198)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .studyCanvas(palette)
            try await capture(content, fixture, scheme, "covers")
        }
    }

    private func capture<V: View>(_ view: V, _ fixture: Fixture, _ scheme: ColorScheme, _ name: String, bottom: Bool = false) async throws {
        let (window, host) = try mount(view, fixture, scheme)
        defer { unmount(window) }
        await settle()
        try snapshot(window, name: "\(name)-\(scheme)")
        if bottom, let scroll = descendants(host.view).compactMap({ $0 as? UIScrollView }).max(by: { $0.contentSize.height < $1.contentSize.height }) {
            scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
            await settle()
            try snapshot(window, name: "\(name)-bottom-\(scheme)")
        }
    }

    private func mount<V: View>(_ view: V, _ fixture: Fixture, _ scheme: ColorScheme) throws -> (UIWindow, UIViewController) {
        let root = view.environment(fixture.manager).environment(fixture.settings).environment(fixture.api)
            .environment(fixture.tts).modelContainer(fixture.container).environment(\.colorScheme, scheme)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    private func unmount(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }
    private func settle() async { try? await Task.sleep(nanoseconds: 500_000_000) }
    private func descendants(_ view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants($0) } }
    private func snapshot(_ window: UIWindow, name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("StudyVisualAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
        print("Study acceptance: \(directory.path)")
    }

    @MainActor private final class Fixture {
        let suite = "test.study.acceptance." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let api: CustomAPIConfigStore
        let tts = TTSPlayer()
        let container: ModelContainer
        let book = Book(title: "长安夜雨", author: "示例作者", sourceType: .localTXT, currentChapterIndex: 1, totalChapters: 12)
        let coveredBook = Book(title: "山河入梦", author: "示例作者", sourceType: .localTXT, coverLocalPath: "acceptance.png", totalChapters: 9)
        var rules: [ReplaceRule] = []
        var chapters: [Chapter] { book.sortedChapters }
        var candidates: [SearchBookResult] {
            ["松风书屋", "纸上长安"].enumerated().map { index, name in
                SearchBookResult(id: "fixture-\(index)", title: book.title, author: book.author, intro: "雨夜里的一卷旧书", coverURL: nil,
                    bookURL: "https://fixture\(index).invalid/book", tocURL: "", latestChapter: "第十二章 归舟", sourceName: name,
                    sourceIdentifier: "https://fixture\(index).invalid", sourceType: .legadoSource)
            }
        }
        init() throws {
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: directory,
                assetStore: ThemeAssetStore(directoryURL: directory.appendingPathComponent("Assets")))
            settings = ReaderSettingsStore(defaults: defaults)
            api = CustomAPIConfigStore(defaults: defaults)
            api.useMockMode = false
            api.baseURL = "https://api.example.invalid"
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
            container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            container.mainContext.insert(book)
            container.mainContext.insert(coveredBook)
            for index in 0..<12 {
                container.mainContext.insert(Chapter(index: index, title: "第\(index + 1)章 " + (index == 1 ? "长安夜雨里的故人" : "纸上山河"),
                    cachedContent: index.isMultiple(of: 2) ? "已缓存的章节正文" : nil, book: book))
            }
            for index in 0..<4 {
                container.mainContext.insert(BookSourceRecord(sourceURL: "https://fixture\(index).invalid", name: "长安书屋 · \(index + 1)",
                    groupName: "验收书源", enabled: !index.isMultiple(of: 2), rawJSON: "{}"))
            }
            try container.mainContext.save()
            let coverDirectory = LocalFileStorage.booksRootDirectory.appendingPathComponent(coveredBook.id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
            let cover = UIGraphicsImageRenderer(size: CGSize(width: 264, height: 396)).image { context in
                UIColor(AppSkinPalette.covers.threadTop).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 264, height: 396))
                ("山河\n入梦" as NSString).draw(in: CGRect(x: 65, y: 85, width: 140, height: 210), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 48, weight: .medium), .foregroundColor: UIColor(AppSkinPalette.covers.titleInk)
                ])
            }
            try XCTUnwrap(cover.pngData()).write(to: coverDirectory.appendingPathComponent("acceptance.png"))
        }
        func insertRules() {
            rules = [ReplaceRule(name: "清除广告水印", pattern: "广告.*", scope: "长安夜雨"),
                ReplaceRule(name: "整理多余空格", pattern: "  ", replacement: " ", isRegex: false, isEnabled: false)]
            for rule in rules { container.mainContext.insert(rule) }
            try? container.mainContext.save()
        }
        func removeRules() {
            for rule in rules { container.mainContext.delete(rule) }
            try? container.mainContext.save()
            rules = []
        }
        func cleanup() {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: LocalFileStorage.booksRootDirectory.appendingPathComponent(coveredBook.id.uuidString))
        }
    }
}
