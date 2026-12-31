import Foundation
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class ThemeLiveBridgeTests: XCTestCase {

    private func makeIsolatedThemeManager() throws -> (ThemeManager, URL, String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeLiveBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "ThemeLiveBridgeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let manager = ThemeManager(defaults: defaults, storageDirectory: dir)
        return (manager, dir, suite)
    }

    func testBridgePingPatchAutoForkAssetUploadAppearanceAndSave() throws {
        let (manager, dir, suite) = try makeIsolatedThemeManager()
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        let coordinator = ThemeLiveBridgeCoordinator.shared

        // 1. Ping
        let pingResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(method: "GET", path: "/api/ping", queryItems: [:], body: Data()),
            themeManager: manager
        )
        XCTAssertEqual(pingResp.statusLine, "200 OK")
        let pingJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: pingResp.body) as? [String: Any])
        XCTAssertEqual(pingJSON["ok"] as? Bool, true)
        XCTAssertEqual(pingJSON["app"] as? String, "观页")

        // 2. Patch built-in pack -> auto-forks custom pack and applies deep-merged fields live
        let patchPayload: [String: Any] = [
            "name": "霜降松烟",
            "patch": [
                "chrome": [
                    "accentHex": "#9B3A2F",
                    "darkAccentHex": "#D97A6B"
                ]
            ]
        ]
        let patchResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/apply",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: patchPayload)
            ),
            themeManager: manager
        )
        XCTAssertEqual(patchResp.statusLine, "200 OK")
        XCTAssertFalse(manager.activePack.isBuiltIn)
        XCTAssertEqual(manager.activePack.name, "霜降松烟")
        XCTAssertEqual(manager.activePack.chrome.accentHex, "#9B3A2F")
        XCTAssertEqual(manager.activePack.chrome.darkAccentHex, "#D97A6B")

        // 3. Upload valid PNG asset to chrome_bg -> downsamples/saves as .jpg and serves back via GET /api/theme/asset
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let pngData = renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let uploadPayload: [String: Any] = [
            "slot": "chrome_bg",
            "filename": "bg.png",
            "dataBase64": pngData.base64EncodedString()
        ]
        let uploadResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/asset",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: uploadPayload)
            ),
            themeManager: manager
        )
        XCTAssertEqual(uploadResp.statusLine, "200 OK")
        let uploadJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: uploadResp.body) as? [String: Any])
        let savedName = try XCTUnwrap(uploadJSON["filename"] as? String)
        XCTAssertTrue(savedName.hasSuffix(".jpg"))
        XCTAssertEqual(manager.activePack.chrome.backgroundImageFilename, savedName)

        let fetchAssetResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(method: "GET", path: "/api/theme/asset", queryItems: ["name": savedName], body: Data()),
            themeManager: manager
        )
        XCTAssertEqual(fetchAssetResp.statusLine, "200 OK")
        XCTAssertEqual(fetchAssetResp.contentType, "image/jpeg")
        XCTAssertNotNil(UIImage(data: fetchAssetResp.body))

        // 3B. Icon slot upload preserves PNG transparency via saveIconImage
        let iconResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/asset",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: [
                    "slot": "icon:tab.bookshelf",
                    "dataBase64": pngData.base64EncodedString()
                ])
            ),
            themeManager: manager
        )
        XCTAssertEqual(iconResp.statusLine, "200 OK")
        let iconJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: iconResp.body) as? [String: Any])
        let savedIconName = try XCTUnwrap(iconJSON["filename"] as? String)
        XCTAssertTrue(savedIconName.hasSuffix(".png"))
        XCTAssertEqual(manager.activePack.iconOverrides[ThemeIconSlot.tabBookshelf.rawValue]?.imageFilename, savedIconName)

        // 4. Reject invalid image payload
        let badAssetResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/asset",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: ["slot": "chrome_bg", "dataBase64": Data("not-an-image".utf8).base64EncodedString()])
            ),
            themeManager: manager
        )
        XCTAssertEqual(badAssetResp.statusLine, "400 Bad Request")

        // 5. Appearance switch + Save (verifying author does NOT clobber an existing non-empty tagline)
        let darkResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/appearance",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: ["mode": "dark"])
            ),
            themeManager: manager
        )
        XCTAssertEqual(darkResp.statusLine, "200 OK")
        XCTAssertEqual(manager.appearanceMode, .dark)

        let saveResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/save",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: ["name": "霜降松烟 · 定稿", "tagline": "AI 主题工坊出品"])
            ),
            themeManager: manager
        )
        XCTAssertEqual(saveResp.statusLine, "200 OK")
        XCTAssertEqual(manager.activePack.name, "霜降松烟 · 定稿")
        XCTAssertEqual(manager.activePack.tagline, "AI 主题工坊出品")

        let exportWithAuthorOnlyResp = coordinator.handle(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/save",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: ["author": "观页设计师"])
            ),
            themeManager: manager
        )
        XCTAssertEqual(exportWithAuthorOnlyResp.statusLine, "200 OK")
        XCTAssertEqual(
            manager.activePack.tagline,
            "AI 主题工坊出品",
            "Passing author without tagline must not overwrite an existing non-empty tagline"
        )
    }

    func testHandleAsyncOffMainAssetUpload() async throws {
        let (manager, dir, suite) = try makeIsolatedThemeManager()
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12))
        let pngData = renderer.pngData { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let resp = await ThemeLiveBridgeCoordinator.shared.handleAsync(
            ThemeLiveBridgeServer.Request(
                method: "POST",
                path: "/api/theme/asset",
                queryItems: [:],
                body: try JSONSerialization.data(withJSONObject: [
                    "slot": "chrome_landscape_bg",
                    "dataBase64": pngData.base64EncodedString()
                ])
            ),
            themeManager: manager
        )
        XCTAssertEqual(resp.statusLine, "200 OK")
        XCTAssertNotNil(manager.activePack.chrome.landscapeBackgroundImageFilename)
    }
}
