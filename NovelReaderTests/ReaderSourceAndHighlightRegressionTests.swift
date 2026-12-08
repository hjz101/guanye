import Foundation
import Network
import SwiftData
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ReaderSourceAndHighlightRegressionTests: XCTestCase {
    func testRefreshRejectsLateBodyAndBatchCacheForSameChapterIDWithChangedURL() async throws {
        for (batch, completesDuringRefresh) in [(false, false), (true, false), (false, true), (true, true)] {
            let server = try await AuditReaderHTTPFixture()
            defer { server.close() }
            let suite = "directory-body-race.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let container = try ModelContainer(for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = ModelContext(container)
            let book = Book(title: "目录更新竞态", sourceType: .customAPI, sourceIdentifier: "online", totalChapters: 1)
            context.insert(book)
            let chapter = Chapter(index: 0, title: "第一章", url: "old-0", book: book)
            context.insert(chapter)
            try context.save()
            let id = chapter.id
            let directory = [ChapterMeta(index: 0, title: "第一章", url: "new-0")]
            var directoryReply: CheckedContinuation<[ChapterMeta], Never>?
            let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults),
                apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: server.baseURL.absoluteString, bearerToken: "", useMockMode: false, isEnabled: true),
                chapterListResolver: {
                    if completesDuringRefresh { return await withCheckedContinuation { directoryReply = $0 } }
                    return directory
                })
            let pending: Task<Void, Never>
            if batch {
                vm.startBatchCache(limit: nil)
                pending = try XCTUnwrap(vm.batchCacheTask)
            } else {
                pending = Task { _ = try? await vm.resolveStructuredContent(for: chapter) }
            }
            for _ in 0..<200 where !server.hasHeldOldRequest {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(server.hasHeldOldRequest)
            let refresh = Task { await vm.refreshTOC() }
            if completesDuringRefresh {
                for _ in 0..<200 where directoryReply == nil { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertNotNil(directoryReply)
                server.releaseOldResponse()
                await pending.value
                XCTAssertNil(chapter.cachedContent, "Starting a directory refresh must already invalidate old requests")
                directoryReply?.resume(returning: directory)
            }
            await refresh.value
            XCTAssertEqual(book.sortedChapters[0].id, id)
            XCTAssertEqual(book.sortedChapters[0].url, "new-0")
            server.releaseOldResponse()
            await pending.value
            XCTAssertNil(chapter.cachedContent, "Late A must not populate B (batch: \(batch))")
            XCTAssertNil(chapter.cachedCommentsJSON)
            XCTAssertTrue(vm.currentChapterText.isEmpty)
            vm.cancelBatchCache()
        }
    }

    func testBodyAndBatchWritesRejectEachChangedChapterMetadataFieldWithoutRefresh() async throws {
        let cases = (0..<5).flatMap { field in [(field, false), (field, true)] }
        for (field, batch) in cases {
            let server = try await AuditReaderHTTPFixture()
            defer { server.close() }
            let suite = "chapter-meta-race.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let container = try ModelContainer(for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = ModelContext(container)
            let book = Book(title: "元数据竞态", sourceType: .customAPI, sourceIdentifier: "online")
            context.insert(book)
            let chapter = Chapter(index: 0, title: "第一章", url: "old-0", book: book)
            context.insert(chapter)
            try context.save()
            let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults),
                apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: server.baseURL.absoluteString, bearerToken: "", useMockMode: false, isEnabled: true))
            let pending: Task<Void, Never>
            if batch {
                vm.startBatchCache(limit: nil)
                pending = try XCTUnwrap(vm.batchCacheTask)
            } else {
                pending = Task { _ = try? await vm.resolveStructuredContent(for: chapter) }
            }
            for _ in 0..<200 where !server.hasHeldOldRequest { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(server.hasHeldOldRequest)
            switch field {
            case 0: chapter.index = 2
            case 1: chapter.title = "改名"
            case 2: chapter.url = "new-0"
            case 3: chapter.byteOffset = 10
            default: chapter.byteLength = 20
            }
            server.releaseOldResponse()
            await pending.value
            XCTAssertNil(chapter.cachedContent, "Metadata field \(field) changed during request")
            XCTAssertNil(chapter.cachedCommentsJSON)
        }
    }

    func testLateBatchCacheResponseMustNotOverwriteReplacementSourceChapter() async throws {
        let server = try await AuditReaderHTTPFixture()
        defer { server.close() }
        let suite = "ReaderSourceAndHighlightRegressionTests.source.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        let container = try ModelContainer(
            for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let book = Book(title: "Source race probe", sourceType: .customAPI, sourceIdentifier: "old-source", totalChapters: 1)
        context.insert(book)
        let oldChapter = Chapter(index: 0, title: "Old chapter", url: "old-0", book: book)
        context.insert(oldChapter)
        book.chapters = [oldChapter]
        try context.save()
        let vm = ReaderViewModel(
            book: book, modelContext: context, settings: settings,
            apiConfigSnapshot: CustomAPISettingsSnapshot(
                baseURL: server.baseURL.absoluteString, bearerToken: "", useMockMode: false, isEnabled: true
            )
        )
        vm.viewportSize = CGSize(width: 390, height: 740)
        defer { vm.cancelBatchCache() }

        // The production batch cache starts an old-source request and suspends in URLSession.shared.
        vm.startBatchCache(limit: nil)
        for _ in 0..<200 where !server.hasHeldOldRequest {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(server.hasHeldOldRequest, "The loopback fixture must have received the old-source request")
        guard server.hasHeldOldRequest else { return }

        // Perform the same SwiftData replacement used by SourceSwitchSheet, then enter its real reload path.
        context.delete(oldChapter)
        book.sourceIdentifier = "new-source"
        book.bookURL = "new-source"
        book.tocURL = "new-source"
        book.currentChapterIndex = 0
        book.currentCharOffset = 0
        let replacement = Chapter(index: 0, title: "New chapter", url: "new-0", book: book)
        context.insert(replacement)
        book.chapters = [replacement]
        try context.save()
        await vm.reloadAfterSourceSwitch()
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.currentChapterText, "NEW SOURCE BODY")
        XCTAssertEqual(replacement.cachedContent, "NEW SOURCE BODY")

        server.releaseOldResponse()
        for _ in 0..<200 where vm.isBatchCaching {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(vm.isBatchCaching, "The old batch request must finish before checking the replacement record")
        XCTAssertEqual(replacement.cachedContent, "NEW SOURCE BODY", "An old-source batch response must never overwrite the new-source chapter")
        await vm.loadChapter(at: 0)
        XCTAssertEqual(vm.currentChapterText, "NEW SOURCE BODY", "Reopening the new-source chapter must not display cached old-source prose")
    }

    func testChangingHighlightColorMustRenderTheNewColorWithTheSameHighlightCount() async throws {
        let suite = "ReaderSourceAndHighlightRegressionTests.highlight.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        let container = try ModelContainer(
            for: Book.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let book = Book(title: "Highlight probe", sourceType: .localTXT, totalChapters: 1)
        context.insert(book)
        let body = "Change this paragraph highlight from cinnabar to indigo."
        let chapter = Chapter(index: 0, title: "Chapter one", cachedContent: body, book: book)
        context.insert(chapter)
        book.chapters = [chapter]
        try context.save()
        let vm = ReaderViewModel(
            book: book, modelContext: context, settings: settings,
            chapterResolver: { _ in ParsedStructuredChapter(plainText: body, comments: .empty) }
        )
        vm.viewportSize = CGSize(width: 390, height: 740)
        await vm.loadInitialChapter()
        XCTAssertNil(vm.errorMessage)
        let size = CGSize(width: 390, height: 844)
        func currentKey() throws -> String {
            try XCTUnwrap(ReaderPageRenderCache.cacheKey(
                renderToken: vm.renderToken, pageIndex: 0, boundaryRole: .current,
                size: size, scale: 1, safeTop: 0, safeBottom: 0,
                highlightedParagraphIndex: nil, paragraphHighlightsSignature: ReaderPageRenderCache.paragraphHighlightsSignature(vm.paragraphHighlights),
                ttsSpokenParagraphIndex: nil
            ))
        }
        func render(key: String?) -> RenderedPageEntry {
            ReaderPageRenderCache.shared.renderSynchronously(
                cacheKey: key, attributedText: vm.fullAttributedText, config: vm.activeTypographyConfig,
                size: size, scale: 1, safeTop: 0, safeBottom: 0, highlightedParagraphIndex: nil,
                paragraphHighlights: vm.paragraphHighlights, ttsSpokenParagraphIndex: nil
            )
        }

        vm.toggleHighlight(paragraphIndex: 0, paragraphText: body, color: .cinnabar)
        let red = render(key: try currentKey())
        vm.toggleHighlight(paragraphIndex: 0, paragraphText: body, color: .indigo)
        XCTAssertEqual(vm.paragraphHighlights[0], HighlightInkColor.indigo.hex)
        let cachedBlue = render(key: try currentKey())
        let freshBlue = render(key: nil)
        XCTAssertNotEqual(red.image.pngData(), freshBlue.image.pngData(), "Control: rendering the two ink colors must produce different pixels")
        XCTAssertFalse(cachedBlue === red, "Recoloring must not reuse the red RenderedPageEntry")
        XCTAssertEqual(cachedBlue.image.pngData(), freshBlue.image.pngData(), "A cached render after recoloring must match the uncached new-color render")
    }
}

