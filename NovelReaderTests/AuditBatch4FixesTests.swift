import SwiftData
import SwiftUI
import XCTest
import UIKit
import ZIPFoundation
@testable import NovelReader

@MainActor
final class AuditBatch4FixesTests: XCTestCase {

    // MARK: - 1. Dark-mode icon slot resolution & async thumbnail pipeline

    func testIconOverrideResolvesDarkModeAndFallbacks() {
        let fullOverride = ThemeIconOverride(
            symbolName: "book",
            imageFilename: "icon_light.png",
            selectedImageFilename: "icon_light_sel.png",
            darkImageFilename: "icon_dark.png",
            darkSelectedImageFilename: "icon_dark_sel.png",
            useOriginalColors: true
        )

        XCTAssertEqual(fullOverride.resolvedImageFilename(isDark: false, isSelected: false), "icon_light.png")
        XCTAssertEqual(fullOverride.resolvedImageFilename(isDark: false, isSelected: true), "icon_light_sel.png")
        XCTAssertEqual(fullOverride.resolvedImageFilename(isDark: true, isSelected: false), "icon_dark.png")
        XCTAssertEqual(fullOverride.resolvedImageFilename(isDark: true, isSelected: true), "icon_dark_sel.png")

        // When dark variants are absent, dark mode falls back to light imageFilename / selectedImageFilename.
        let lightOnlyOverride = ThemeIconOverride(
            symbolName: "gearshape",
            imageFilename: "icon_settings_light.png",
            selectedImageFilename: nil,
            darkImageFilename: nil,
            darkSelectedImageFilename: nil,
            useOriginalColors: false
        )
        XCTAssertEqual(lightOnlyOverride.resolvedImageFilename(isDark: true, isSelected: false), "icon_settings_light.png")
        XCTAssertEqual(lightOnlyOverride.resolvedImageFilename(isDark: true, isSelected: true), "icon_settings_light.png")

        // When only darkImageFilename is provided (no darkSelectedImageFilename), dark+selected falls back to darkImageFilename.
        let darkNormalOnly = ThemeIconOverride(
            symbolName: "safari",
            imageFilename: "icon_discover_light.png",
            selectedImageFilename: "icon_discover_light_sel.png",
            darkImageFilename: "icon_discover_dark.png",
            darkSelectedImageFilename: nil,
            useOriginalColors: true
        )
        XCTAssertEqual(darkNormalOnly.resolvedImageFilename(isDark: true, isSelected: false), "icon_discover_dark.png")
        XCTAssertEqual(darkNormalOnly.resolvedImageFilename(isDark: true, isSelected: true), "icon_discover_dark.png")
    }

