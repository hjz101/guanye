import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
import ZIPFoundation
@testable import NovelReader

/// Guards the local import entry points that are shared by the bookshelf picker, Wi-Fi transfer,
/// and document opening: PDF and CBZ must go through the same `AppFileImport.prepare` path.
final class LocalDocumentImportRegressionTests: XCTestCase {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testInfoPlistRegistersPDFAndCBZDocumentTypes() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let types = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        let declared = Set(types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        XCTAssertTrue(declared.contains("com.adobe.pdf"))
        XCTAssertTrue(declared.contains("com.comicbook.cbz"))
        let exported = info["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
        XCTAssertTrue(exported.contains { $0["UTTypeIdentifier"] as? String == "com.comicbook.cbz" })
    }

    func testPrepareImportsPDFAsLocalPDFBook() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sample.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let data = renderer.pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            context.beginPage()
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        try data.write(to: url)

        let imported = try await AppFileImport.prepare(url)
        let unwrapped = try XCTUnwrap(imported)
        defer { LocalFileStorage.deleteBookFiles(for: unwrapped.bookID) }

        XCTAssertEqual(unwrapped.sourceType, .localPDF)
        XCTAssertEqual(unwrapped.chapters.count, 1)
        XCTAssertEqual(unwrapped.chapters.first?.url, "page:0")
    }

