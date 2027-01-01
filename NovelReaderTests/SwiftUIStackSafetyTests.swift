import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import NovelReader

@Suite("SwiftUI Stack Safety Tests")
struct SwiftUIStackSafetyTests {

    @Test("All major SwiftUI views keep Body value size well below iOS 1 MB main-thread stack limit")
    @MainActor
    func measureMajorViewBodySizes() {
        let sizes: [(String, Int)] = [
            ("MainTabView", MemoryLayout<MainTabView.Body>.size),
            ("SettingsView", MemoryLayout<SettingsView.Body>.size),
            ("SettingsBentoDashboardView", MemoryLayout<SettingsBentoDashboardView.Body>.size),
            ("SettingsReadingAndLayoutHubView", MemoryLayout<SettingsReadingAndLayoutHubView.Body>.size),
            ("SettingsSourcesHubView", MemoryLayout<SettingsSourcesHubView.Body>.size),
            ("SettingsAudioAndCompanionHubView", MemoryLayout<SettingsAudioAndCompanionHubView.Body>.size),
            ("SettingsRulesAndPurificationHubView", MemoryLayout<SettingsRulesAndPurificationHubView.Body>.size),
            ("SettingsCloudAndStorageHubView", MemoryLayout<SettingsCloudAndStorageHubView.Body>.size),
            ("ReaderSettingsSheet", MemoryLayout<ReaderSettingsSheet.Body>.size),
            ("ReaderView", MemoryLayout<ReaderView.Body>.size),
            ("BookshelfView", MemoryLayout<BookshelfView.Body>.size),
            ("DiscoverView", MemoryLayout<DiscoverView.Body>.size),
            ("AICompanionHubView", MemoryLayout<AICompanionHubView.Body>.size),
            ("GlobalAIKnowledgeBrainSheet", MemoryLayout<GlobalAIKnowledgeBrainSheet.Body>.size),
            ("AIDualHostPodcastSheet", MemoryLayout<AIDualHostPodcastSheet.Body>.size),
            ("BookAIArchiveDetailView", MemoryLayout<BookAIArchiveDetailView.Body>.size),
            ("ReaderAIMascotOrbHostView", MemoryLayout<ReaderAIMascotOrbHostView.Body>.size),
            ("AIMascotPickerSheet", MemoryLayout<AIMascotPickerSheet.Body>.size),
            ("ReadingStatsView", MemoryLayout<ReadingStatsView.Body>.size),
            ("AudiobookPlayerView", MemoryLayout<AudiobookPlayerView.Body>.size),
            ("ThemeStudioView", MemoryLayout<ThemeStudioView.Body>.size),
            ("ThemeStudioPorcelainHeroCard", MemoryLayout<ThemeStudioPorcelainHeroCard.Body>.size),
            ("ThemeStudioBentoBodyView", MemoryLayout<ThemeStudioBentoBodyView.Body>.size),
            ("ThemeStudioSurfacesHubView", MemoryLayout<ThemeStudioSurfacesHubView.Body>.size),
            ("ThemeStudioReaderBookshelfHubView", MemoryLayout<ThemeStudioReaderBookshelfHubView.Body>.size),
            ("ThemeStudioIconsMotionHubView", MemoryLayout<ThemeStudioIconsMotionHubView.Body>.size),
            ("ThemeStudioAutoRemixHubView", MemoryLayout<ThemeStudioAutoRemixHubView.Body>.size),
            ("ThemeSwitcherGridView", MemoryLayout<ThemeSwitcherGridView.Body>.size),
            ("ThemePageBackgroundView", MemoryLayout<ThemePageBackgroundView.Body>.size),
            ("ThemeCardAppearanceView", MemoryLayout<ThemeCardAppearanceView.Body>.size),
            ("ThemeBookshelfAndCoverView", MemoryLayout<ThemeBookshelfAndCoverView.Body>.size),
            ("ThemeTabAndIconsView", MemoryLayout<ThemeTabAndIconsView.Body>.size),
            ("ThemeReaderStyleHubView", MemoryLayout<ThemeReaderStyleHubView.Body>.size),
            ("ThemeVibeBundleView", MemoryLayout<ThemeVibeBundleView.Body>.size),
            ("ThemeAssetLibraryView", MemoryLayout<ThemeAssetLibraryView.Body>.size),
            ("BookSourceManagerView", MemoryLayout<BookSourceManagerView.Body>.size),
            ("TTSEngineConfigView", MemoryLayout<TTSEngineConfigView.Body>.size),
            ("TTSEngineDetailSubpage", MemoryLayout<TTSEngineDetailSubpage.Body>.size),
            ("CustomHTTPEndpointEditorSheet", MemoryLayout<CustomHTTPEndpointEditorSheet.Body>.size),
            ("LegadoHttpTTSImportSheet", MemoryLayout<LegadoHttpTTSImportSheet.Body>.size),
            ("ReadingNotesLibraryView", MemoryLayout<ReadingNotesLibraryView.Body>.size),
            ("BookDetailView", MemoryLayout<BookDetailView.Body>.size),
            ("SourceSearchView", MemoryLayout<SourceSearchView.Body>.size),
            ("DailyQuoteReviewSheet", MemoryLayout<DailyQuoteReviewSheet.Body>.size),
            ("BooklistPosterSheet", MemoryLayout<BooklistPosterSheet.Body>.size),
            ("AnnualReportSheet", MemoryLayout<AnnualReportSheet.Body>.size),
            ("MonthlyReportSheet", MemoryLayout<MonthlyReportSheet.Body>.size),
            ("MonthlyReportCustomStudioSheet", MemoryLayout<MonthlyReportCustomStudioSheet.Body>.size),
            ("DeluxeEPUBExportSheet", MemoryLayout<DeluxeEPUBExportSheet.Body>.size),
            ("InlineTextCorrectionSheet", MemoryLayout<InlineTextCorrectionSheet.Body>.size),
            ("VideoSubtitleAndCacheSheet", MemoryLayout<VideoSubtitleAndCacheSheet.Body>.size),
            ("BookCollectionSheet", MemoryLayout<BookCollectionSheet.Body>.size),
            ("ThemeVisualRemixComposerView", MemoryLayout<ThemeVisualRemixComposerView.Body>.size),
            ("SyncConflictCenterView", MemoryLayout<SyncConflictCenterView.Body>.size),
            ("WebArticleImportSheet", MemoryLayout<WebArticleImportSheet.Body>.size),
            ("BookSourceAIDiagnosticSheet", MemoryLayout<BookSourceAIDiagnosticSheet.Body>.size),
            ("TTSTheaterAndOfflineSheet", MemoryLayout<TTSTheaterAndOfflineSheet.Body>.size),
            ("SpoilerFreeRecallSheet", MemoryLayout<SpoilerFreeRecallSheet.Body>.size),
            ("ThemeEditorView", MemoryLayout<ThemeEditorView.Body>.size),
            ("CardNineSliceEditorSheet", MemoryLayout<CardNineSliceEditorSheet.Body>.size),
            ("ChapterTitleVisualDesignerSheet", MemoryLayout<ChapterTitleVisualDesignerSheet.Body>.size),
            ("BookSourceHealthCenterSheet", MemoryLayout<BookSourceHealthCenterSheet.Body>.size),
            ("BookSourceRuleHelpSheet", MemoryLayout<BookSourceRuleHelpSheet.Body>.size),
            ("BookSourceCookieInspectorSheet", MemoryLayout<BookSourceCookieInspectorSheet.Body>.size),
            ("LegadoVerificationCodeSheet", MemoryLayout<LegadoVerificationCodeSheet.Body>.size),
            ("BookCoverStudioSheet", MemoryLayout<BookCoverStudioSheet.Body>.size),
            ("BatchCoverFillSheet", MemoryLayout<BatchCoverFillSheet.Body>.size),
            ("WebDAVSettingsView", MemoryLayout<WebDAVSettingsView.Body>.size),
            ("GuanyeCloudSpaceView", MemoryLayout<GuanyeCloudSpaceView.Body>.size),
            ("BooklistPlazaView", MemoryLayout<BooklistPlazaView.Body>.size),
            ("LocalBackupTimeMachineView", MemoryLayout<LocalBackupTimeMachineView.Body>.size),
            ("PDFReaderView", MemoryLayout<PDFReaderView.Body>.size),
            ("MangaReaderView", MemoryLayout<MangaReaderView.Body>.size),
            ("MangaPanelExcerptSheet", MemoryLayout<MangaPanelExcerptSheet.Body>.size),
            ("VideoPlayerView", MemoryLayout<VideoPlayerView.Body>.size),
            ("DramaHighlightAndDanmakuSheet", MemoryLayout<DramaHighlightAndDanmakuSheet.Body>.size),
            ("DiagnosticLogsView", MemoryLayout<DiagnosticLogsView.Body>.size),
            ("SwiftDataStoreRecoveryView", MemoryLayout<SwiftDataStoreRecoveryView.Body>.size)
        ]

        for (name, bytes) in sizes.sorted(by: { $0.1 > $1.1 }) {
            print(String(format: "[StackAudit] %-30s %7d bytes (%.1f KB)", (name as NSString).utf8String!, bytes, Double(bytes) / 1024.0))
        }

        // Keep every major screen Body <= 8 KB (SettingsView was 39.7 KB before fix,
        // overflowing iOS's 1 MB main-thread stack on real devices!).
        for (name, bytes) in sizes {
            #expect(bytes < 8_192, "\(name).Body is \(bytes) bytes (>= 8 KB), risking iOS 1 MB stack overflow")
        }
    }

