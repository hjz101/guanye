import Foundation
import SwiftData
import Testing
import UIKit
import ZIPFoundation
@testable import NovelReader

@Suite("SwiftData 启动急救与 AI 档案/主题壁纸全量恢复")
struct SwiftDataStoreRecoveryTests {

    @Test("损坏的 default.store 启动不崩溃、自动归档原库与 WAL/SHM，重置后可正常写入")
    @MainActor
    func corruptedStoreTriggersRescueAndQuarantineReset() throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeStoreRecoveryTest_\(UUID().uuidString)", isDirectory: true)
        let storeURL = rootDir.appendingPathComponent("default.store")
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: storeURL.path + "-shm")
        let rescueRoot = rootDir.appendingPathComponent("GuanyeStoreRescue", isDirectory: true)
        try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        let corruptStoreBytes = Data("NOT-A-VALID-SQLITE-DATABASE-PAYLOAD-0123456789".utf8)
        let corruptWalBytes = Data("CORRUPT-WAL-BYTES".utf8)
        let corruptShmBytes = Data("CORRUPT-SHM-BYTES".utf8)
        try corruptStoreBytes.write(to: storeURL)
        try corruptWalBytes.write(to: walURL)
        try corruptShmBytes.write(to: shmURL)

        let outcome = SwiftDataStoreRecovery.openOrRescue(
            schema: NovelReaderApp.appSchema,
            storeURL: storeURL,
            rescueRootURL: rescueRoot,
            fileManager: fm
        )

        guard case .recoveredInMemory(let fallbackContainer, let context) = outcome else {
            Issue.record("Expected corrupted store to trigger .recoveredInMemory instead of opening")
            return
        }

        // 1. Original store files remain untouched until user explicitly resets.
        #expect((try? Data(contentsOf: storeURL)) == corruptStoreBytes)
        #expect((try? Data(contentsOf: walURL)) == corruptWalBytes)
        #expect((try? Data(contentsOf: shmURL)) == corruptShmBytes)

        // 2. Rescue copy directory and exportable ZIP archive both contain exact original bytes.
        let rescueDir = try #require(context.rescuedDirectoryURL)
        #expect((try? Data(contentsOf: rescueDir.appendingPathComponent("default.store"))) == corruptStoreBytes)
        #expect((try? Data(contentsOf: rescueDir.appendingPathComponent("default.store-wal"))) == corruptWalBytes)

        let zipURL = try #require(context.rescuedArchiveURL)
        let archive = try Archive(url: zipURL, accessMode: .read)
        let entryNames = Set(archive.map(\.path))
        #expect(entryNames.contains("default.store"))
        #expect(entryNames.contains("default.store-wal"))
        #expect(entryNames.contains("default.store-shm"))

        // 3. Fallback in-memory container is operational so UI can render safely.
        fallbackContainer.mainContext.insert(Book(title: "内存兜底校验", author: "测试", sourceType: .localTXT))
        try fallbackContainer.mainContext.save()

        // 4. Explicit quarantine + reset preserves original bytes and creates a healthy on-disk store.
        let (freshContainer, quarantineDir) = try SwiftDataStoreRecovery.quarantineAndResetStore(
            schema: NovelReaderApp.appSchema,
            storeURL: storeURL,
            rescueRootURL: rescueRoot,
            fileManager: fm
        )
        #expect((try? Data(contentsOf: quarantineDir.appendingPathComponent("default.store"))) == corruptStoreBytes)
        #expect((try? Data(contentsOf: quarantineDir.appendingPathComponent("default.store-wal"))) == corruptWalBytes)

        freshContainer.mainContext.insert(Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT))
        try freshContainer.mainContext.save()
        let books = try freshContainer.mainContext.fetch(FetchDescriptor<Book>())
        #expect(books.count == 1)
        #expect(books.first?.title == "绍宋")
    }

    @Test("加密备份密码错误时 resetAndRestore 拒绝执行且不触碰原损坏数据库，密码正确时归档并完整恢复")
    @MainActor
    func resetAndRestoreValidatesPassphraseBeforeQuarantine() async throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeBootstrapRestoreTest_\(UUID().uuidString)", isDirectory: true)
        let backupsDir = rootDir.appendingPathComponent("Backups", isDirectory: true)
        let rescueRoot = rootDir.appendingPathComponent("Rescue", isDirectory: true)
        let storeURL = rootDir.appendingPathComponent("default.store")
        let themeDir = rootDir.appendingPathComponent("Themes", isDirectory: true)
        let assetsDir = rootDir.appendingPathComponent("Assets", isDirectory: true)
        for dir in [backupsDir, rescueRoot, themeDir, assetsDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: rootDir) }

        let suiteName = "GuanyeBootstrapRestore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Create an encrypted backup containing 1 book
        let srcContainer = try ModelContainer(
            for: NovelReaderApp.appSchema,
            configurations: ModelConfiguration(schema: NovelReaderApp.appSchema, isStoredInMemoryOnly: true)
        )
        srcContainer.mainContext.insert(Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .localTXT, currentChapterIndex: 42))
        try srcContainer.mainContext.save()

        let themeManager = ThemeManager(defaults: defaults, storageDirectory: themeDir, assetStore: ThemeAssetStore(directoryURL: assetsDir))
        let settings = ReaderSettingsStore()
        let backupService = LocalBackupSnapshotService()
        let backupURL = try backupService.createSnapshot(
            label: "rescue_enc",
            password: "correct-password",
            modelContext: srcContainer.mainContext,
            settings: settings,
            themeManager: themeManager,
            backupsDirectory: backupsDir
        )

        // Write a corrupted store file and bootstrap in recovery mode
        let corruptBytes = Data("CORRUPTED-STORE-DATA-DO-NOT-DELETE".utf8)
        try corruptBytes.write(to: storeURL)
        guard case .recoveredInMemory(let fallback, let context) = SwiftDataStoreRecovery.openOrRescue(
            schema: NovelReaderApp.appSchema,
            storeURL: storeURL,
            rescueRootURL: rescueRoot,
            fileManager: fm
        ) else {
            Issue.record("Expected recovery outcome")
            return
        }
        let bootstrap = AppModelContainerBootstrap(
            schema: NovelReaderApp.appSchema,
            storeURL: storeURL,
            container: fallback,
            recoveryContext: context
        )

        // 1. Wrong password must throw BEFORE touching the original store file
        #expect(throws: Error.self) {
            _ = try bootstrap.resetAndRestore(
                from: backupURL,
                password: "wrong-password",
                settings: settings,
                themeManager: themeManager,
                rescueRootURL: rescueRoot,
                backupsDirectory: backupsDir
            )
        }
        #expect((try? Data(contentsOf: storeURL)) == corruptBytes)
        #expect(bootstrap.recoveryContext != nil)
        #expect(bootstrap.containerGeneration == 0)

        // 2. Correct password quarantines corrupted store, initializes fresh on-disk DB, restores backup, and exits recovery mode
        _ = try bootstrap.resetAndRestore(
            from: backupURL,
            password: "correct-password",
            settings: settings,
            themeManager: themeManager,
            rescueRootURL: rescueRoot,
            backupsDirectory: backupsDir
        )
        #expect(bootstrap.recoveryContext == nil)
        #expect(bootstrap.containerGeneration == 1)
    }

    @Test("全量本地备份往返恢复完整保留 AI 伴读角色/设定/伏笔/记忆与自定义主题全部壁纸")
    @MainActor
    func fullLocalBackupRoundTripPreservesAIArchiveAndThemeWallpapers() async throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("GuanyeAIThemeBackupTest_\(UUID().uuidString)", isDirectory: true)
        let backupsDir = rootDir.appendingPathComponent("Backups", isDirectory: true)
        let srcBooksRoot = rootDir.appendingPathComponent("SrcBooks", isDirectory: true)
        let dstBooksRoot = rootDir.appendingPathComponent("DstBooks", isDirectory: true)
        let srcThemeDir = rootDir.appendingPathComponent("SrcThemes", isDirectory: true)
        let dstThemeDir = rootDir.appendingPathComponent("DstThemes", isDirectory: true)
        let srcAssetsDir = rootDir.appendingPathComponent("SrcAssets", isDirectory: true)
        let dstAssetsDir = rootDir.appendingPathComponent("DstAssets", isDirectory: true)
        for dir in [backupsDir, srcBooksRoot, dstBooksRoot, srcThemeDir, dstThemeDir, srcAssetsDir, dstAssetsDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: rootDir) }

        let srcDefaultsSuite = "GuanyeAIThemeSrc.\(UUID().uuidString)"
        let dstDefaultsSuite = "GuanyeAIThemeDst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcDefaultsSuite)!
        let dstDefaults = UserDefaults(suiteName: dstDefaultsSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcDefaultsSuite)
            dstDefaults.removePersistentDomain(forName: dstDefaultsSuite)
        }

        let srcContainer = try ModelContainer(
            for: NovelReaderApp.appSchema,
            configurations: ModelConfiguration(schema: NovelReaderApp.appSchema, isStoredInMemoryOnly: true)
        )
        let srcCtx = srcContainer.mainContext

        // 1. Seed book + local TXT file + AI character entry (with historyJSON) + worldbuilding + foreshadowing + AI memory
        let book = Book(title: "绍宋", author: "榴弹怕水", sourceType: .localTXT, currentChapterIndex: 120, currentCharOffset: 88)
        srcCtx.insert(book)
        let bookDir = srcBooksRoot.appendingPathComponent(book.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: bookDir, withIntermediateDirectories: true)
        try Data("第一章 绍宋\n官家御驾亲征。\n".utf8).write(to: bookDir.appendingPathComponent("shaosong.txt"))
        let charRow = BookCharacterEntry(
            bookID: book.id,
            bookTitle: book.title,
            firstSeenChapterIndex: 1,
            lastSeenChapterIndex: 120,
            name: "赵玖",
            summary: "亲征北伐的大宋官家",
            aliases: "官家,康王"
        )
        charRow.historyJSON = #"[{"chapterIndex":12,"note":"建康整军"}]"#
        srcCtx.insert(charRow)
        try srcCtx.save()

        let codexEntry = WorldbuildingEntry(
            bookID: book.id,
            category: .faction,
            name: "御营后备军_\(book.id.uuidString.prefix(6))",
            summary: "新编一万精锐"
        )
        WorldbuildingCodexStore.shared.add(codexEntry)

        let clue = ForeshadowingClue(
            bookID: book.id,
            bookTitle: book.title,
            chapterIndex: 35,
            chapterTitle: "第三十五章",
            excerpt: "金军南下粮道空虚",
            note: "金军南下粮道伏笔_\(book.id.uuidString.prefix(6))"
        )
        ForeshadowingStore.shared.mergeFromBackup([clue])

        let digest = AICompanionPlotDigest(
            startChapterIndex: 1,
            endChapterIndex: 120,
            summary: "北伐前夜整军备战"
        )
        let seededMemory = AICompanionBookMemory(bookID: book.id, digests: [digest])
        AICompanionMemoryStore.shared.mergeFromBackup([seededMemory])

        defer {
            WorldbuildingCodexStore.shared.delete(id: codexEntry.id)
            ForeshadowingStore.shared.deleteAll(for: book.id)
            AICompanionMemoryStore.shared.clearBookMemory(bookID: book.id)
        }

        // 2. Seed custom theme pack with global light/dark, landscape, tab override, settingsCard 9-slice, and reader wallpapers
        let srcAssetStore = ThemeAssetStore(directoryURL: srcAssetsDir)
        let srcThemeManager = ThemeManager(defaults: srcDefaults, storageDirectory: srcThemeDir, assetStore: srcAssetStore)

        func makeSolidPNG(_ color: UIColor) -> Data {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
            return renderer.pngData { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
        }
        let lightData = makeSolidPNG(.systemRed)
        let darkData = makeSolidPNG(.systemBlue)
        let landscapeData = makeSolidPNG(.systemGreen)
        let tabData = makeSolidPNG(.systemOrange)
        let nineSliceData = makeSolidPNG(.systemPurple)
        let paperData = makeSolidPNG(.systemTeal)

        let lightBg = try srcAssetStore.saveRawAssetData(lightData, preferredExtension: "png")
        let darkBg = try srcAssetStore.saveRawAssetData(darkData, preferredExtension: "png")
        let landscapeBg = try srcAssetStore.saveRawAssetData(landscapeData, preferredExtension: "png")
        let tabBg = try srcAssetStore.saveRawAssetData(tabData, preferredExtension: "png")
        let nineSliceLight = try srcAssetStore.saveRawAssetData(nineSliceData, preferredExtension: "png")
        let readerPaperBg = try srcAssetStore.saveRawAssetData(paperData, preferredExtension: "png")

        var pack = ThemePack(name: "松风入墨测试包", baseSkin: .mistCeladon)
        pack.chrome.backgroundImageFilename = lightBg
        pack.chrome.darkBackgroundImageFilename = darkBg
        pack.chrome.landscapeBackgroundImageFilename = landscapeBg
        pack.chrome.tabWallpaperOverrides["bookshelf"] = TabWallpaperOverride(lightImageFilename: tabBg)
        pack.chrome.settingsCard.nineSlice = CardNineSliceConfig(isEnabled: true, lightImageFilename: nineSliceLight)
        pack.readerPaper.backgroundImageFilename = readerPaperBg
        #expect(srcThemeManager.updatePack(pack, pruneOrphans: false))
        srcThemeManager.selectPack(pack.id)

        // 3. Export encrypted full local backup
        let service = LocalBackupSnapshotService()
        let settings = ReaderSettingsStore()
        let backupResult = try await service.createFullBackupAsync(
            scope: .all,
            label: "ai_theme_roundtrip",
            password: "roundtrip-secret-pass",
            modelContext: srcCtx,
            settings: settings,
            themeManager: srcThemeManager,
            backupsDirectory: backupsDir,
            localBooksRoot: srcBooksRoot,
            defaults: srcDefaults
        )

        // 4. Wipe AI stores and restore into completely fresh container + empty ThemeManager & AssetStore
        WorldbuildingCodexStore.shared.delete(id: codexEntry.id)
        ForeshadowingStore.shared.deleteAll(for: book.id)
        AICompanionMemoryStore.shared.clearBookMemory(bookID: book.id)

        let dstContainer = try ModelContainer(
            for: NovelReaderApp.appSchema,
            configurations: ModelConfiguration(schema: NovelReaderApp.appSchema, isStoredInMemoryOnly: true)
        )
        let dstCtx = dstContainer.mainContext
        let dstAssetStore = ThemeAssetStore(directoryURL: dstAssetsDir)
        let dstThemeManager = ThemeManager(defaults: dstDefaults, storageDirectory: dstThemeDir, assetStore: dstAssetStore)

        let summary = try service.restoreSnapshot(
            from: backupResult.fileURL,
            password: "roundtrip-secret-pass",
            modelContext: dstCtx,
            settings: settings,
            themeManager: dstThemeManager,
            backupsDirectory: backupsDir,
            localBooksRoot: dstBooksRoot,
            defaults: dstDefaults
        )
        #expect(summary.restoredBooksCount >= 1)
        #expect(summary.restoredThemesCount == 1)

        // 5. Verify AI character, codex, foreshadowing, and companion memory all survived intact
        let restoredChars = try dstCtx.fetch(FetchDescriptor<BookCharacterEntry>())
        #expect(restoredChars.count == 1)
        #expect(restoredChars.first?.name == "赵玖")
        #expect(restoredChars.first?.historyJSON == #"[{"chapterIndex":12,"note":"建康整军"}]"#)
        #expect(WorldbuildingCodexStore.shared.entries(for: book.id).contains(where: { $0.name == codexEntry.name }))
        #expect(ForeshadowingStore.shared.clues(for: book.id).contains(where: { $0.note == clue.note }))
        #expect(AICompanionMemoryStore.shared.memory(for: book.id).digests.contains(where: { $0.summary == "北伐前夜整军备战" }))

        // 6. Verify custom theme pack AND every wallpaper slot (including landscape, tab override, 9-slice) survived with real files
        let restoredPack = try #require(dstThemeManager.customPacks.first(where: { $0.id == pack.id }))
        let expectedPayloads: [(String?, Data)] = [
            (restoredPack.chrome.backgroundImageFilename, lightData),
            (restoredPack.chrome.darkBackgroundImageFilename, darkData),
            (restoredPack.chrome.landscapeBackgroundImageFilename, landscapeData),
            (restoredPack.chrome.tabWallpaperOverrides["bookshelf"]?.lightImageFilename, tabData),
            (restoredPack.chrome.settingsCard.nineSlice?.lightImageFilename, nineSliceData),
            (restoredPack.readerPaper.backgroundImageFilename, paperData)
        ]
        for (filename, expectedData) in expectedPayloads {
            let resolvedName = try #require(filename)
            let fileURL = try #require(dstAssetStore.fileURL(for: resolvedName))
            #expect((try? Data(contentsOf: fileURL)) == expectedData)
        }
    }
}