    @MainActor
    func testPrepareImportsCBZAsLocalMangaBook() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sample.cbz")
        let archive = try Archive(url: url, accessMode: .create)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try XCTUnwrap(
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format)
                .image { context in
                    UIColor.brown.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
                }
                .pngData()
        )
        for name in ["page2.png", "page1.png"] {
            try archive.addEntry(
                with: name,
                type: .file,
                uncompressedSize: Int64(png.count),
                compressionMethod: .deflate
            ) { position, size in
                png.subdata(in: Int(position)..<min(png.count, Int(position) + size))
            }
        }

        let imported = try await AppFileImport.prepare(url)
        let unwrapped = try XCTUnwrap(imported)
        defer { LocalFileStorage.deleteBookFiles(for: unwrapped.bookID) }

        XCTAssertEqual(unwrapped.sourceType, .localCBZ)
        XCTAssertEqual(unwrapped.chapters.count, 1)
        let pages = try XCTUnwrap(unwrapped.chapters.first?.url).split(separator: "\n").map(String.init)
        XCTAssertEqual(pages, ["page1.png", "page2.png"])

        let container = try ModelContainer(for: Book.self, BookSourceRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        try AppFileImport.commitBook(unwrapped, originalURL: url, modelContext: context)
        let book = try XCTUnwrap(context.fetch(FetchDescriptor<Book>()).first)
        XCTAssertTrue(book.isMangaBook, "The bookshelf must route this book directly to MangaReaderView")
        let suite = "cbz-bookshelf.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("themes"))
        let player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
        defer { player.stop() }
        let item = LegadoProvider.ResolvedMangaImage(index: 0, url: try XCTUnwrap(LocalCBZProvider().imageURLs(for: book.id, pageList: book.sortedChapters[0].url).first), headers: [:])
        let reader = MangaReaderView(book: book)
            .environment(manager).environment(player).environment(ReaderSettingsStore(defaults: defaults))
            .modelContainer(container)
        let host = UIHostingController(rootView: reader)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        for _ in 0..<200 where MangaImageCache.shared.memoryImage(for: item) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let image = try XCTUnwrap(MangaImageCache.shared.memoryImage(for: item), "Opening a persisted CBZ without a remote source must load and decode page 1")
        XCTAssertEqual(image.cgImage?.width, 2)
        XCTAssertEqual(image.cgImage?.height, 2)
        XCTAssertEqual(book.sourceType, .localCBZ)
        let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults))
        await vm.loadInitialChapter()
        XCTAssertEqual(vm.detectedMangaImages?.first?.url, item.url)
        XCTAssertFalse(vm.isChapterLoadInFlight)
        XCTAssertFalse(vm.isLoading)
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testLocalMangaImageFetchHonorsCancellationAndCachesDecodedImageInMemory() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("page.png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 3, height: 4), format: format).image { _ in }.pngData())
        try data.write(to: url)
        let cache = MangaImageCache(directory: root.appendingPathComponent("cache"))
        let item = LegadoProvider.ResolvedMangaImage(index: 0, url: url, headers: [:])
        let cancelled = Task { try await cache.fetchImage(item) }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled local fetch must not publish") } catch is CancellationError {}
        XCTAssertNil(cache.memoryImage(for: item))
        let image = try await cache.fetchImage(item)
        XCTAssertEqual(image.cgImage?.width, 3)
        XCTAssertEqual(image.cgImage?.height, 4)
        try FileManager.default.removeItem(at: url)
        let cached = try await cache.fetchImage(item)
        XCTAssertTrue(image === cached)
        cache.clearCache()
        XCTAssertNil(cache.memoryImage(for: item))
    }

    func testInfoPlistRegistersZIPFontAndThemeDocumentTypes() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let types = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        let declared = Set(types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        XCTAssertTrue(declared.contains("public.zip-archive"))
        XCTAssertTrue(declared.contains("public.font"))
        XCTAssertTrue(declared.contains("com.novelreader.qtheme"))
        XCTAssertTrue(declared.contains("com.novelreader.splash"))
        XCTAssertTrue(declared.contains("com.novelreader.loader"))
        XCTAssertTrue(declared.contains("com.novelreader.widget"))
    }

    @MainActor
    func testPrepareExternalHandlesBOMBookSourceAndThemeJSON() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "ext-json.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let container = try ModelContainer(
            for: Book.self, Chapter.self, BookSourceRecord.self, ReplaceRule.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let themeManager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("themes"))
        let settings = ReaderSettingsStore(defaults: defaults)

        // 1. UTF-8 BOM book source JSON
        let bom = Data([0xEF, 0xBB, 0xBF])
        let sourceJSON = """
        [{"bookSourceName":"测试BOM书源","bookSourceUrl":"https://bom.example.com","bookSourceType":0,"enabled":true}]
        """
        let sourceURL = root.appendingPathComponent("bom_source.json")
        try (bom + Data(sourceJSON.utf8)).write(to: sourceURL)

        let preparedSource = try await AppFileImport.prepareExternal(sourceURL)
        let sourceOutcome = try AppFileImport.commitPreparedExternal(
            preparedSource,
            originalURL: sourceURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertTrue(sourceOutcome.message.contains("1 条书源"))
        let savedSources = try context.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertEqual(savedSources.count, 1)
        XCTAssertEqual(savedSources.first?.name, "测试BOM书源")
        XCTAssertEqual(savedSources.first?.enabled, false)

        // 2. Plain JSON theme file
        let themePack = ThemePack(name: "外部JSON主题")
        let themeURL = root.appendingPathComponent("external_theme.json")
        try JSONEncoder().encode(themePack).write(to: themeURL)

        let preparedTheme = try await AppFileImport.prepareExternal(themeURL)
        let themeOutcome = try AppFileImport.commitPreparedExternal(
            preparedTheme,
            originalURL: themeURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertTrue(themeOutcome.message.contains("外部JSON主题"))
        XCTAssertTrue(themeManager.customPacks.contains(where: { $0.name == "外部JSON主题" }))
    }

    @MainActor
    func testPrepareExternalImportsZIPThemeMixedBooksAndComic() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "ext-zip.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let container = try ModelContainer(
            for: Book.self, Chapter.self, BookSourceRecord.self, ReplaceRule.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let themeManager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("themes"))
        let settings = ReaderSettingsStore(defaults: defaults)

        // 1. `.zip` containing a theme.json (e.g. .qtheme renamed to .zip)
        let themeZIP = root.appendingPathComponent("renamed_theme.zip")
        do {
            let archive = try Archive(url: themeZIP, accessMode: .create)
            let manifest = try JSONEncoder().encode(ThemePack(name: "ZIP主题包"))
            try archive.addEntry(with: "theme.json", type: .file, uncompressedSize: Int64(manifest.count), compressionMethod: .deflate) { pos, size in
                manifest.subdata(in: Int(pos)..<min(manifest.count, Int(pos) + size))
            }
        }
        let preparedThemeZIP = try await AppFileImport.prepareExternal(themeZIP)
        XCTAssertTrue(preparedThemeZIP.zipIsThemeBundle)
        let themeZIPOutcome = try AppFileImport.commitPreparedExternal(
            preparedThemeZIP,
            originalURL: themeZIP,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertTrue(themeZIPOutcome.message.contains("ZIP主题包"))

        // 2. `.zip` containing a TXT novel + JSON book source
        let mixedZIP = root.appendingPathComponent("mixed_bundle.zip")
        do {
            let archive = try Archive(url: mixedZIP, accessMode: .create)
            let txt = Data("第一章 启程\n春风十里，书页翻飞。".utf8)
            try archive.addEntry(with: "江湖夜雨.txt", type: .file, uncompressedSize: Int64(txt.count), compressionMethod: .deflate) { pos, size in
                txt.subdata(in: Int(pos)..<min(txt.count, Int(pos) + size))
            }
            let src = Data("[{\"bookSourceName\":\"ZIP书源\",\"bookSourceUrl\":\"https://zip.example.com\",\"bookSourceType\":0}]".utf8)
            try archive.addEntry(with: "sources.json", type: .file, uncompressedSize: Int64(src.count), compressionMethod: .deflate) { pos, size in
                src.subdata(in: Int(pos)..<min(src.count, Int(pos) + size))
            }
        }
        let preparedMixed = try await AppFileImport.prepareExternal(mixedZIP)
        let mixedOutcome = try AppFileImport.commitPreparedExternal(
            preparedMixed,
            originalURL: mixedZIP,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(mixedOutcome.importedBooksCount, 1)
        let booksAfterMixed = try context.fetch(FetchDescriptor<Book>())
        let importedTXT = try XCTUnwrap(booksAfterMixed.first(where: { $0.title == "江湖夜雨" }))
        defer { LocalFileStorage.deleteBookFiles(for: importedTXT.id) }
        let sourcesAfterMixed = try context.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertTrue(sourcesAfterMixed.contains(where: { $0.name == "ZIP书源" }))

        // 3. `.zip` containing only comic PNG images -> localCBZ manga book
        let comicZIP = root.appendingPathComponent("短篇漫画.zip")
        do {
            let archive = try Archive(url: comicZIP, accessMode: .create)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let png = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { ctx in
                UIColor.systemBlue.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }.pngData())
            try archive.addEntry(with: "01.png", type: .file, uncompressedSize: Int64(png.count), compressionMethod: .deflate) { pos, size in
                png.subdata(in: Int(pos)..<min(png.count, Int(pos) + size))
            }
        }
        let preparedComic = try await AppFileImport.prepareExternal(comicZIP)
        let comicOutcome = try AppFileImport.commitPreparedExternal(
            preparedComic,
            originalURL: comicZIP,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(comicOutcome.importedBooksCount, 1)
        let allBooks = try context.fetch(FetchDescriptor<Book>())
        let importedComic = try XCTUnwrap(allBooks.first(where: { $0.sourceType == .localCBZ }))
        defer { LocalFileStorage.deleteBookFiles(for: importedComic.id) }
        XCTAssertTrue(importedComic.isMangaBook)
    }

    @MainActor
    func testExternalImportAutoDetectsTXTSourcesMangledExtensionsAndStyleAssets() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "auto-detect-import.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let themeManager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("themes"))
        let settings = ReaderSettingsStore(defaults: defaults)
        let container = try ModelContainer(
            for: Book.self, Chapter.self, BookSourceRecord.self, ReplaceRule.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        // 1. `.txt` file containing Legado book source JSON must auto-detect as Book Source (NOT a novel!)
        let txtSourceURL = root.appendingPathComponent("番茄书源合集.txt")
        let txtSourceJSON = #"[{"bookSourceName":"TXT自动识别书源","bookSourceUrl":"https://txt-src.example.com","bookSourceType":0,"enabled":true}]"#
        try Data(txtSourceJSON.utf8).write(to: txtSourceURL)

        let preparedTXTSrc = try await AppFileImport.prepareExternal(txtSourceURL)
        let txtSrcOutcome = try AppFileImport.commitPreparedExternal(
            preparedTXTSrc,
            originalURL: txtSourceURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(txtSrcOutcome.category, .bookSource)
        XCTAssertEqual(txtSrcOutcome.importedBooksCount, 0)
        let fetchedSources = try context.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertTrue(fetchedSources.contains(where: { $0.name == "TXT自动识别书源" }))
        XCTAssertTrue(try context.fetch(FetchDescriptor<Book>()).isEmpty)

        // 2. Real `.txt` novel must still import as a book into bookshelf
        let novelURL = root.appendingPathComponent("青莲剑歌.txt")
        try Data("第一章 剑出青莲\n长风破浪会有时，直挂云帆济沧海。".utf8).write(to: novelURL)
        let preparedNovel = try await AppFileImport.prepareExternal(novelURL)
        let novelOutcome = try AppFileImport.commitPreparedExternal(
            preparedNovel,
            originalURL: novelURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(novelOutcome.category, .book)
        XCTAssertEqual(novelOutcome.importedBooksCount, 1)
        let importedBook = try XCTUnwrap(try context.fetch(FetchDescriptor<Book>()).first(where: { $0.title == "青莲剑歌" }))
        defer { LocalFileStorage.deleteBookFiles(for: importedBook.id) }

        // 3. Mangled extension (`.qtheme.1` / `.bin`) containing theme JSON must still auto-detect as Theme
        let mangledThemeURL = root.appendingPathComponent("星夜主题.bin")
        let themeJSON = ##"{"id":"mangled-theme","version":5,"name":"无后缀星夜","tagline":"魔数识别","isBuiltIn":false,"baseSkin":"pureGlass","chrome":{"accentHex":"#2B8AE8"}}"##
        try Data(themeJSON.utf8).write(to: mangledThemeURL)
        let preparedMangled = try await AppFileImport.prepareExternal(mangledThemeURL)
        let mangledOutcome = try AppFileImport.commitPreparedExternal(
            preparedMangled,
            originalURL: mangledThemeURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(mangledOutcome.category, .theme)
        XCTAssertTrue(themeManager.customPacks.contains(where: { $0.name == "无后缀星夜" }))

        // 4. Standalone `.svg` file auto-imports into Theme Asset Library
        let svgURL = root.appendingPathComponent("云朵角标.svg")
        try Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'><circle cx='16' cy='16' r='10' fill='var(--accent)'/></svg>".utf8).write(to: svgURL)
        let preparedSVG = try await AppFileImport.prepareExternal(svgURL)
        let svgOutcome = try AppFileImport.commitPreparedExternal(
            preparedSVG,
            originalURL: svgURL,
            themeManager: themeManager,
            settings: settings,
            modelContext: context
        )
        XCTAssertEqual(svgOutcome.category, .styleAsset)

        // 5. ExternalURLRelay enqueue/drain round-trip
        let relay = ExternalURLRelay()
        XCTAssertEqual(relay.revision, 0)
        relay.enqueue(novelURL)
        XCTAssertEqual(relay.revision, 1)
        XCTAssertEqual(relay.drain(), [novelURL])
        XCTAssertTrue(relay.drain().isEmpty)
    }
}