    func testAsyncThumbnailPipelineDecodesAndPopulatesMemoryCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch4ThumbTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ThemeAssetStore(directoryURL: tempDir)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 320))
        let sampleImage = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 320))
        }
        let pngData = try XCTUnwrap(sampleImage.pngData())
        let filename = try store.saveRawAssetData(pngData, preferredExtension: "png")

        // Simulate cold cache launch.
        store.clearMemoryCaches()
        XCTAssertNil(store.cachedThumbnail(named: filename, maxPixelSize: 180))

        // Decode via async pipeline and verify memory cache is populated.
        let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
            named: filename,
            maxPixelSize: 180,
            from: store
        )
        XCTAssertNotNil(decoded)
        XCTAssertNotNil(store.cachedThumbnail(named: filename, maxPixelSize: 180))
    }

    // MARK: - 2. LocalArchiveSafety.sandboxedURL with canonicalRootPath

    func testSandboxedURLWithCanonicalRootPathAllowsValidAndBlocksEscapes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditBatch4Sandbox-\(UUID().uuidString)", isDirectory: true)
        let oebps = root.appendingPathComponent("OEBPS", isDirectory: true)
        try FileManager.default.createDirectory(at: oebps, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let canonicalRoot = LocalArchiveSafety.canonicalPath(for: root)

        // Valid relative path inside OEBPS
        let validChapter = try LocalArchiveSafety.sandboxedURL(
            "Text/ch01.xhtml",
            relativeTo: oebps,
            root: root,
            canonicalRootPath: canonicalRoot
        )
        XCTAssertTrue(validChapter.path.hasPrefix(canonicalRoot + "/"))
        XCTAssertTrue(validChapter.path.hasSuffix("/OEBPS/Text/ch01.xhtml"))

        // Valid sibling traversal that remains inside root
        let siblingValid = try LocalArchiveSafety.sandboxedURL(
            "../META-INF/container.xml",
            relativeTo: oebps,
            root: root,
            canonicalRootPath: canonicalRoot
        )
        XCTAssertTrue(siblingValid.path.hasPrefix(canonicalRoot + "/"))
        XCTAssertTrue(siblingValid.path.hasSuffix("/META-INF/container.xml"))

        // Escape outside root via ..
        XCTAssertThrowsError(
            try LocalArchiveSafety.sandboxedURL(
                "../../etc/passwd",
                relativeTo: oebps,
                root: root,
                canonicalRootPath: canonicalRoot
            )
        )

        // Absolute path rejected
        XCTAssertThrowsError(
            try LocalArchiveSafety.sandboxedURL(
                "/etc/passwd",
                relativeTo: oebps,
                root: root,
                canonicalRootPath: canonicalRoot
            )
        )

        // Backslash rejected
        XCTAssertThrowsError(
            try LocalArchiveSafety.sandboxedURL(
                "..\\secret.txt",
                relativeTo: oebps,
                root: root,
                percentEncoded: false,
                canonicalRootPath: canonicalRoot
            )
        )

        // Remote scheme/host rejected when percentEncoded is true
        var remoteComponents = URLComponents()
        remoteComponents.scheme = "https"
        remoteComponents.host = "localhost"
        remoteComponents.path = "/evil.xhtml"
        let remoteRef = try XCTUnwrap(remoteComponents.string)
        XCTAssertThrowsError(
            try LocalArchiveSafety.sandboxedURL(
                remoteRef,
                relativeTo: oebps,
                root: root,
                percentEncoded: true,
                canonicalRootPath: canonicalRoot
            )
        )
    }

    // MARK: - 3. ObsidianNotesExportService ZIPFoundation archive

    func testObsidianVaultZipArchiveExtractsValidMarkdownFiles() throws {
        let bookA = ObsidianBookExportPayload(
            bookID: UUID(),
            title: "雪中悍刀行",
            author: "烽火戏诸侯",
            statusLabel: "在读",
            progressPercent: 42,
            shelfGroup: "武侠",
            notes: [
                .init(
                    chapterTitle: "第一章 小二上酒",
                    excerpt: "江湖是一张珠帘。",
                    content: "开篇定调极佳。",
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
            ],
            clues: [],
            vocabEntries: [],
            characters: [
                .init(name: "徐凤年", aliases: "北凉世子", summary: "游历江湖的北凉世子。")
            ]
        )

        let bookB = ObsidianBookExportPayload(
            bookID: UUID(),
            title: "诡秘之主",
            author: "爱潜水的乌贼",
            statusLabel: "已读完",
            progressPercent: 100,
            shelfGroup: "奇幻",
            notes: [
                .init(
                    chapterTitle: "第一章 绯红",
                    excerpt: "痛！好痛！",
                    content: "克莱恩穿越开端。",
                    createdAt: Date(timeIntervalSince1970: 1_700_003_600)
                )
            ],
            clues: [],
            vocabEntries: [],
            characters: []
        )

        let zipURL = try ObsidianNotesExportService.writeVaultZipArchive(
            payloads: [bookA, bookB],
            options: ObsidianExportOptions()
        )
        defer { try? FileManager.default.removeItem(at: zipURL) }

        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))

        let archive = try Archive(url: zipURL, accessMode: .read)
        var extractedContents: [String: String] = [:]
        for entry in archive {
            var data = Data()
            _ = try archive.extract(entry) { chunk in
                data.append(chunk)
            }
            extractedContents[entry.path] = String(data: data, encoding: .utf8)
        }

        XCTAssertEqual(extractedContents.count, 2)

        let mdA = try XCTUnwrap(extractedContents["GuanyeNotes/雪中悍刀行.md"])
        XCTAssertTrue(mdA.contains("# 《雪中悍刀行》读书笔记"))
        XCTAssertTrue(mdA.contains("江湖是一张珠帘。"))
        XCTAssertTrue(mdA.contains("徐凤年"))

        let mdB = try XCTUnwrap(extractedContents["GuanyeNotes/诡秘之主.md"])
        XCTAssertTrue(mdB.contains("# 《诡秘之主》读书笔记"))
        XCTAssertTrue(mdB.contains("克莱恩穿越开端。"))
    }

    // MARK: - 5. Shared theme controls & AnyView removal stack-safety render check

    func testSharedThemeControlRangesAndCoreViewsRenderWithoutStackOverflow() throws {
        XCTAssertEqual(ThemeCardGeometryControls.cornerRadiusRange, 8...30)
        XCTAssertEqual(ThemeCardGeometryControls.opacityRange, 0.0...1.0)
        XCTAssertEqual(ThemeBackdropBlurAndOverlaySection.blurRange, 0...32)
        XCTAssertEqual(ThemeBackdropBlurAndOverlaySection.overlayRange, 0...0.95)

        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self,
            PendingTXTRecovery.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let readerSettings = ReaderSettingsStore()
        let apiConfig = CustomAPIConfigStore()
        let ttsPlayer = TTSPlayer()

        let settingsHost = UIHostingController(
            rootView: SettingsView()
                .modelContainer(container)
                .environment(ThemeManager.shared)
                .environment(readerSettings)
                .environment(apiConfig)
                .environment(ttsPlayer)
        )
        settingsHost.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        settingsHost.view.layoutIfNeeded()
        XCTAssertGreaterThan(settingsHost.view.bounds.height, 0)

        let subpageHosts: [UIViewController] = [
            UIHostingController(rootView: ThemePageBackgroundView().environment(ThemeManager.shared)),
            UIHostingController(rootView: ThemeCardAppearanceView().environment(ThemeManager.shared)),
            UIHostingController(
                rootView: ThemeBookshelfAndCoverView()
                    .environment(ThemeManager.shared)
                    .environment(readerSettings)
            )
        ]
        for host in subpageHosts {
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.height, 0)
        }
    }

    // MARK: - 6. ExternalURLRelay dedupe & folder import (book source + theme)

    func testExternalURLRelayDeduplicatesDualDeliveryAndFolderImportCommitsSourceAndTheme() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("folder-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Relay deduplication (UISceneDelegate + WindowGroup.onOpenURL dual delivery)
        let relay = ExternalURLRelay()
        let sampleFile = tempDir.appendingPathComponent("source.json")
        let sourceJSON = """
        [{"bookSourceName":"文件夹测试源","bookSourceUrl":"https://folder-test.example.com","bookSourceType":0,"enabled":true}]
        """
        try Data(sourceJSON.utf8).write(to: sampleFile)

        let themeFile = tempDir.appendingPathComponent("custom-theme.json")
        let themePack = ThemePack(id: "folder.theme.\(UUID().uuidString)", name: "文件夹测试主题", baseSkin: .pureGlass)
        try JSONEncoder().encode(themePack).write(to: themeFile)

        final class CountBox: @unchecked Sendable { var value = 0 }
        let notificationCount = CountBox()
        let token = NotificationCenter.default.addObserver(
            forName: ExternalURLRelay.didEnqueueNotification,
            object: nil,
            queue: .main
        ) { _ in
            notificationCount.value += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        relay.enqueue(sampleFile)
        relay.enqueue(sampleFile) // duplicate within 1.5s window must be ignored
        let drained = relay.drainEntries()
        XCTAssertEqual(drained.count, 1)
        XCTAssertEqual(drained.first?.url, sampleFile)
        XCTAssertNotNil(drained.first?.access)
        XCTAssertEqual(notificationCount.value, 1)

        // 2. Prepare & commit entire folder containing both a book source JSON and a theme JSON
        let prepared = try await AppFileImport.prepareExternal(tempDir)
        XCTAssertEqual(prepared.resolvedExtension, "folder")
        XCTAssertEqual(prepared.zipExtractedAuxiliaryFiles.count, 2)

        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, PendingTXTRecovery.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)]
        )
        let suite = "AuditBatch4FixesTests.folderImport.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let themeDir = fm.temporaryDirectory.appendingPathComponent("theme-folder-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: themeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: themeDir) }
        let themeManager = ThemeManager(defaults: defaults, storageDirectory: themeDir, assetStore: ThemeAssetStore(directoryURL: themeDir))
        let readerSettings = ReaderSettingsStore()

        let outcome = try AppFileImport.commitPreparedExternal(
            prepared,
            originalURL: tempDir,
            themeManager: themeManager,
            settings: readerSettings,
            modelContext: container.mainContext
        )
        XCTAssertTrue(outcome.message.contains("文件夹"))
        let savedSources = try container.mainContext.fetch(FetchDescriptor<BookSourceRecord>())
        XCTAssertEqual(savedSources.map(\.name), ["文件夹测试源"])
        XCTAssertTrue(themeManager.customPacks.contains(where: { $0.name == "文件夹测试主题" }))
    }

    func testCopyToInboxInfoPlistAndSymlinkCanonicalDedupe() throws {
        // 1. Copy-to-Inbox must be enabled (LSSupportsOpeningDocumentsInPlace = false) so iOS Files Share
        // always writes an importable copy to Documents/Inbox even when openURLContexts is skipped.
        let bundle = Bundle(for: AppLockManager.self)
        let opensInPlace = bundle.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool
        XCTAssertEqual(opensInPlace, false)

        let docTypes = bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let allUTIs = Set(docTypes.flatMap { ($0["LSItemContentTypes"] as? [String]) ?? [] })
        XCTAssertTrue(allUTIs.contains("public.json"))
        XCTAssertTrue(allUTIs.contains("public.folder"))

        // 2. ExternalURLRelay must deduplicate symlink aliases (/var vs /private/var)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("symlink-dedupe-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let targetFile = dir.appendingPathComponent("book.json")
        try Data("[]".utf8).write(to: targetFile)
        let aliasFile = dir.appendingPathComponent("book_link.json")
        try fm.createSymbolicLink(at: aliasFile, withDestinationURL: targetFile)

        let relay = ExternalURLRelay()
        relay.enqueue(targetFile)
        relay.enqueue(aliasFile)
        XCTAssertEqual(relay.drainEntries().count, 1)
    }
}