// A real local HTTP listener keeps the production CustomAPIProvider and URLSession.shared path intact.
private final class AuditReaderHTTPFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "AuditReaderHTTPFixture")
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var heldOldConnections: [NWConnection] = []
    private var oldRequestReceived = false
    private var releaseOld = false

    var baseURL: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }
    var hasHeldOldRequest: Bool { queue.sync { oldRequestReceived } }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.connections[ObjectIdentifier(connection)] = connection
            connection.start(queue: self.queue)
            self.receiveHeader(connection, accumulated: Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    continuation.resume()
                    self.listener.stateUpdateHandler = nil
                case let .failed(error):
                    continuation.resume(throwing: error)
                    self.listener.stateUpdateHandler = nil
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func receiveHeader(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var header = accumulated
            if let data { header.append(data) }
            guard header.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if !complete && error == nil { self.receiveHeader(connection, accumulated: header) }
                return
            }
            let requestLine = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
            if requestLine.contains("/old-0/content"), !requestLine.contains("/comments") {
                self.oldRequestReceived = true
                if self.releaseOld { self.send("{\"content\":\"OLD SOURCE BODY\"}", to: connection) }
                else { self.heldOldConnections.append(connection) }
            } else if requestLine.contains("/comments") {
                self.send("{\"anchors\":[]}", to: connection)
            } else {
                self.send("{\"content\":\"NEW SOURCE BODY\"}", to: connection)
            }
        }
    }

    private func send(_ body: String, to connection: NWConnection) {
        let data = Data(body.utf8)
        var response = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(data)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    func releaseOldResponse() {
        queue.async {
            self.releaseOld = true
            let held = self.heldOldConnections
            self.heldOldConnections.removeAll()
            for connection in held { self.send("{\"content\":\"OLD SOURCE BODY\"}", to: connection) }
        }
    }

    func close() {
        queue.sync {
            listener.cancel()
            for connection in connections.values { connection.cancel() }
            connections.removeAll()
            heldOldConnections.removeAll()
        }
    }
}
