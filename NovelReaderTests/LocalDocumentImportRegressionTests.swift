import Foundation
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

    func testPrepareImportsCBZAsLocalMangaBook() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("sample.cbz")
        let archive = try Archive(url: url, accessMode: .create)
        let png = try XCTUnwrap(
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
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
    }
}
