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
                for section in [ThemeEditorView.EditorSection.chrome, .paper, .comments] {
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
        }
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

    private func hostView<V: View>(_ view: V, fixture: Fixture, scheme: ColorScheme) throws -> (UIWindow, UIViewController) {
        let root = view.environment(fixture.manager).environment(fixture.settings).environment(\.colorScheme, scheme)
        let host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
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
