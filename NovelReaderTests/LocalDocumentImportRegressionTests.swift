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
}