    @Test("Major SwiftUI screens keep generic type nesting depth below iOS 1 MB decodeMangledType limit")
    @MainActor
    func measureMajorViewGenericNestingDepths() {
        func maxGenericDepth(of type: Any.Type) -> Int {
            let desc = String(reflecting: type)
            var current = 0
            var maximum = 0
            for ch in desc {
                if ch == "<" {
                    current += 1
                    if current > maximum { maximum = current }
                } else if ch == ">" {
                    current = max(0, current - 1)
                }
            }
            return maximum
        }

        let depths: [(String, Int)] = [
            ("MainTabView", maxGenericDepth(of: MainTabView.Body.self)),
            ("BookshelfView", maxGenericDepth(of: BookshelfView.Body.self)),
            ("DiscoverView", maxGenericDepth(of: DiscoverView.Body.self)),
            ("ReadingStatsView", maxGenericDepth(of: ReadingStatsView.Body.self)),
            ("SettingsView", maxGenericDepth(of: SettingsView.Body.self)),
            ("ReaderView", maxGenericDepth(of: ReaderView.Body.self)),
            ("MangaReaderView", maxGenericDepth(of: MangaReaderView.Body.self)),
            ("PDFReaderView", maxGenericDepth(of: PDFReaderView.Body.self)),
            ("ThemeEditorView", maxGenericDepth(of: ThemeEditorView.Body.self)),
            ("BookDetailView", maxGenericDepth(of: BookDetailView.Body.self)),
            ("BookAIArchiveDetailView", maxGenericDepth(of: BookAIArchiveDetailView.Body.self)),
            ("VideoPlayerView", maxGenericDepth(of: VideoPlayerView.Body.self)),
            ("SwiftDataStoreRecoveryView", maxGenericDepth(of: SwiftDataStoreRecoveryView.Body.self))
        ]
        for (name, depth) in depths {
            #expect(depth <= 35, "\(name).Body generic depth \(depth) exceeds 35, risking swift_getTypeByMangledName stack overflow on iOS 1 MB stack")
        }
    }

