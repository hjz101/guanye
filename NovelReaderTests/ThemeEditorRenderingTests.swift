import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Hosted production views: these snapshots cover rendering, not manual gestures or device events.
@MainActor
final class ThemeEditorRenderingTests: XCTestCase {
    func testEditorControlsAndStudioRenderInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for scheme in [ColorScheme.light, .dark] {
            for preview in [ColorScheme.light, .dark] {
                for section in ThemeEditorView.EditorSection.allCases {
                    let session = ThemeEditingSession(pack: fixture.pack)
                    let editor = ThemeEditorView(
                        pack: fixture.pack, session: session, initialSection: section,
                        previewAppearance: preview
                    )
                    let (window, host) = try hostView(NavigationStack { editor }, fixture: fixture, scheme: scheme)
                    await settle()
                    if section != .chrome {
                        let scrolls = descendants(of: host.view).compactMap { $0 as? UIScrollView }
                        let controls = try XCTUnwrap(scrolls.max(by: { $0.contentSize.height < $1.contentSize.height }))
                        controls.setContentOffset(CGPoint(x: 0, y: max(0, controls.contentSize.height - controls.bounds.height)), animated: false)
                        await settle()
                    }
                    try capture(window, name: "editor-\(scheme)-preview-\(preview)-\(section)")
                    XCTAssertFalse(session.isClosed)
                    window.isHidden = true
                }
            }
            let (window, _) = try hostView(NavigationStack { ThemeStudioView() }, fixture: fixture, scheme: scheme)
            await settle()
            try capture(window, name: "studio-\(scheme)")
            window.isHidden = true

            let (libWindow, _) = try hostView(NavigationStack { ThemeAssetLibraryView() }, fixture: fixture, scheme: scheme)
            await settle()
            try capture(libWindow, name: "asset-library-\(scheme)")
            libWindow.isHidden = true
        }
    }

    func testSharedAssetLibraryProtectsLibraryFilesAndTypographyIndependentMarginsPersist() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.manager.assetStore

        let img = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { ctx in
            UIColor.systemCyan.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let pngData = try XCTUnwrap(img.pngData())
        let wp = try store.importLibraryWallpaper(from: pngData, name: "海蓝测试")
        let icon = try store.importLibraryIcon(from: pngData, name: "测试图标")
        let svg = try store.saveLibrarySVG(
            name: "测试圆章",
            rawSVG: "<svg viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"10\" fill=\"var(--accent)\"/></svg>"
        )

        XCTAssertEqual(store.libraryAssets(kind: .wallpaper, includeBuiltInSVG: false).map(\.id), [wp.id])
        XCTAssertEqual(store.libraryAssets(kind: .icon, includeBuiltInSVG: false).map(\.id), [icon.id])
        XCTAssertTrue(store.libraryAssets(kind: .svg, includeBuiltInSVG: true).contains(where: { $0.id == svg.id }))
        XCTAssertTrue(svg.cssSnippet(for: .commentBubble).contains("data:image/svg+xml"))

        // Pruning unreferenced orphans MUST NOT delete files protected by the shared asset library manifest.
        let orphanFile = try store.saveImage(from: pngData)
        let removed = store.pruneUnreferencedAssets(keeping: [])
        XCTAssertEqual(removed, 1)
        XCTAssertNil(store.fileURL(for: orphanFile))
        XCTAssertNotNil(store.fileURL(for: wp.filename))
        XCTAssertNotNil(store.fileURL(for: icon.filename))

        // Deleting a library asset keeps its file on disk if a theme pack still references it.
        var pack = fixture.pack
        pack.readerPaper.backgroundImageFilename = wp.filename
        XCTAssertTrue(fixture.manager.updatePack(pack, pruneOrphans: false))
        try store.deleteLibraryAsset(id: wp.id, referencedByPacks: fixture.manager.allReferencedAssetFilenames)
        XCTAssertNotNil(store.fileURL(for: wp.filename))
        try store.deleteLibraryAsset(id: icon.id, referencedByPacks: fixture.manager.allReferencedAssetFilenames)
        XCTAssertNil(store.fileURL(for: icon.filename))

        // Independent 4-way margins & letter spacing round-trip through ThemeTypographyPreset & ReaderSettingsStore.
        let preset = ThemeTypographyPreset(
            fontFamily: .songti,
            fontSize: 21,
            lineSpacing: 14,
            paragraphSpacing: 18,
            horizontalMargin: 24,
            leftMargin: 16,
            rightMargin: 32,
            firstLineIndentEnabled: false,
            letterSpacing: 1.5,
            verticalMarginTop: 20,
            verticalMarginBottom: 26,
            textAlignment: .leading
        )
        let encoded = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(ThemeTypographyPreset.self, from: encoded)
        XCTAssertEqual(decoded.resolvedLeftMargin, 16)
        XCTAssertEqual(decoded.resolvedRightMargin, 32)
        XCTAssertEqual(decoded.verticalMarginTop, 20)
        XCTAssertEqual(decoded.verticalMarginBottom, 26)
        XCTAssertEqual(decoded.letterSpacing, 1.5)

        fixture.settings.applyTypographyPreset(decoded)
        XCTAssertEqual(fixture.settings.fontSize, 21)
        XCTAssertEqual(fixture.settings.lineSpacing, 14)
        XCTAssertEqual(fixture.settings.paragraphSpacing, 18)
        XCTAssertEqual(fixture.settings.letterSpacing, 1.5)
        XCTAssertEqual(fixture.settings.topMargin, 20)
        XCTAssertEqual(fixture.settings.bottomMargin, 26)
        XCTAssertEqual(fixture.settings.leftMargin, 16)
        XCTAssertEqual(fixture.settings.rightMargin, 32)
    }

    func testFullscreenPreviewAndItsDismissalDoNotCommitTheEditorDraft() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let original = try Data(contentsOf: fixture.root.appendingPathComponent("packs.json"))
        let session = ThemeEditingSession(pack: fixture.pack)
        session.draft.name = "local unsaved preview"
        let editor = ThemeEditorView(pack: fixture.pack, session: session, showFullscreenPreview: true)
        let (window, host) = try hostView(NavigationStack { editor }, fixture: fixture, scheme: .light)
        defer { window.isHidden = true }
        await settle()
        let presented = try XCTUnwrap(host.presentedViewController, "The real fullscreen preview must be presented")
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(try Data(contentsOf: fixture.root.appendingPathComponent("packs.json")), original)
        try capture(window, name: "fullscreen-preview")
        await withCheckedContinuation { continuation in
            presented.dismiss(animated: false) { continuation.resume() }
        }
        await settle()
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(session.draft.name, "local unsaved preview")
        XCTAssertEqual(try Data(contentsOf: fixture.root.appendingPathComponent("packs.json")), original)
    }

    func testStudioNavigationExitPreservesFailedDraftAndImportedAssetThenRetries() async throws {
        try await assertFailedParentExitCanRetry(isReaderSheet: false)
    }

    func testReaderSheetDismissalPreservesFailedDraftAndImportedAssetThenRetries() async throws {
        try await assertFailedParentExitCanRetry(isReaderSheet: true)
    }

    func testStudioEditorOpensWithCustomWallpaperAndIconsInNestedStack() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let bgData = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 600, height: 1200)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 1200))
        }.jpegData(compressionQuality: 0.8))
        let iconData = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }.pngData())
        let bgFile = try fixture.manager.assetStore.saveImage(from: bgData)
        let iconFile = try fixture.manager.assetStore.saveIconImage(from: iconData)

        var custom = fixture.pack
        custom.name = "小鲤鱼历险记 · 龙门之旅"
        custom.chrome.backgroundImageFilename = bgFile
        custom.chrome.backgroundOverlayOpacity = 0.0
        custom.chrome.backgroundBlur = 0.0
        custom.chrome.glassStyle = .regular
        custom.readerPaper.backgroundImageFilename = bgFile
        custom.readerPaper.backgroundOverlayOpacity = 0.0
        custom.commentBubbleCSS = ReaderCSSTemplates.commentBubbleTemplates.first?.css
        for slot in [ThemeIconSlot.tabBookshelf, .tabDiscover, .tabSettings, .tabSearch, .bookshelfStats, .bookshelfImport] {
            custom.iconOverrides[slot.rawValue] = ThemeIconOverride(imageFilename: iconFile, useOriginalColors: true)
        }
        XCTAssertTrue(fixture.manager.updatePack(custom, pruneOrphans: false))
        fixture.manager.selectPack(custom.id)

        for scheme in [ColorScheme.light, .dark] {
            let presentation = ThemeEditorPresentation()
            let (window, _) = try hostView(
                NavigationStack {
                    ThemeStudioView(editorPresentation: presentation)
                },
                fixture: fixture,
                scheme: scheme
            )
            defer { window.isHidden = true }
            await settle()
            presentation.open(custom)
            await settle()
            XCTAssertNotNil(presentation.session)
            XCTAssertEqual(presentation.pack?.id, custom.id)
        }
    }

    private func assertFailedParentExitCanRetry(isReaderSheet: Bool) async throws {
        for scheme in [ColorScheme.light, .dark] {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            fixture.settings.appSkin = .midnightPrism
            let presentation = ThemeEditorPresentation()
            let view = Group {
                if isReaderSheet {
                    ReaderSettingsSheet(onTypographyChanged: {}, themeEditorPresentation: presentation)
                } else {
                    NavigationStack { ThemeStudioView(editorPresentation: presentation) }
                }
            }
            let (window, host) = try hostView(view, fixture: fixture, scheme: scheme)
            defer { window.isHidden = true }
            await settle()
            presentation.open(fixture.pack)
            await settle()
            if isReaderSheet { XCTAssertNotNil(host.presentedViewController, "The production editor sheet must be presented") }
            let session = try XCTUnwrap(presentation.session)
            session.draft.name = "保留草稿与新壁纸"
            session.draft.baseSkin = .mistCeladon
            let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
                UIColor.brown.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
            let bytes = try XCTUnwrap(image.pngData())
            await session.importPhoto(target: .readerLight, assetStore: fixture.manager.assetStore) { bytes }.value
            let filename = try XCTUnwrap(session.draft.readerPaper.backgroundImageFilename)
            let file = fixture.root.appendingPathComponent("packs.json")
            let saved = fixture.root.appendingPathComponent("before-failure.json")
            let original = try Data(contentsOf: file)
            try FileManager.default.moveItem(at: file, to: saved)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)

            // The bound navigation destination/sheet is dismissed; only the actual
            // parent's onChange/onDismiss callback can attempt and recover this save.
            presentation.pack = nil
            await settle()
            await settle()
            XCTAssertNotNil(fixture.manager.storageError, "The production parent exit callback must attempt persistence")
            XCTAssertTrue(presentation.session === session, "The same editable session must survive the parent exit")
            XCTAssertFalse(session.isClosed)
            XCTAssertEqual(presentation.pack?.id, fixture.pack.id, "A failed exit must restore editor presentation")
            if isReaderSheet {
                XCTAssertNotNil(host.presentedViewController, "The same production sheet must be restored")
                XCTAssertFalse(host.presentedViewController is UIAlertController, "A parent alert must not block editor recovery")
            }
            XCTAssertEqual(session.draft.name, "保留草稿与新壁纸")
            XCTAssertNotNil(fixture.manager.assetStore.fileURL(for: filename))
            XCTAssertEqual(fixture.manager.customPacks.first?.name, fixture.pack.name)
            XCTAssertEqual(fixture.settings.appSkin, .midnightPrism)
            XCTAssertEqual(try Data(contentsOf: saved), original)
            try capture(window, name: "failed-exit-\(isReaderSheet ? "reader" : "studio")-\(scheme)")

            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: saved, to: file)
            presentation.pack = nil
            await settle()
            await settle()
            XCTAssertTrue(session.isClosed)
            XCTAssertNil(presentation.session)
            XCTAssertNil(presentation.pack)
            XCTAssertEqual(fixture.manager.customPacks.first?.name, "保留草稿与新壁纸")
            XCTAssertEqual(fixture.manager.customPacks.first?.readerPaper.backgroundImageFilename, filename)
            XCTAssertEqual(fixture.settings.appSkin, .mistCeladon)
            XCTAssertNotNil(fixture.manager.assetStore.fileURL(for: filename))
            XCTAssertNil(fixture.manager.storageError)
            try capture(window, name: "retried-exit-\(isReaderSheet ? "reader" : "studio")-\(scheme)")
            let committed = try Data(contentsOf: file)
            _ = presentation.finish(using: fixture.manager)
            XCTAssertEqual(try Data(contentsOf: file), committed, "A completed parent exit is idempotent")
        }
    }

    private func hostView<V: View>(_ view: V, fixture: Fixture, scheme: ColorScheme) throws -> (UIWindow, UIViewController) {
        let root = view.environment(fixture.manager).environment(fixture.settings).environment(\.colorScheme, scheme)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func capture(_ window: UIWindow, name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeEditorAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
        print("Theme editor acceptance: \(directory.path)")
    }

    @MainActor
    private final class Fixture {
        let root: URL
        let suite: String
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let pack: ThemePack
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            suite = "test.theme.rendering." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets")))
            settings = ReaderSettingsStore(defaults: defaults)
            settings.followThemePaperColors = false
            pack = ThemePack(name: "编辑器验收 · 长安夜雨")
            XCTAssertTrue(manager.updatePack(pack, pruneOrphans: false))
            manager.activePackID = pack.id
        }
        func cleanup() {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
