import Foundation
import Testing
@testable import NovelReader

@MainActor
struct SheetRouterArchitectureTests {

    @Test("ReaderSheetRouter enforces mutual exclusion, chained transitions, and typography refresh metadata")
    func readerSheetRouterStateMachine() {
        let router = ReaderSheetRouter()
        #expect(!router.hasActiveSheet)
        #expect(!router.isSettingsPresented)

        router.present(.settings)
        #expect(router.hasActiveSheet)
        #expect(router.isSettingsPresented)

        // Chained transition from settings -> inBookSearch dismisses settings first, then flushes on dismiss
        router.present(.inBookSearch)
        #expect(!router.hasActiveSheet)
        let dismissed1 = router.handleSheetDismissed()
        #expect(dismissed1?.isSettings == true)
        #expect(router.activeSheet?.id == ReaderSheetRoute.inBookSearch.id)

        // Highlight rules signals typography refresh on dismiss
        router.present(.highlightRules)
        _ = router.handleSheetDismissed()
        #expect(router.activeSheet?.id == ReaderSheetRoute.highlightRules.id)
        router.dismiss()
        let dismissedHighlight = router.handleSheetDismissed()
        #expect(dismissedHighlight?.needsTypographyRefreshOnDismiss == true)
        #expect(!router.hasActiveSheet)
    }

    @Test("BookshelfSheetRouter enforces mutual exclusion, chained export transition, and temp file cleanup")
    func bookshelfSheetRouterLifecycle() {
        var cleanedURLs: [URL] = []
        let initialURL = URL(fileURLWithPath: "/tmp/test-initial.epub")
        let router = BookshelfSheetRouter(initialExportURL: initialURL) { url in
            cleanedURLs.append(url)
        }
        #expect(router.hasActiveSheet)
        #expect(router.activeSheet?.exportedItem?.url == initialURL)

        // Transitioning to another sheet cleans up the previous exported file and queues next route
        router.present(.blindBox)
        #expect(!router.hasActiveSheet)
        #expect(cleanedURLs == [initialURL])
        router.handleSheetDismissed()
        #expect(router.activeSheet?.id == BookshelfSheetRoute.blindBox.id)

        // Chained export from an open sheet (e.g. Deluxe EPUB Export -> Share Sheet)
        let secondURL = URL(fileURLWithPath: "/tmp/test-second.epub")
        let exportItem = BookshelfView.ExportedFileItem(url: secondURL)
        router.present(.exportedFile(exportItem))
        #expect(!router.hasActiveSheet)
        router.handleSheetDismissed()
        #expect(router.activeSheet?.exportedItem?.id == exportItem.id)

        router.dismissExportedFile(id: exportItem.id)
        #expect(!router.hasActiveSheet)
        #expect(cleanedURLs == [initialURL, secondURL])
    }
}
