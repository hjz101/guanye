import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("v0.3.9 Audit Regression Fixes")
struct V039AuditRegressionTests {

    // MARK: - 01. Files-Only WebDAV Backup & Empty-Shelf Restore

    @Test @MainActor func filesOnlyBackupIncludesLocalBookManifestAndRestoresOnEmptyShelf() async throws {
        let server = AuditDAVMemoryServer()
        let service = server.makeService(folder: "files-only-\(UUID().uuidString)")

        let sourceContainer = try makeMemoryContainer()
        let sourceCtx = ModelContext(sourceContainer)
        let pdfBook = Book(
            title: "测试局部备份PDF",
            author: "审校",
            sourceType: .localPDF,
            totalChapters: 1
        )
        sourceCtx.insert(pdfBook)
        try sourceCtx.save()

        let bookDir = WebDAVSyncService.localBookDirectory(for: pdfBook.id)
        try FileManager.default.createDirectory(at: bookDir, withIntermediateDirectories: true)
        let samplePDF = Data("%PDF-1.4\nhello-guanye-v039\n".utf8)
        try samplePDF.write(to: bookDir.appendingPathComponent("book.pdf"))
        defer { try? FileManager.default.removeItem(at: bookDir) }

        let filesOnlyScope = WebDAVBackupScope(
            booksAndProgress: false,
            sourcesAndRules: false,
            notesAndStudy: false,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: true
        )

        let uploadedPayload = try await service.uploadCurrentSnapshot(from: sourceCtx, scope: filesOnlyScope)
        #expect(uploadedPayload.books.count == 1)
        #expect(uploadedPayload.books.first?.id == pdfBook.id)
        #expect(server.storedPaths().contains { $0.hasSuffix("/LocalBooks/\(pdfBook.id.uuidString).zip") })

        // Wipe local file and restore into a brand new empty shelf using files-only scope.
        try? FileManager.default.removeItem(at: bookDir)
        let targetContainer = try makeMemoryContainer()
        let targetCtx = ModelContext(targetContainer)
        let summary = try await service.restoreBackup(into: targetCtx, scope: filesOnlyScope)

        let restoredBooks = try targetCtx.fetch(FetchDescriptor<Book>())
        #expect(restoredBooks.count == 1)
        #expect(restoredBooks.first?.id == pdfBook.id)
        #expect(summary.localBooksRestored == 1)
        let restoredBytes = try Data(contentsOf: bookDir.appendingPathComponent("book.pdf"))
        #expect(restoredBytes == samplePDF)
    }

    // MARK: - 02. Oversized / Rejected Local Book Upload Must Report Incomplete

    @Test @MainActor func failedLocalBookUploadReportsIncompleteWithBookTitle() async throws {
        let server = AuditDAVMemoryServer()
        server.rejectZIPUploadsWithStatus = 500
        let service = server.makeService(folder: "reject-zip-\(UUID().uuidString)")

        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)
        let book = Book(title: "五百错误测试书", author: "作者", sourceType: .localPDF, totalChapters: 1)
        ctx.insert(book)
        try ctx.save()

        let bookDir = WebDAVSyncService.localBookDirectory(for: book.id)
        try FileManager.default.createDirectory(at: bookDir, withIntermediateDirectories: true)
        try Data("tiny-pdf".utf8).write(to: bookDir.appendingPathComponent("book.pdf"))
        defer { try? FileManager.default.removeItem(at: bookDir) }

        var lastProgress: WebDAVSyncProgress?
        let scope = WebDAVBackupScope(
            booksAndProgress: true,
            sourcesAndRules: false,
            notesAndStudy: false,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: true
        )
        _ = try await service.uploadCurrentSnapshot(from: ctx, scope: scope, onDetailedProgress: { progress in
            lastProgress = progress
        })

