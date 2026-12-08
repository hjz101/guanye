import Observation
import PDFKit
import SwiftData
import SwiftUI

@MainActor
enum PDFPageBookmarks {
    static func contains(book: Book, pageIndex: Int) -> Bool {
        book.bookmarks.contains { $0.chapterIndex == pageIndex && $0.positionKind != .audioSeconds && $0.positionKind != .ttsParagraph }
    }

    static func toggle(book: Book, pageIndex: Int, pageCount: Int, excerpt: String, context: ModelContext) throws {
        guard (0..<pageCount).contains(pageIndex) else { return }
        let existing = book.bookmarks.filter {
            $0.chapterIndex == pageIndex && $0.positionKind != .audioSeconds && $0.positionKind != .ttsParagraph
        }
        let previousBookmarks = book.bookmarks
        var added: Bookmark?
        if existing.isEmpty {
            let bookmark = Bookmark(
                chapterIndex: pageIndex, chapterTitle: "第 \(pageIndex + 1) 页",
                charOffset: 0, excerpt: String(excerpt.prefix(160)), book: book, positionKind: .textUTF16
            )
            context.insert(bookmark)
            if !book.bookmarks.contains(where: { $0.id == bookmark.id }) { book.bookmarks.append(bookmark) }
            added = bookmark
        } else {
            let removedIDs = Set(existing.map(\.id))
            book.bookmarks.removeAll { removedIDs.contains($0.id) }
            for bookmark in existing { context.delete(bookmark) }
        }
        do {
            try context.save()
        } catch {
            // Restore only this operation. A global context.rollback() would also
            // discard unrelated, unsaved reader/library changes in the shared context.
            if let added { context.delete(added) }
            for bookmark in existing {
                context.insert(bookmark)
                bookmark.book = book
            }
            book.bookmarks = previousBookmarks
            throw error
        }
    }
}

enum PDFReadingMode: String, CaseIterable, Identifiable {
    case verticalContinuous, horizontalSinglePage
    var id: String { rawValue }
    var label: String { self == .verticalContinuous ? "竖向连续" : "横向单页" }

    @MainActor
    func apply(to view: PDFView, pageIndex: Int) {
        guard let document = view.document, document.pageCount > 0 else { return }
        let target = document.page(at: min(max(0, pageIndex), document.pageCount - 1))
        view.usePageViewController(false, withViewOptions: nil)
        view.displayMode = self == .verticalContinuous ? .singlePageContinuous : .singlePage
        view.displayDirection = self == .verticalContinuous ? .vertical : .horizontal
        view.usePageViewController(self == .horizontalSinglePage, withViewOptions: nil)
        view.autoScales = true
        view.layoutIfNeeded()
        if let target { view.go(to: target) }
    }
}

enum PDFContentAppearance: String, CaseIterable, Identifiable {
    case paper, night, plain
    var id: String { rawValue }
    var label: String {
        switch self {
        case .paper: return "纸色"
        case .night: return "夜间"
        case .plain: return "原色"
        }
    }
}

/// Applied only to the PDF bridge; the reader's HUD and sheets retain their palette.
struct PDFContentStyle: ViewModifier {
    let appearance: PDFContentAppearance
    let palette: AppSkinPalette

    @ViewBuilder func body(content: Content) -> some View {
        switch appearance {
        case .paper: content.colorMultiply(palette.cardSurface)
        case .night: content.colorInvert().contrast(0.78)
        case .plain: content
        }
    }
}

struct PDFSearchResult: Identifiable {
    let pageIndex: Int
    let excerpt: String
    let selection: PDFSelection
    var id: Int { pageIndex }
}

/// PDFKit's asynchronous find streams matches on the calling run loop. All document
/// and selection access stays on the main actor; synchronous findString is never used.
@MainActor @Observable
final class PDFSearchController {
    private(set) var results: [PDFSearchResult] = []
    private(set) var isSearching = false
    private(set) var reachedLimit = false
    @ObservationIgnored private let document: PDFDocument
    @ObservationIgnored private let resultLimit: Int
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var session: PDFSearchSession?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var seenPages = Set<Int>()

    init(document: PDFDocument, resultLimit: Int = 100) {
        self.document = document
        self.resultLimit = max(1, resultLimit)
    }

    func search(_ text: String) {
        cancel()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        let token = generation
        debounceTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard !Task.isCancelled, let self, self.generation == token else { return }
            let session = PDFSearchSession(owner: self, generation: token)
            self.session = session
            self.document.delegate = session
            self.document.beginFindString(query, withOptions: .caseInsensitive)
        }
    }

    func cancel() {
        generation = UUID()
        debounceTask?.cancel()
        debounceTask = nil
        document.delegate = nil
        session = nil
        document.cancelFindString()
        results = []
        seenPages = []
        reachedLimit = false
        isSearching = false
    }

    fileprivate func receive(_ selection: PDFSelection, generation token: UUID) {
        guard token == generation, isSearching, let page = selection.pages.first else { return }
        let index = document.index(for: page)
        guard (0..<document.pageCount).contains(index), seenPages.insert(index).inserted else { return }
        let line = selection.copy() as? PDFSelection
        line?.extendForLineBoundaries()
        let excerpt = (line?.string ?? selection.string ?? "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        results.append(PDFSearchResult(pageIndex: index, excerpt: String(excerpt.prefix(160)), selection: selection))
        if results.count >= resultLimit {
            reachedLimit = true
            finish(generation: token)
            document.cancelFindString()
        }
    }

    fileprivate func finish(generation token: UUID) {
        guard token == generation else { return }
        isSearching = false
        document.delegate = nil
        session = nil
    }
}

/// A distinct delegate per query prevents a cancelled query's queued callback from
/// being attributed to a newer query. PDFKit services asynchronous find on its run loop.
@MainActor
private final class PDFSearchSession: NSObject, @preconcurrency PDFDocumentDelegate {
    weak var owner: PDFSearchController?
    let generation: UUID
    init(owner: PDFSearchController, generation: UUID) {
        self.owner = owner
        self.generation = generation
    }
    func didMatchString(_ instance: PDFSelection) { owner?.receive(instance, generation: generation) }
    func documentDidEndDocumentFind(_ notification: Notification) { owner?.finish(generation: generation) }
}
