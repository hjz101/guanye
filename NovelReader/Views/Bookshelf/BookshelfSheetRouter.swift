import Foundation
import Observation
import SwiftUI

/// Single source of truth for all modal sheets presented from `BookshelfView`.
/// Enforces mutual exclusion (at most one sheet active at a time), handles chained sheet
/// transitions (e.g. Deluxe EPUB Export -> Share Sheet), and cleans up temporary export files.
enum BookshelfSheetRoute: Identifiable {
    case exportedFile(BookshelfView.ExportedFileItem)
    case tocRepair(Book)
    case completionCard(Book)
    case crossMediaLink(Book)
    case updateCalendar
    case shelfHealthCheck
    case blindBox
    case bookCollections
    case fattenGoalManager
    case globalFullTextSearch
    case webArticleImport
    case privateBookshelf
    case deluxeEPUBExport(Book)
    case coverStudio(Book)
    case batchCoverFill
    case bookActions(Book)
    case sourceSwitch(Book)
    case offlineDownloads

    var id: String {
        switch self {
        case .exportedFile(let item): return "exportedFile-\(item.id.uuidString)"
        case .tocRepair(let book): return "tocRepair-\(book.id.uuidString)"
        case .completionCard(let book): return "completionCard-\(book.id.uuidString)"
        case .crossMediaLink(let book): return "crossMediaLink-\(book.id.uuidString)"
        case .updateCalendar: return "updateCalendar"
        case .shelfHealthCheck: return "shelfHealthCheck"
        case .blindBox: return "blindBox"
        case .bookCollections: return "bookCollections"
        case .fattenGoalManager: return "fattenGoalManager"
        case .globalFullTextSearch: return "globalFullTextSearch"
        case .webArticleImport: return "webArticleImport"
        case .privateBookshelf: return "privateBookshelf"
        case .deluxeEPUBExport(let book): return "deluxeEPUBExport-\(book.id.uuidString)"
        case .coverStudio(let book): return "coverStudio-\(book.id.uuidString)"
        case .batchCoverFill: return "batchCoverFill"
        case .bookActions(let book): return "bookActions-\(book.id.uuidString)"
        case .sourceSwitch(let book): return "sourceSwitch-\(book.id.uuidString)"
        case .offlineDownloads: return "offlineDownloads"
        }
    }

    var exportedItem: BookshelfView.ExportedFileItem? {
        if case .exportedFile(let item) = self { return item }
        return nil
    }
}

@MainActor
@Observable
final class BookshelfSheetRouter {
    var activeSheet: BookshelfSheetRoute? {
        didSet {
            if let prevItem = oldValue?.exportedItem,
               prevItem.id != activeSheet?.exportedItem?.id {
                onCleanupExportedFile(prevItem.url)
            }
        }
    }

    private var pendingSheet: BookshelfSheetRoute?
    private let onCleanupExportedFile: (URL) -> Void

    init(
        initialExportURL: URL? = nil,
        onCleanupExportedFile: @escaping (URL) -> Void = { BookExportService.cleanupExportedFile(at: $0) }
    ) {
        self.onCleanupExportedFile = onCleanupExportedFile
        if let initialExportURL {
            self.activeSheet = .exportedFile(BookshelfView.ExportedFileItem(url: initialExportURL))
        }
    }

    var hasActiveSheet: Bool {
        activeSheet != nil
    }

    /// Presents a sheet immediately, or queues it behind a dismiss when replacing another sheet.
    func present(_ route: BookshelfSheetRoute) {
        if activeSheet != nil, activeSheet?.id != route.id {
            pendingSheet = route
            activeSheet = nil
        } else {
            activeSheet = route
        }
    }

    func dismiss() {
        pendingSheet = nil
        activeSheet = nil
    }

    func dismissExportedFile(id: UUID) {
        if activeSheet?.exportedItem?.id == id {
            activeSheet = nil
        }
    }

    /// Must be called from `.sheet(item:onDismiss:)` to flush any queued chained sheet.
    func handleSheetDismissed() {
        guard let next = pendingSheet else { return }
        pendingSheet = nil
        activeSheet = next
    }
}


