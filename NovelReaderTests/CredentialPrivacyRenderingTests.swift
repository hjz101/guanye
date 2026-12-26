import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Real hosted production views; these snapshots do not replace manual Files/Face ID device checks.
@MainActor
final class CredentialPrivacyRenderingTests: XCTestCase {
    func testCredentialStatesRenderInBothStudyAppearances() async throws {
        for scheme in [ColorScheme.light, .dark] {
            let palette = AppSkinPalette.palette(colorScheme: scheme)
            let states: [CredentialState] = [.notFound, .pending, .saved,
                .failure(.init(status: -25308, operation: .read)), .failure(.init(status: -25293, operation: .write))]
            let content = VStack(alignment: .leading, spacing: 24) {
                StudyPageHeader(subtitle: "设置", title: "凭据状态", palette: palette)
                ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                    CredentialStatusView(state: state, palette: palette, retry: {})
                        .padding(16)
                        .studyCard(palette)
                }
                Spacer()
            }
            .padding(20)
            .studyCanvas(palette)
            .environment(\.colorScheme, scheme)
            let window = try makeWindow(content, scheme: scheme)
            await settle()
            try capture(window, name: "credential-states-\(scheme)")
            window.isHidden = true
        }
    }

    func testPrivacyWindowCoversNestedFullscreenAndRestoresPresentationInBothAppearances() async throws {
        for scheme in [ColorScheme.light, .dark] {
            let palette = AppSkinPalette.palette(colorScheme: scheme)
            let window = try makeWindow(Text("书架").studyCanvas(palette), scheme: scheme)
            defer { window.isHidden = true }
            let root = try XCTUnwrap(window.rootViewController)
            let sheet = UIHostingController(rootView: Text("已打开的阅读页面").studyCanvas(palette))
            sheet.modalPresentationStyle = .fullScreen
            await withCheckedContinuation { done in root.present(sheet, animated: false) { done.resume() } }
            let nested = UIHostingController(rootView: Text("嵌套的设置页面").studyCanvas(palette))
            nested.modalPresentationStyle = .fullScreen
            await withCheckedContinuation { done in sheet.present(nested, animated: false) { done.resume() } }
            let manager = AppLockManager(enabled: true, authentication: { true })
            let shield = StudyPrivacyShieldController()
            shield.attach(to: window)
            shield.update(locked: true, content: AnyView(StudyAppLockView(manager: manager, palette: palette).environment(\.colorScheme, scheme)))
            await settle()
            let shieldWindow = try XCTUnwrap(shield.shieldWindow)
            XCTAssertTrue(shieldWindow.isKeyWindow)
            XCTAssertGreaterThan(shieldWindow.windowLevel.rawValue, window.windowLevel.rawValue)
            XCTAssertTrue(window.accessibilityElementsHidden)
            XCTAssertTrue(sheet.presentedViewController === nested)
            shield.attach(to: nil)
            XCTAssertTrue(shield.shieldWindow === shieldWindow, "A full-screen presentation detaching its root cannot remove the shield")
            try capture(shieldWindow, name: "privacy-over-nested-fullscreen-\(scheme)")
            await manager.authenticate()
            shield.update(locked: manager.isLocked, content: AnyView(EmptyView()))
            XCTAssertNil(shield.shieldWindow)
            XCTAssertFalse(window.accessibilityElementsHidden)
            XCTAssertTrue(window.isKeyWindow)
            XCTAssertTrue(sheet.presentedViewController === nested)
            await withCheckedContinuation { done in root.dismiss(animated: false) { done.resume() } }
        }
    }

    private func makeWindow<V: View>(_ view: V, scheme: ColorScheme) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }

    private func capture(_ window: UIWindow, name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CredentialPrivacyAcceptance", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
        print("Credential/privacy acceptance: \(directory.path)")
    }
}
