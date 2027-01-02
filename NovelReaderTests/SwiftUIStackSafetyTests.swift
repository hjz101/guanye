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
            ("BookDetailView.makeDetailMainStage", maxGenericDepth(of: type(of: BookDetailView.makeDetailMainStage))),
            ("BookDetailView.moduleFeed", maxGenericDepth(of: type(of: BookDetailView.moduleFeed))),
            ("BookDetailView.renderModule", maxGenericDepth(of: type(of: BookDetailView.renderModule))),
            ("SourceSearchView", maxGenericDepth(of: SourceSearchView.Body.self)),
            ("BookAIArchiveDetailView", maxGenericDepth(of: BookAIArchiveDetailView.Body.self)),
            ("VideoPlayerView", maxGenericDepth(of: VideoPlayerView.Body.self)),
            ("SwiftDataStoreRecoveryView", maxGenericDepth(of: SwiftDataStoreRecoveryView.Body.self))
        ]
        for (name, depth) in depths {
            print("[StackAudit] GenericDepth \(name) = \(depth)")
        }
        for (name, depth) in depths {
            #expect(depth <= 35, "\(name) generic depth \(depth) exceeds 35, risking swift_getTypeByMangledName stack overflow on iOS 1 MB stack")
        }
        let moduleFeedDepth = maxGenericDepth(of: type(of: BookDetailView.moduleFeed))
        #expect(moduleFeedDepth <= 21, "BookDetailView.moduleFeed generic depth \(moduleFeedDepth) exceeds 21")
    }

    @Test("BookDetailNavigationTarget issues distinct route identities and parseUseHTML strips standalone trailing 收藏 without clipping prose")
    func bookDetailNavigationTargetAndUseHTMLIntroRegression() {
        let book = SearchBookResult(
            id: "https://source.example|https://source.example/book/1",
            title: "道诡异仙",
            author: "狐尾的笔",
            intro: "<usehtml><p>坐忘道与心素交织的克系修真世界。</p><br>\n  \n  收藏  <button>加入收藏@onclick:java.toast('ok')</button></usehtml>",
            coverURL: nil,
            bookURL: "https://source.example/book/1",
            tocURL: "https://source.example/book/1/toc",
            latestChapter: "第980章 终章",
            sourceName: "测试发现源",
            sourceIdentifier: "https://source.example",
            sourceType: .legadoSource,
            wordCount: "235万字",
            kind: "仙侠,连载中,热榜TOP1"
        )

        // Repeated taps on the same book after popping back must produce distinct Identifiable IDs.
        let sampleSourceJSON = #"{"bookSourceUrl":"https://source.example","bookSourceName":"测试发现源","bookSourceType":0}"#
        let decodedSource = try? JSONDecoder().decode(LegadoBookSource.self, from: Data(sampleSourceJSON.utf8))
        #expect(decodedSource != nil)

        let firstTap = BookDetailNavigationTarget(result: book, preloadedSource: decodedSource)
        let secondTap = BookDetailNavigationTarget(result: book, preloadedSource: decodedSource)
        #expect(firstTap.id != secondTap.id)
        #expect(firstTap != secondTap)
        #expect(firstTap.result == book)
        #expect(firstTap.preloadedSource?.bookSourceUrl == "https://source.example")

        let parsed = BookDetailUseWebIntroHelper.parseUseHTML(book.intro)
        #expect(parsed.bodyText == "坐忘道与心素交织的克系修真世界。")
        #expect(parsed.buttons.count == 1)
        #expect(parsed.buttons.first?.title == "加入收藏")

        // Legitimate synopsis prose ending in "值得收藏" without separating whitespace must not be clipped.
        let proseEndingInCollect = "<usehtml><p>本书非常值得收藏</p><button>加入收藏@onclick:java.toast('ok')</button></usehtml>"
        let parsedProse = BookDetailUseWebIntroHelper.parseUseHTML(proseEndingInCollect)
        #expect(parsedProse.bodyText == "本书非常值得收藏")
    }

    @Test("LegadoRuntimeStore caches sourceVariable Keychain reads in memory without poisoning on transient failure or whitespace mismatch")
    func sourceVariableReadsAvoidRepeatedKeychainIPC() throws {
        final class KeychainReadCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var storage: [String: Data] = [:]
            var forcedReadStatus: OSStatus?
            private(set) var copyMatchingCountByAccount: [String: Int] = [:]

            func setForcedReadStatus(_ status: OSStatus?) {
                lock.lock()
                forcedReadStatus = status
                lock.unlock()
            }

            func count(forPrefix prefix: String) -> Int {
                lock.lock()
                defer { lock.unlock() }
                return copyMatchingCountByAccount
                    .filter { $0.key.hasPrefix(prefix) }
                    .values
                    .reduce(0, +)
            }

            var operations: KeychainHelper.Operations {
                KeychainHelper.Operations(
                    copyMatching: { query in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        self.lock.lock()
                        defer { self.lock.unlock() }
                        self.copyMatchingCountByAccount[account, default: 0] += 1
                        if let forced = self.forcedReadStatus {
                            return (forced, nil)
                        }
                        if let data = self.storage[account] {
                            return (errSecSuccess, data as NSData)
                        }
                        return (errSecItemNotFound, nil)
                    },
                    update: { query, attrs in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        self.lock.lock()
                        defer { self.lock.unlock() }
                        guard self.storage[account] != nil else { return errSecItemNotFound }
                        if let data = attrs[kSecValueData as String] as? Data {
                            self.storage[account] = data
                        }
                        return errSecSuccess
                    },
                    add: { attrs in
                        let account = attrs[kSecAttrAccount as String] as? String ?? ""
                        self.lock.lock()
                        defer { self.lock.unlock() }
                        self.storage[account] = attrs[kSecValueData as String] as? Data
                        return errSecSuccess
                    },
                    delete: { query in
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        self.lock.lock()
                        defer { self.lock.unlock() }
                        return self.storage.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
                    }
                )
            }
        }

        let suite = "test.sourcevar.cache.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let counter = KeychainReadCounter()
        let store = LegadoRuntimeStore(
            defaults: defaults,
            keychain: counter.operations,
            useKeychainForCookies: true
        )
        let sourceURL = "https://aggregate-source.example"
        let sampleResult = SearchBookResult(
            id: "1",
            title: "剑来",
            author: "烽火戏诸侯",
            intro: "大千世界，无奇不有。",
            coverURL: nil,
            bookURL: "https://aggregate-source.example/book/1",
            tocURL: "https://aggregate-source.example/book/1/toc",
            latestChapter: "第1章",
            sourceName: "聚合源",
            sourceIdentifier: sourceURL,
            sourceType: .legadoSource
        )

        // Transient Keychain lock failure must NOT poison sourceVariableCache with "".
        counter.setForcedReadStatus(errSecInteractionNotAllowed)
        #expect(store.getSourceVariable(sourceKey: sourceURL).isEmpty)
        counter.setForcedReadStatus(nil)

        // Simulate 14 repeated media-target evaluations across a single BookDetailView push layout pass (empty sourceVar).
        let readsBeforeBurst = counter.count(forPrefix: "legado.sourceVar.")
        for _ in 0..<14 {
            #expect(!LegadoProvider.isAudioBookResult(sampleResult, store: store))
            #expect(!LegadoProvider.isMangaBookResult(sampleResult, store: store))
            #expect(!LegadoProvider.isVideoBookResult(sampleResult, store: store))
        }
        #expect(
            counter.count(forPrefix: "legado.sourceVar.") - readsBeforeBurst <= 1,
            "Expected missing sourceVariable to hit Keychain at most once, got \(counter.count(forPrefix: "legado.sourceVar.") - readsBeforeBurst) IPC reads"
        )

        // Writing with trailing whitespace must normalize identically and update the in-memory cache immediately.
        store.putSourceVariableKey("find_tab", value: "漫画", sourceKey: "  \(sourceURL)  ")
        let readsAfterWrite = counter.count(forPrefix: "legado.sourceVar.")
        for _ in 0..<10 {
            #expect(LegadoProvider.isMangaBookResult(sampleResult, store: store))
        }
        #expect(counter.count(forPrefix: "legado.sourceVar.") == readsAfterWrite)

        // Purging must clear the cached value immediately.
        store.purgeAllData(forSourceKey: sourceURL)
        #expect(!LegadoProvider.isMangaBookResult(sampleResult, store: store))
    }

    @Test("BookDetailLookupMemo eliminates redundant first-frame SwiftData fetches and refreshes on shelf mutation")
    @MainActor
    func bookDetailLookupMemoCoalescesFirstFrameSwiftDataFetches() throws {
        let schema = NovelReaderApp.appSchema
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext

        let rawJSON1 = #"{"bookSourceUrl":"https://source-a.example","bookSourceName":"发现源A","bookSourceType":0}"#
        let rawJSON2 = #"{"bookSourceUrl":"https://source-b.example","bookSourceName":"发现源B","bookSourceType":2}"#
        let sourceA = try JSONDecoder().decode(LegadoBookSource.self, from: Data(rawJSON1.utf8))
        context.insert(BookSourceRecord(sourceURL: "https://source-a.example", name: "发现源A", rawJSON: rawJSON1))
        context.insert(BookSourceRecord(sourceURL: "https://source-b.example", name: "发现源B", rawJSON: rawJSON2))
        try context.save()

        // 1. Preloaded source from DiscoverView / SourceSearchView hits 0 BookSourceRecord SQLite queries across 12 first-frame accesses.
        let preloadedMemo = BookDetailLookupMemo(
            preloadedSource: sourceA,
            initialSourceIdentifier: "https://source-a.example"
        )
        for _ in 0..<12 {
            let resolved = preloadedMemo.resolveSource(
                isLegadoBacked: true,
                sourceIdentifier: "https://source-a.example",
                in: context
            )
            #expect(resolved?.bookSourceName == "发现源A")
            let matched = preloadedMemo.resolveMatchedBooks(
                lookupKey: "https://source-a.example|https://source-a.example/book/42",
                bookURL: "https://source-a.example/book/42",
                sourceIdentifier: "https://source-a.example",
                in: context
            )
            #expect(matched.isEmpty)
        }
        #expect(preloadedMemo.sourceStoreFetchCount == 0)
        #expect(preloadedMemo.booksStoreFetchCount == 1)

        // 2. Inserting a Book and forcing reload updates matchedBooks immediately.
        let inserted = Book(
            title: "道诡异仙",
            author: "狐尾的笔",
            sourceType: .legadoSource,
            sourceIdentifier: "https://source-a.example",
            bookURL: "https://source-a.example/book/42"
        )
        context.insert(inserted)
        try context.save()

        let refreshedBooks = preloadedMemo.resolveMatchedBooks(
            lookupKey: "https://source-a.example|https://source-a.example/book/42",
            bookURL: "https://source-a.example/book/42",
            sourceIdentifier: "https://source-a.example",
            in: context,
            forceReload: true
        )
        #expect(refreshedBooks.count == 1)
        #expect(preloadedMemo.booksStoreFetchCount == 2)

        // 3. Switching to another source invalidates cleanly and coalesces subsequent reads into 1 fetch.
        for _ in 0..<8 {
            let switched = preloadedMemo.resolveSource(
                isLegadoBacked: true,
                sourceIdentifier: "https://source-b.example",
                in: context
            )
            #expect(switched?.isMangaSource == true)
        }
        #expect(preloadedMemo.sourceStoreFetchCount == 1)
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

                let sampleDetailResult = SearchBookResult(
                    id: "stack-audit-book",
                    title: "诡秘之主",
                    author: "爱潜水的乌贼",
                    intro: "<usehtml><p>蒸汽与机械的浪潮中，谁能触及非凡？</p><br>收藏<button>收藏@onclick:java.toast('ok')</button></usehtml>",
                    coverURL: nil,
                    bookURL: "https://stack-audit.example/book/1",
                    tocURL: "https://stack-audit.example/book/1/toc",
                    latestChapter: "第八卷 愚者",
                    sourceName: "精选书源",
                    sourceIdentifier: "https://stack-audit.example",
                    sourceType: .legadoSource,
                    wordCount: "446万字",
                    kind: "奇幻,已完结,神作TOP1"
                )
                let preloadedDetailSource = try? JSONDecoder().decode(
                    LegadoBookSource.self,
                    from: Data(#"{"bookSourceUrl":"https://stack-audit.example","bookSourceName":"精选书源","bookSourceType":0}"#.utf8)
                )
                let dockVisibility = DockVisibilityStore()
                for viewport in [CGSize(width: 390, height: 844), CGSize(width: 1024, height: 768)] {
                    let bookDetailHost = UIHostingController(
                        rootView: NavigationStack {
                            BookDetailView(result: sampleDetailResult, preloadedSource: preloadedDetailSource)
                        }
                        .environment(\.colorScheme, scheme)
                        .environment(\.dockOwnerTab, .discover)
                        .environment(dockVisibility)
                        .environment(isolatedSettings)
                        .environment(apiConfig)
                        .environment(themeManager)
                        .environment(ttsPlayer)
                        .modelContainer(container)
                    )
                    bookDetailHost.view.frame = CGRect(origin: .zero, size: viewport)
                    bookDetailHost.view.setNeedsLayout()
                    bookDetailHost.view.layoutIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    bookDetailHost.view.setNeedsLayout()
                    bookDetailHost.view.layoutIfNeeded()
                    #expect(bookDetailHost.view.bounds.width == viewport.width)
                }
            }
        }
    }
}