extension BookshelfView {
    @ViewBuilder
    func bookshelfSheetContent(for route: BookshelfSheetRoute) -> some View {
        switch route {
        case .exportedFile(let item):
            BookExportShareSheet(url: item.url) {
                sheetRouter.dismissExportedFile(id: item.id)
            }
        case .tocRepair(let book):
            TXTTOCRepairView(book: book)
        case .completionCard(let book):
            BookCompletionCardSheet(book: book)
        case .crossMediaLink(let book):
            CrossMediaLinkSheet(sourceBook: book, allBooks: books) { partner in
                openBook(partner, zoomSourceID: "crossmedia-\(partner.id)")
            }
        case .updateCalendar:
            UpdateCalendarSheet(books: books) { bookID in
                if let target = books.first(where: { $0.id == bookID }) {
                    openBook(target, zoomSourceID: "calendar-\(bookID)")
                }
            }
        case .shelfHealthCheck:
            BookshelfHealthCheckSheet(books: books)
        case .blindBox:
            ReadingBlindBoxSheet(books: books) { book in
                openBook(book, zoomSourceID: "blindbox-\(book.id)")
            }
        case .bookCollections:
            BookCollectionSheet(books: books) { book in
                openBook(book, zoomSourceID: "collection-\(book.id)")
            }
        case .fattenGoalManager:
            FattenGoalManagerSheet(books: books) { book in
                openBook(book, zoomSourceID: "hero-\(book.id)")
            }
        case .globalFullTextSearch:
            GlobalFullTextSearchSheet(books: books) { book, chapterIndex in
                jumpToChapterForActiveBook = chapterIndex
                openBook(book, zoomSourceID: "hero-\(book.id)")
            }
        case .webArticleImport:
            WebArticleImportSheet { importedBook in
                openBook(importedBook, zoomSourceID: "hero-\(importedBook.id)")
            }
        case .privateBookshelf:
            PrivateBookshelfSheet(
                privateBooks: privateBooks,
                onOpenBook: { book in
                    openBook(book, zoomSourceID: "private-\(book.id)")
                },
                onRestoreBook: { book in
                    privateShelfStore.unhide(book.id)
                },
                onDeleteBook: { book in
                    deleteBook(book)
                }
            )
        case .deluxeEPUBExport(let targetBook):
            DeluxeEPUBExportSheet(book: targetBook) { url in
                sheetRouter.present(.exportedFile(ExportedFileItem(url: url)))
            }
        case .coverStudio(let targetBook):
            BookCoverStudioSheet(book: targetBook)
        case .batchCoverFill:
            BatchCoverFillSheet(books: books) { targetBook in
                sheetRouter.present(.coverStudio(targetBook))
            }
        case .bookActions(let targetBook):
            BookLongPressActionSheet(
                book: targetBook,
                allBooks: books,
                onEditGroup: {
                    groupInputText = targetBook.shelfGroup
                    groupingBook = targetBook
                },
                onOpenSourceSwitch: {
                    sheetRouter.present(.sourceSwitch(targetBook))
                },
                onOpenCoverStudio: {
                    sheetRouter.present(.coverStudio(targetBook))
                },
                onOpenCompletionCard: {
                    sheetRouter.present(.completionCard(targetBook))
                },
                onExportTXT: {
                    Task { await exportBook(targetBook, asEPUB: false) }
                },
                onOpenDeluxeEPUBExport: {
                    sheetRouter.present(.deluxeEPUBExport(targetBook))
                },
                onOpenTOCRepair: {
                    sheetRouter.present(.tocRepair(targetBook))
                },
                onOpenCrossMediaLink: {
                    sheetRouter.present(.crossMediaLink(targetBook))
                },
                onJumpToCrossMediaPartner: { partner in
                    CrossMediaLinkStore.shared.syncProgress(from: targetBook, to: partner, in: modelContext)
                    openBook(partner, zoomSourceID: "crossmedia-\(partner.id)")
                },
                onOpenOfflineDownloads: {
                    sheetRouter.present(.offlineDownloads)
                },
                onHideToPrivateShelf: {
                    withAnimation(AppMotion.snappy) {
                        privateShelfStore.hide(targetBook.id)
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
                },
                onDeleteBook: {
                    deleteBook(targetBook)
                }
            )
        case .sourceSwitch(let targetBook):
            let currentTitle: String = {
                let sorted = targetBook.sortedChapters
                if sorted.indices.contains(targetBook.currentChapterIndex) {
                    return sorted[targetBook.currentChapterIndex].title
                }
                return ""
            }()
            SourceSwitchSheet(
                book: targetBook,
                currentChapterTitle: currentTitle,
                preserveAudio: targetBook.isAudioBook,
                onSourceSwitched: {
                    updateBanner = "已为《\(targetBook.title)》切换书源"
                }
            )
        case .offlineDownloads:
            NavigationStack {
                OfflineDownloadCenterView()
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