    @Test("Root tabs (Bookshelf with books, Discover, ReadingStats, Settings) mount and lay out cleanly")
    @MainActor
    func settingsViewsMountCleanly() throws {
        let schema = NovelReaderApp.appSchema
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let book = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, currentChapterIndex: 10)
        container.mainContext.insert(book)
        try container.mainContext.save()

        let settings = ReaderSettingsStore()
        let apiConfig = CustomAPIConfigStore()
        let themeManager = ThemeManager.shared
        let ttsPlayer = TTSPlayer()

        let bookshelfHost = UIHostingController(
            rootView: BookshelfView()
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .modelContainer(container)
        )
        bookshelfHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        bookshelfHost.view.setNeedsLayout()
        bookshelfHost.view.layoutIfNeeded()
        #expect(bookshelfHost.view.bounds.width == 390)

        let discoverHost = UIHostingController(
            rootView: DiscoverView()
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .modelContainer(container)
        )
        discoverHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        discoverHost.view.setNeedsLayout()
        discoverHost.view.layoutIfNeeded()
        #expect(discoverHost.view.bounds.width == 390)

        let statsHost = UIHostingController(
            rootView: ReadingStatsView(isRootTab: true)
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .modelContainer(container)
        )
        statsHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        statsHost.view.setNeedsLayout()
        statsHost.view.layoutIfNeeded()
        #expect(statsHost.view.bounds.width == 390)

