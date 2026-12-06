import Foundation
import XCTest
@testable import NovelReader

final class BookExportLifecycleTests: XCTestCase {
    func testSameTitleExportsHaveIndependentFilesAndCleanup() throws {
        for epub in [false, true] {
            let first = try export(epub: epub, content: "first body")
            let firstBytes = try Data(contentsOf: first)
            let second = try export(epub: epub, content: "second body")
            defer {
                BookExportService.cleanupExportedFile(at: first)
                BookExportService.cleanupExportedFile(at: second)
            }
            XCTAssertNotEqual(first, second)
            XCTAssertEqual(try Data(contentsOf: first), firstBytes)
            BookExportService.cleanupExportedFile(at: first)
            BookExportService.cleanupExportedFile(at: first)
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        }
    }

    func testExplicitOutputDirectoryIsNotOwnedByShareCleanup() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CallerExports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for epub in [false, true] {
            let first = try export(epub: epub, content: "first", directory: directory)
            let original = try Data(contentsOf: first)
            let second = try export(epub: epub, content: "second", directory: directory)
            XCTAssertNotEqual(first, second)
            BookExportService.cleanupExportedFile(at: first)
            XCTAssertEqual(try Data(contentsOf: first), original)
            XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        }
    }

    private func export(epub: Bool, content: String, directory: URL? = nil) throws -> URL {
        let chapters = [BookExportService.ExportChapter(index: 0, title: "Chapter", content: content)]
        if epub { return try BookExportService.exportEPUB(title: "同名书", author: "", chapters: chapters, outputDirectory: directory) }
        return try BookExportService.exportTXT(title: "同名书", author: "", chapters: chapters, outputDirectory: directory)
    }
}
