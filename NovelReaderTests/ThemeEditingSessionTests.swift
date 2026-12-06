import Foundation
import XCTest
import UIKit
@testable import NovelReader

@MainActor
final class ThemeEditingSessionTests: XCTestCase {
    func testDraftChangesAndRestoreDoNotPersistAndFinishCommitsOnce() throws {
        let (manager, root, pack) = try fixture()
        let file = root.appendingPathComponent("packs.json")
        let original = try Data(contentsOf: file)
        let session = ThemeEditingSession(pack: pack)
        for index in 0..<40 { session.draft.chrome.cardCornerRadius = Double(index) }
        XCTAssertEqual(try Data(contentsOf: file), original)
        session.restore(using: manager)
        XCTAssertEqual(session.draft, pack)
        XCTAssertEqual(try Data(contentsOf: file), original)
        session.draft.name = "committed name"
        XCTAssertTrue(session.finish(using: manager))
        XCTAssertEqual(manager.customPacks.first?.name, "committed name")
        let saved = try Data(contentsOf: file)
        session.draft.name = "late change after close"
        XCTAssertTrue(session.finish(using: manager))
        XCTAssertEqual(try Data(contentsOf: file), saved)
    }

    func testRestoringOrClosingInvalidatesAnImportThatIgnoresCancellation() async throws {
        for close in [false, true] {
            let (manager, _, pack) = try fixture()
            let session = ThemeEditingSession(pack: pack)
            let gate = PhotoImportGate()
            let work = session.importPhoto(target: .global, assetStore: manager.assetStore) { try await gate.load() }
            await fulfillment(of: [gate.started], timeout: 2)
            if close { XCTAssertTrue(session.finish(using: manager)) }
            else { session.restore(using: manager) }
            gate.complete(try png())
            await work.value
            XCTAssertNil(session.draft.chrome.backgroundImageFilename)
            XCTAssertEqual(manager.assetStore.totalStorageBytes(), 0)
            XCTAssertNil(session.importError)
        }
    }

    func testNewerPhotoWinsAndSupersededCreatedAssetIsRemovedOnFinish() async throws {
        let (manager, _, pack) = try fixture()
        let session = ThemeEditingSession(pack: pack)
        let gate = PhotoImportGate()
        let old = session.importPhoto(target: .readerLight, assetStore: manager.assetStore) { try await gate.load() }
        await fulfillment(of: [gate.started], timeout: 2)
        let bytes = try png()
        let current = session.importPhoto(target: .readerLight, assetStore: manager.assetStore) { bytes }
        await current.value
        let first = try XCTUnwrap(session.draft.readerPaper.backgroundImageFilename)
        gate.complete(bytes)
        await old.value
        XCTAssertEqual(session.draft.readerPaper.backgroundImageFilename, first)
        let next = session.importPhoto(target: .readerLight, assetStore: manager.assetStore) { bytes }
        await next.value
        let final = try XCTUnwrap(session.draft.readerPaper.backgroundImageFilename)
        XCTAssertNotEqual(first, final)
        XCTAssertTrue(session.finish(using: manager))
        XCTAssertNil(manager.assetStore.fileURL(for: first))
        XCTAssertNotNil(manager.assetStore.fileURL(for: final))
    }

    func testClearAndRestoreRemoveOnlyThisSessionsUnusedAssets() async throws {
        let (manager, _, pack) = try fixture()
        let bytes = try png()
        let unrelated = try manager.assetStore.saveImage(from: bytes)
        let session = ThemeEditingSession(pack: pack)
        await session.importPhoto(target: .global, assetStore: manager.assetStore) { bytes }.value
        let imported = try XCTUnwrap(session.draft.chrome.backgroundImageFilename)
        session.clearPhoto(.global)
        session.restore(using: manager)
        XCTAssertNil(manager.assetStore.fileURL(for: imported))
        XCTAssertNotNil(manager.assetStore.fileURL(for: unrelated))
        XCTAssertTrue(session.finish(using: manager))
        XCTAssertNotNil(manager.assetStore.fileURL(for: unrelated))
    }

    func testFailedFinishKeepsDraftOpenAndCanRetryWithoutChangingStoredPack() throws {
        let (manager, root, pack) = try fixture()
        let file = root.appendingPathComponent("packs.json")
        let saved = root.appendingPathComponent("saved.json")
        try FileManager.default.moveItem(at: file, to: saved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let session = ThemeEditingSession(pack: pack)
        session.draft.name = "retry draft"
        XCTAssertFalse(session.finish(using: manager))
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(manager.customPacks.first?.name, pack.name)
        XCTAssertNotNil(manager.storageError)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: saved, to: file)
        XCTAssertTrue(session.finish(using: manager))
        XCTAssertTrue(session.isClosed)
        XCTAssertEqual(manager.customPacks.first?.name, "retry draft")
    }

    func testDisplayIntegerBoundsBeforeConversion() {
        XCTAssertEqual(themeSafeInt(1e300), 1_000_000)
        XCTAssertEqual(themeSafeInt(-1e300), -1_000_000)
        XCTAssertEqual(themeSafeInt(.infinity, fallback: 7), 7)
        XCTAssertEqual(themeSafeInt(.nan, fallback: 3), 3)
        XCTAssertEqual(themeSafeInt(7.6), 8)
    }

    private func fixture() throws -> (ThemeManager, URL, ThemePack) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "test.theme.editing." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let assets = ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets", isDirectory: true))
        let manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: assets)
        let pack = ThemePack(name: "session baseline")
        XCTAssertTrue(manager.updatePack(pack, pruneOrphans: false))
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        return (manager, root, pack)
    }

    private func png() throws -> Data {
        try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.systemBrown.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
    }
}

@MainActor
private final class PhotoImportGate {
    let started = XCTestExpectation(description: "photo import started")
    private var continuation: CheckedContinuation<Data?, Error>?
    func load() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started.fulfill()
        }
    }
    func complete(_ data: Data) { continuation?.resume(returning: data); continuation = nil }
}