        let settingsHost = UIHostingController(
            rootView: SettingsView()
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .modelContainer(container)
        )
        settingsHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        settingsHost.view.setNeedsLayout()
        settingsHost.view.layoutIfNeeded()
        #expect(settingsHost.view.bounds.width == 390)

        let readerSheetHost = UIHostingController(
            rootView: ReaderSettingsSheet(showHeaderPreview: true) {}
                .environment(settings)
                .environment(themeManager)
                .modelContainer(container)
        )
        readerSheetHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 540)
        readerSheetHost.view.setNeedsLayout()
        readerSheetHost.view.layoutIfNeeded()
        #expect(readerSheetHost.view.bounds.width == 390)

        let isolatedSuite = "test.stack.tabicons.\(UUID().uuidString)"
        if let isolatedDefaults = UserDefaults(suiteName: isolatedSuite) {
            defer { isolatedDefaults.removePersistentDomain(forName: isolatedSuite) }
            let isolatedSettings = ReaderSettingsStore(defaults: isolatedDefaults)
            isolatedSettings.setTabVisibleInDock(false, for: .discover)
            isolatedSettings.setTabVisibleInDock(false, for: .aiCompanion)

            for scheme in [ColorScheme.light, .dark] {
                let tabIconsHost = UIHostingController(
                    rootView: NavigationStack {
                        ThemeTabAndIconsView()
                    }
                    .environment(\.colorScheme, scheme)
                    .environment(isolatedSettings)
                    .environment(themeManager)
                    .modelContainer(container)
                )
                tabIconsHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                tabIconsHost.view.setNeedsLayout()
                tabIconsHost.view.layoutIfNeeded()
                #expect(tabIconsHost.view.bounds.width == 390)

                let sourcesHubHost = UIHostingController(
                    rootView: NavigationStack {
                        SettingsSourcesHubView()
                    }
                    .environment(\.colorScheme, scheme)
                    .environment(isolatedSettings)
                    .environment(apiConfig)
                    .environment(themeManager)
                    .environment(ttsPlayer)
                    .modelContainer(container)
                )
                sourcesHubHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                sourcesHubHost.view.setNeedsLayout()
                sourcesHubHost.view.layoutIfNeeded()
                #expect(sourcesHubHost.view.bounds.width == 390)

                let audioHubHost = UIHostingController(
                    rootView: NavigationStack {
                        SettingsAudioAndCompanionHubView()
                    }
                    .environment(\.colorScheme, scheme)
                    .environment(isolatedSettings)
                    .environment(apiConfig)
                    .environment(themeManager)
                    .environment(ttsPlayer)
                    .modelContainer(container)
                )
                audioHubHost.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                audioHubHost.view.setNeedsLayout()
                audioHubHost.view.layoutIfNeeded()
                #expect(audioHubHost.view.bounds.width == 390)
            }
        }
    }
}