        let final = try #require(lastProgress)
        #expect(final.hasWarnings)
        #expect(final.currentItem != "全部同步完成")
        #expect(final.currentItem.contains("上传失败"))
        #expect(final.completedStages.contains { $0.contains("五百错误测试书") && $0.contains("上传失败 1 本") })
    }

    // MARK: - 03. Narrowed Manual Scope Preserves Cloud Notes & Archives Pre-Overwrite Snapshot

    @Test @MainActor func narrowedManualBackupArchivesOldSnapshotAndPreservesUnselectedNotes() async throws {
        let server = AuditDAVMemoryServer()
        let service = server.makeService(folder: "narrow-scope-\(UUID().uuidString)")

        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)
        let book = Book(title: "笔记保卫战", author: "作者", sourceType: .customAPI, totalChapters: 2)
        ctx.insert(book)
        ctx.insert(LocalReaderNote(
            bookID: book.id,
            chapterIndex: 0,
            paragraphIndex: 1,
            paragraphExcerpt: "原文摘录",
            content: "不能消失的珍贵云端笔记",
            bookTitle: book.title,
            chapterTitle: "第一章"
        ))
        try ctx.save()

        // 1. First backup with books + notes
        let fullScope = WebDAVBackupScope(
            booksAndProgress: true,
            sourcesAndRules: false,
            notesAndStudy: true,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: false
        )
        _ = try await service.uploadCurrentSnapshot(from: ctx, scope: fullScope)

        // 2. Second backup with notes unchecked
        let booksOnlyScope = WebDAVBackupScope(
            booksAndProgress: true,
            sourcesAndRules: false,
            notesAndStudy: false,
            readerPreferences: false,
            customTemplates: false,
            themes: false,
            localBooks: false
        )
        let secondPayload = try await service.uploadCurrentSnapshot(from: ctx, scope: booksOnlyScope)
        #expect(secondPayload.notes.count == 1)
        #expect(secondPayload.notes.first?.content == "不能消失的珍贵云端笔记")
        #expect(server.storedPaths().contains { $0.contains("/history-") && $0.hasSuffix(".json") })

        // Verify remote main backup still retains the note
        let remotePayload = try await service.downloadBackup()
        #expect(remotePayload.notes.count == 1)
        #expect(remotePayload.notes.first?.content == "不能消失的珍贵云端笔记")

        // 3. If history snapshot archival fails, narrowed backup must abort instead of silently overwriting.
        server.rejectHistoryUploads = true
        do {
            _ = try await service.uploadCurrentSnapshot(from: ctx, scope: booksOnlyScope)
            Issue.record("Expected narrowed backup to throw when pre-overwrite history snapshot fails")
        } catch {
            // Expected protective error
        }
    }

    // MARK: - 04, 05, 07. Vertical Cross-Chapter Progress, Tail Bookmark Round-Trip & Progress Continuity

    @Test @MainActor func verticalCrossChapterDiscardsStalePendingSaveAndPreservesExactBookmarkAndProgress() async throws {
        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)
        let ch0Body = (0..<70).map { "第\($0)段 第一章长安夜雨，灯下读书，故人踏雪而来。" }.joined(separator: "\n")
        let ch1Body = (0..<70).map { "第\($0)段 第二章朱雀街风起，孤灯照雪，长剑出鞘。" }.joined(separator: "\n")
        let book = Book(title: "连续滚动验收书", author: "测试", sourceType: .localTXT, totalChapters: 2)
        ctx.insert(book)
        ctx.insert(Chapter(index: 0, title: "第1章 灯下故人", cachedContent: ch0Body, book: book))
        ctx.insert(Chapter(index: 1, title: "第10章 朱雀风起", cachedContent: ch1Body, book: book))
        try ctx.save()

        let suite = "test.v039.vertical.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical

        let vm = ReaderViewModel(
            book: book,
            modelContext: ctx,
            settings: settings,
            apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: false)
        )
        defer { vm.setPrivacyLocked(true) }
        vm.updateViewportSize(CGSize(width: 390, height: 760))
        await vm.loadInitialChapter()
        if let anchor = vm.prepareVerticalScrollAnchor(), vm.beginApplyingVerticalScrollAnchor(anchor) {
            vm.didApplyVerticalScrollAnchor(anchor)
        }
        vm.ensureVerticalStylingCurrent()

        // Append chapter 1 as vertical tail segment
        await vm.appendNextVerticalChapterIfNeeded()
        #expect(vm.verticalTailSegments.count == 1)

        // 04: Trigger pending throttled save near end of chapter 0, then cross into chapter 1
        let headToken = try #require(vm.verticalHeadSegment?.renderToken)
        vm.deferIntraChapterPersistence = true
        vm.updateVerticalReadingPosition(paragraphIndex: 65, renderToken: headToken)
        #expect(vm.hasPendingProgressSave)

        vm.activateScrolledVerticalChapter(to: 1)
        #expect(vm.currentChapterIndex == 1)
        #expect(!vm.hasPendingProgressSave)
        #expect(book.currentChapterIndex == 1)
        #expect(book.currentCharOffset == 0)

        // Flushing on exit must NOT revert back to chapter 0
        vm.flushProgressSave(updateLastReadAt: true)
        #expect(book.currentChapterIndex == 1)
        #expect(book.currentCharOffset == 0)

        // 07: Progress fraction at chapter 1 start vs paragraph 53 must advance monotonically
        let startFrac = try #require(vm.verticalChapterProgressFraction)
        let tailToken = try #require(vm.verticalTailSegments.first?.renderToken)
        vm.updateVerticalReadingPosition(paragraphIndex: 53, renderToken: tailToken)
        let midFrac = try #require(vm.verticalChapterProgressFraction)
        #expect(midFrac > startFrac + 0.5)

        // 05: Add bookmark at paragraph 53 in tail segment, jump back, and verify exact paragraph 53 & consistent progress
        vm.toggleBookmark()
        let savedBookmark = try #require(book.bookmarks.first)
        #expect(savedBookmark.chapterIndex == 1)
        #expect(savedBookmark.excerpt.hasPrefix("第53段"))

        await vm.jumpToBookmark(savedBookmark)
        #expect(vm.currentChapterIndex == 1)
        #expect(vm.currentVerticalParagraphIndex == 53)
        let restoredFrac = try #require(vm.verticalChapterProgressFraction)
        #expect(abs(restoredFrac - midFrac) < 0.001)
    }

    // MARK: - 06. BookSourceParseCache Invalidates Independently From Digest

    @Test func bookSourceParseCacheSeparatesDigestAndParsedSourceState() {
        var cache = BookSourceParseCache()
        let oldJSON = #"{"bookSourceUrl":"https://src.example.com","bookSourceName":"Old","searchUrl":"/search/old"}"#
        let newJSON = #"{"bookSourceUrl":"https://src.example.com","bookSourceName":"New","searchUrl":"/search/new"}"#
        let invalidJSON = "{broken-json"

        // Order A: parse -> update JSON -> digest -> parse
        #expect(cache.source(for: oldJSON)?.searchUrl == "/search/old")
        let newDigest = cache.digest(for: newJSON)
        #expect(newDigest.length == newJSON.utf8.count)
        #expect(cache.source(for: newJSON)?.bookSourceName == "New")
        #expect(cache.source(for: newJSON)?.searchUrl == "/search/new")

        // Order B: invalid JSON -> digest valid JSON -> parse valid JSON
        #expect(cache.source(for: invalidJSON) == nil)
        _ = cache.digest(for: oldJSON)
        #expect(cache.source(for: oldJSON)?.bookSourceName == "Old")
    }

    // MARK: - 09. Reading Journal Top Goal Summary Matches Per-Activity Goal Rules

    @Test func readingGoalSummaryNeverMarksUnconfiguredOrIncompleteReadingAsAchieved() {
        let dayKey = "2026-12-22"
        let sessions = [
            ReadingSessionSnapshot(bookID: UUID(), bookTitle: "看书", dayKey: dayKey, durationSeconds: 901, startedAt: Date(), activityKind: .reading),
            ReadingSessionSnapshot(bookID: UUID(), bookTitle: "听书", dayKey: dayKey, durationSeconds: 1800, startedAt: Date(), activityKind: .listening),
            ReadingSessionSnapshot(bookID: UUID(), bookTitle: "旧记录", dayKey: dayKey, durationSeconds: 77, startedAt: Date(), activityKind: nil)
        ]

        // 1. Unconfigured: never achieved
        let unconfiguredDay = ReadingGoalCalculator.day(dayKey, sessions: sessions, goal: nil, today: dayKey)
        let unconfiguredSummary = ReadingGoalCalculator.summary(for: unconfiguredDay, goal: nil)
        #expect(!unconfiguredSummary.hasConfiguredGoal)
        #expect(!unconfiguredSummary.isAchieved)
        #expect(unconfiguredSummary.readingGoalMinutes == 0)

        // 2. Both 30m configured: reading 15m01s incomplete, listening 30m achieved -> top summary NOT achieved
        let both30 = DailyReadingGoal(dayKey: dayKey, readingSeconds: 1800, listeningSeconds: 1800)
        let bothDay = ReadingGoalCalculator.day(dayKey, sessions: sessions, goal: both30, today: dayKey)
        let bothSummary = ReadingGoalCalculator.summary(for: bothDay, goal: both30)
        #expect(bothSummary.hasConfiguredGoal)
        #expect(!bothSummary.isAchieved)
        #expect(bothSummary.readingGoalMinutes == 30)
        #expect(bothSummary.listeningGoalMinutes == 30)

        // 3. Small goals (5m / 10m) must stay exact and never clamp up to 15m
        let small5 = DailyReadingGoal(dayKey: dayKey, readingSeconds: 300, listeningSeconds: nil)
        let small5Day = ReadingGoalCalculator.day(dayKey, sessions: sessions, goal: small5, today: dayKey)
        let small5Summary = ReadingGoalCalculator.summary(for: small5Day, goal: small5)
        #expect(small5Summary.readingGoalMinutes == 5)
        #expect(small5Summary.isAchieved)

        let small10 = DailyReadingGoal(dayKey: dayKey, readingSeconds: 600, listeningSeconds: nil)
        let small10Day = ReadingGoalCalculator.day(dayKey, sessions: sessions, goal: small10, today: dayKey)
        let small10Summary = ReadingGoalCalculator.summary(for: small10Day, goal: small10)
        #expect(small10Summary.readingGoalMinutes == 10)
        #expect(small10Summary.isAchieved)
    }

    // MARK: - TTS Starts From Current Page & Respects Free Browsing Ahead

    @Test @MainActor func ttsStartsFromCurrentPageParagraphAndDoesNotJumpBackWhenUserReadsAhead() async throws {
        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)
        let body = (0..<40).map { "第\($0)段 长安秋夜长风微凉，青砖长街灯影摇曳，少年执伞独行。" }.joined(separator: "\n")
        let book = Book(title: "朗读起播与跟随测试", author: "测试", sourceType: .localTXT, totalChapters: 1)
        ctx.insert(book)
        ctx.insert(Chapter(index: 0, title: "第一章 夜行", cachedContent: body, book: book))
        try ctx.save()

        let suite = "test.tts.page.start.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .slide

        let vm = ReaderViewModel(
            book: book,
            modelContext: ctx,
            settings: settings,
            apiConfigSnapshot: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: false)
        )
        defer { vm.setPrivacyLocked(true) }
        vm.updateViewportSize(CGSize(width: 390, height: 700))
        await vm.loadInitialChapter()

        #expect(vm.pageSlices.count >= 4)
        // Page 0 starts at chunk 0 (chapter title)
        #expect(vm.currentPageFirstTTSParagraphIndex() == 0)

        // Turning to page 2 must start TTS from page 2's first visible paragraph (NOT 0)
        vm.jumpToPage(2)
        let page2StartChunk = vm.currentPageFirstTTSParagraphIndex()
        #expect(page2StartChunk > 1)
        let chunks = TTSPlayer.splitSpeakableChunks(title: vm.currentChapterTitle, text: vm.currentChapterText)
        #expect(chunks.indices.contains(page2StartChunk))

        // Auto-follow turns page when user is still on the previous spoken page
        #expect(ReaderViewModel.shouldAutoFollowTTSPage(
            currentPageIndex: 2,
            previousSpokenPageIndex: 2,
            nextSpokenPageIndex: 3,
            isAutoFollowEnabled: true
        ))
        // Once user flips ahead to page 5 while TTS advances 2 -> 3, never jump back
        #expect(!ReaderViewModel.shouldAutoFollowTTSPage(
            currentPageIndex: 5,
            previousSpokenPageIndex: 2,
            nextSpokenPageIndex: 3,
            isAutoFollowEnabled: true
        ))
        // When auto-follow is paused after manual browsing, never jump even if pages differ
        #expect(!ReaderViewModel.shouldAutoFollowTTSPage(
            currentPageIndex: 3,
            previousSpokenPageIndex: 3,
            nextSpokenPageIndex: 4,
            isAutoFollowEnabled: false
        ))
    }

    // MARK: - Full-Repo Audit Regressions (SSRF, Partial WebDAV 503, Time Machine v2 Merge, CloudKit Batching, Control Bridge)

    @Test func ssrfAndOfflineCSSSandboxBlockObfuscatedLoopbackAndStyleBreakouts() {
        let blockedURLs = [
            "http://127.0.0.1:8765/api/ping",
            "http://2130706433:8765/api/ping",
            "http://127.1:8080/",
            "http://0x7f000001:8765/",
            "http://0177.0.0.1:8080/",
            "http://localhost.:8765/",
            "http://iphone.local.:8080/",
            "http://[64:ff9b::7f00:1]/"
        ]
        for raw in blockedURLs {
            let url = URL(string: raw)!
            #expect(!WebArticleImporter.isSafePublicURL(url), "Expected \(raw) to be blocked")
            #expect(!WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: "https://books.example.com"))
        }

        // Cross-origin public book source cannot hit LAN router, while a self-hosted LAN source can hit its own IP
        let lanTarget = URL(string: "http://192.168.1.50:8080/api/books")!
        #expect(!WebArticleImporter.isAllowedBookSourceURL(lanTarget, sourceBaseURL: "https://evil.example.com"))
        #expect(WebArticleImporter.isAllowedBookSourceURL(lanTarget, sourceBaseURL: "http://192.168.1.50:8080"))
        #expect(!WebArticleImporter.isAllowedBookSourceURL(URL(string: "http://127.0.0.1:8765/api/ping")!, sourceBaseURL: "http://127.0.0.1:8765"))

        // Nested CSS breakout strings must reach a safe fixed point
        let sanitizedCSS = OfflineHTMLSandbox.sanitizeCSS("body{color:red}</sty</stylele><script>alert(1)</script>@im</styleport url(https://evil.example);")
        #expect(!sanitizedCSS.lowercased().contains("</style"))
        #expect(!sanitizedCSS.lowercased().contains("@import"))
    }

    @Test @MainActor func silentPartialWebDAVUploadAbortsOnTransient503InsteadOfWipingRemoteThemes() async throws {
        let server = AuditDAVMemoryServer()
        let service = server.makeService(folder: "Partial503Guard")
        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)

        let themeSuite = "test.audit.partial503.\(UUID().uuidString)"
        let themeDefaults = try #require(UserDefaults(suiteName: themeSuite))
        let assetDir = FileManager.default.temporaryDirectory.appendingPathComponent("AuditAssets_\(UUID().uuidString)", isDirectory: true)
        defer {
            themeDefaults.removePersistentDomain(forName: themeSuite)
            try? FileManager.default.removeItem(at: assetDir)
        }
        let tm = ThemeManager(defaults: themeDefaults, assetStore: ThemeAssetStore(directoryURL: assetDir))
        let customPack = try tm.duplicatePack(ThemePack.builtInPacks[0], name: "云端珍藏主题", activateGlobal: true)

        let book = Book(title: "测试藏书", author: "作者", sourceType: .legadoSource, totalChapters: 10)
        ctx.insert(book)
        try ctx.save()

        // 1. Initial full backup uploads custom theme to cloud
        _ = try await service.uploadCurrentSnapshot(from: ctx, themeManager: tm, scope: .all, forceOverwrite: true)
        let before = try await service.downloadBackup()
        #expect(before.themes?.customPacks.contains(where: { $0.id == customPack.id }) == true)

        // 2. Simulate transient HTTP 503 during silent auto-sync (`themes = false`, `forceOverwrite = true`)
        server.rejectGETSnapshotWithStatus = 503
        book.currentChapterIndex = 4
        try ctx.save()

        var didThrow = false
        do {
            _ = try await service.uploadCurrentSnapshot(
                from: ctx,
                themeManager: tm,
                scope: WebDAVBackupScope.all.forSilentAutoSync,
                forceOverwrite: true
            )
        } catch {
            didThrow = true
        }
        #expect(didThrow)

        // 3. Once 503 clears, verify remote custom theme was NEVER wiped
        server.rejectGETSnapshotWithStatus = nil
        let after = try await service.downloadBackup()
        #expect(after.themes?.customPacks.contains(where: { $0.id == customPack.id }) == true)
    }

    @Test @MainActor func localTimeMachineSnapshotIncludesFullPayloadAndPreservesNewerLocalCodexOnRestore() throws {
        let fm = FileManager.default
        let backupDir = fm.temporaryDirectory.appendingPathComponent("AuditTimeMachine_\(UUID().uuidString)", isDirectory: true)
        let assetDir = fm.temporaryDirectory.appendingPathComponent("AuditTMAssets_\(UUID().uuidString)", isDirectory: true)
        let suite = "test.audit.tm.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: backupDir)
            try? fm.removeItem(at: assetDir)
        }

        let container = try makeMemoryContainer()
        let ctx = ModelContext(container)
        let settings = ReaderSettingsStore(defaults: defaults)
        let tm = ThemeManager(defaults: defaults, assetStore: ThemeAssetStore(directoryURL: assetDir))

        let book = Book(title: "时光机全量测试", author: "作者", sourceType: .legadoSource, sourceIdentifier: "https://source.audit.test", bookURL: "https://source.audit.test/b/1", totalChapters: 5)
        let source = BookSourceRecord(sourceURL: "https://source.audit.test", name: "审计书源", groupName: "精选", enabled: true, rawJSON: "{\"bookSourceUrl\":\"https://source.audit.test\",\"bookSourceName\":\"审计书源\"}")
        let note = LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 2, paragraphExcerpt: "摘录原文", content: "重要批注", bookTitle: book.title, chapterTitle: "第二章")
        ctx.insert(book)
        ctx.insert(source)
        ctx.insert(note)
        try ctx.save()

        let snapshotURL = try LocalBackupSnapshotService.shared.createSnapshot(
            label: "safety_point",
            password: nil,
            modelContext: ctx,
            settings: settings,
            themeManager: tm,
            backupsDirectory: backupDir,
            fileManager: fm
        )
        let preview = try LocalBackupSnapshotService.shared.previewRestore(from: snapshotURL, fileManager: fm)
        #expect(preview.hasFullPayload)
        #expect(preview.bookSourcesToRestore == 1)
        #expect(preview.notesToRestore == 1)

        // Add a brand-new local worldbuilding entry AFTER the snapshot was taken, and delete the source/note locally
        let postBackupEntry = WorldbuildingEntry(bookID: book.id, category: .faction, name: "快照后新增势力", summary: "绝不能被旧快照抹掉")
        WorldbuildingCodexStore.shared.add(postBackupEntry)
        defer { WorldbuildingCodexStore.shared.delete(id: postBackupEntry.id) }
        ctx.delete(source)
        ctx.delete(note)
        try ctx.save()

        let summary = try LocalBackupSnapshotService.shared.restoreSnapshot(
            from: snapshotURL,
            modelContext: ctx,
            settings: settings,
            themeManager: tm,
            backupsDirectory: backupDir,
            defaults: defaults,
            fileManager: fm
        )
        #expect(summary.restoredBookSourcesCount == 1)
        #expect(summary.restoredNotesCount == 1)
        #expect(WorldbuildingCodexStore.shared.entries(for: book.id).contains(where: { $0.id == postBackupEntry.id }))
    }

    @Test func cloudKitBatchingAndMediaScopedRecordNamesAndControlBridgePeek() {
        let novelRec = CloudKitSyncService.deterministicRecordName(title: "绍宋", author: "榴弹怕水", mediaCategory: .novel)
        let defaultRec = CloudKitSyncService.deterministicRecordName(title: "绍宋", author: "榴弹怕水")
        let audioRec = CloudKitSyncService.deterministicRecordName(title: "绍宋", author: "榴弹怕水", mediaCategory: .audio)
        let dramaRec = CloudKitSyncService.deterministicRecordName(title: "绍宋", author: "榴弹怕水", mediaCategory: .video)
        #expect(novelRec == defaultRec)
        #expect(novelRec != audioRec)
        #expect(audioRec != dramaRec)

        let items = Array(0..<755)
        let batches = CloudKitSyncService.chunkedBatches(items)
        #expect(batches.map(\.count) == [350, 350, 55])

        let suite = "test.control.peek.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        GuanyeControlActionBridge.enqueueRoute("guanye://open?bookId=123", defaults: defaults)
        #expect(GuanyeControlActionBridge.peekPendingRoute(defaults: defaults)?.host == "open")
        // Non-destructive peek leaves the route intact for MainTabView consumption
        #expect(GuanyeControlActionBridge.consumePendingRoute(defaults: defaults)?.absoluteString == "guanye://open?bookId=123")
        #expect(GuanyeControlActionBridge.consumePendingRoute(defaults: defaults) == nil)
    }

    // MARK: - Helpers

    private func makeMemoryContainer() throws -> ModelContainer {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self,
            PendingTXTRecovery.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }
}

