import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class ThemeRecoveryTests: XCTestCase {
    func testRecoversValidPacksWithoutChangingOriginalOrDiscardingBindingsAndAssets() throws {
        let fixture = try makeFixture()
        let raw = try fixture.writeMixedPacks()
        let manager = fixture.manager()
        XCTAssertEqual(manager.customPacks.map(\.id), [fixture.good.id])
        XCTAssertEqual(try Data(contentsOf: fixture.file), raw)
        XCTAssertEqual(manager.bookThemeBindings["book"], "unreadable")
        _ = manager.pruneUnreferencedAssets()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.asset.path))
    }

    func testFirstEditPreservesRawRecoveryCopyAndFutureLaunchDoesNotPruneUnrecoveredAssets() throws {
        let fixture = try makeFixture()
        let raw = try fixture.writeMixedPacks()
        let manager = fixture.manager()
        var updated = fixture.good
        updated.name = "recovered edit"
        manager.updatePack(updated)
        let files = try FileManager.default.subpathsOfDirectory(atPath: fixture.root.path)
        let rawCopies = files.filter { $0 != "packs.json" }.compactMap { try? Data(contentsOf: fixture.root.appendingPathComponent($0)) }
        XCTAssertTrue(rawCopies.contains(raw), "The exact original must survive before replacing a recovered subset")
        let reloaded = fixture.manager()
        XCTAssertEqual(reloaded.customPacks.first?.name, "recovered edit")
        _ = reloaded.pruneUnreferencedAssets()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.asset.path))
        XCTAssertEqual(reloaded.bookThemeBindings["book"], "unreadable")
    }

    func testFailedRecoveryBackupBlocksOverwriteAndInMemoryCommit() throws {
        let fixture = try makeFixture()
        let raw = try fixture.writeMixedPacks()
        // A file prevents creation of the recovery directory, even on privileged test hosts.
        try Data("blocked".utf8).write(to: fixture.root.appendingPathComponent("Recovery"))
        let manager = fixture.manager()
        var updated = fixture.good
        updated.name = "must not commit"
        manager.updatePack(updated)
        XCTAssertEqual(try Data(contentsOf: fixture.file), raw)
        XCTAssertEqual(manager.customPacks.first?.name, fixture.good.name)
    }

    func testCompletelyMalformedFileIsNeverSilentlyLost() throws {
        let fixture = try makeFixture()
        let raw = Data("[{ broken original".utf8)
        try raw.write(to: fixture.file)
        let manager = fixture.manager()
        manager.updatePack(fixture.good)
        let files = try FileManager.default.subpathsOfDirectory(atPath: fixture.root.path)
        XCTAssertTrue(files.filter { $0 != "packs.json" }.contains { (try? Data(contentsOf: fixture.root.appendingPathComponent($0))) == raw })
    }

    private func makeFixture() throws -> RecoveryFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let assets = root.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let asset = assets.appendingPathComponent("unreadable-pack.jpg")
        try Data([1, 2, 3]).write(to: asset)
        let suite = "test.theme.recovery." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(["book": "unreadable"], forKey: "theme.bookThemeBindings")
        let good = ThemePack(id: "readable", name: "valid pack")
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        return RecoveryFixture(root: root, asset: asset, defaults: defaults, good: good)
    }
}

@MainActor
private struct RecoveryFixture {
    let root: URL
    let asset: URL
    let defaults: UserDefaults
    let good: ThemePack
    var file: URL { root.appendingPathComponent("packs.json") }
    func manager() -> ThemeManager {
        ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: asset.deletingLastPathComponent()))
    }
    func writeMixedPacks() throws -> Data {
        let goodJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(good))
        let raw = try JSONSerialization.data(withJSONObject: [goodJSON, ["id": "unreadable", "name": ["wrong-type"], "chrome": ["backgroundImageFilename": asset.lastPathComponent]]], options: [.sortedKeys])
        try raw.write(to: file)
        return raw
    }
}