private final class AuditDAVMemoryServer: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: (data: Data, etag: String)] = [:]
    private var etagCounter = 0
    var rejectZIPUploadsWithStatus: Int? = nil
    var rejectHistoryUploads: Bool = false
    var rejectGETSnapshotWithStatus: Int? = nil

    func storedPaths() -> [String] {
        lock.withLock { Array(files.keys) }
    }

    func makeService(folder: String) -> WebDAVSyncService {
        let host = "audit-\(UUID().uuidString.lowercased()).dav.local"
        AuditMemoryDAVProtocol.register(server: self, forHost: host)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [AuditMemoryDAVProtocol.self]
        let session = URLSession(configuration: cfg)
        let snapshot = WebDAVConfigSnapshot(
            serverURL: "https://\(host)/dav/",
            username: "u",
            password: "p",
            remoteFolder: folder
        )
        return WebDAVSyncService(config: snapshot, session: session, versionStore: WebDAVVersionStore())
    }

    func handle(_ request: URLRequest) -> (HTTPURLResponse, Data) {
        let url = request.url ?? URL(string: "https://invalid.local/")!
        let path = url.path
        let method = request.httpMethod ?? "GET"

        return lock.withLock {
            func resp(_ status: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
                HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            }

            switch method {
            case "MKCOL":
                return (resp(201), Data())
            case "PROPFIND":
                let prefix = path.hasSuffix("/") ? path : path + "/"
                let children = files.keys.filter { $0.hasPrefix(prefix) }
                let xml = "<d:multistatus xmlns:d=\"DAV:\">"
                    + children.map { "<d:response><d:href>\($0)</d:href></d:response>" }.joined()
                    + "</d:multistatus>"
                return (resp(207, headers: ["Content-Type": "application/xml"]), Data(xml.utf8))
            case "HEAD":
                if let entry = files[path] {
                    return (resp(200, headers: ["ETag": entry.etag]), Data())
                }
                return (resp(404), Data())
            case "GET":
                if path.hasSuffix("novelreader_backup.json"), let errStatus = rejectGETSnapshotWithStatus {
                    return (resp(errStatus), Data())
                }
                if let entry = files[path] {
                    return (resp(200, headers: ["ETag": entry.etag]), entry.data)
                }
                return (resp(404), Data())
            case "PUT":
                if path.hasSuffix(".zip"), let rejectStatus = rejectZIPUploadsWithStatus {
                    return (resp(rejectStatus), Data())
                }
                if path.contains("/history-"), rejectHistoryUploads {
                    return (resp(500), Data())
                }
                let body = Self.readBody(from: request)
                etagCounter += 1
                let etag = "\"v\(etagCounter)\""
                files[path] = (body, etag)
                return (resp(201, headers: ["ETag": etag]), Data())
            default:
                return (resp(405), Data())
            }
        }
    }

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable {
            let n = stream.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }
}

private final class AuditMemoryDAVProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var registry: [String: AuditDAVMemoryServer] = [:]

    static func register(server: AuditDAVMemoryServer, forHost host: String) {
        lock.withLock { registry[host] = server }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return lock.withLock { registry[host] != nil }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let host = request.url?.host,
              let server = Self.lock.withLock({ Self.registry[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let (response, data) = server.handle(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
