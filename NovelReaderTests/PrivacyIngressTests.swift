import Foundation
import LocalAuthentication
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class PrivacyIngressTests: XCTestCase {
    func testActualURLIngressInitializesEnabledLockBeforeRootAppearance() async {
        let manager = AppLockManager(enabled: false, authentication: { true })
        let gate = AppIngressCoordinator<String>()
        let url = URL(string: "guanye://audio")!
        gate.receive(url, lockManager: manager, lockEnabled: true, sceneActive: true)
        XCTAssertTrue(manager.isInitialized)
        XCTAssertTrue(manager.isLocked)
        XCTAssertTrue(gate.isLocked)
        XCTAssertEqual(gate.pendingNavigation, url)
        XCTAssertNil(gate.resume(prepare: { _ in XCTFail(); return "" }, commit: { _, _ in XCTFail() }, navigate: { _ in XCTFail() }, reportFailure: { XCTFail($0) }))
    }

    func testOnlyConfirmedMissingPasscodeCanBypassUnavailableAuthentication() {
        XCTAssertTrue(AppLockManager.permitsDeviceWithoutPasscode(NSError(domain: LAError.errorDomain, code: LAError.passcodeNotSet.rawValue)))
        for code in [LAError.notInteractive, .invalidContext, .systemCancel, .biometryLockout] {
            XCTAssertFalse(AppLockManager.permitsDeviceWithoutPasscode(NSError(domain: LAError.errorDomain, code: code.rawValue)))
        }
        XCTAssertFalse(AppLockManager.permitsDeviceWithoutPasscode(nil))
        XCTAssertFalse(AppLockManager.permitsDeviceWithoutPasscode(NSError(domain: "other", code: LAError.passcodeNotSet.rawValue)))
    }

    func testColdStartAndOldAuthenticationCannotUnlockNewLockCycle() async {
        let started = expectation(description: "authentication suspended")
        var reply: CheckedContinuation<Bool, Error>?
        let manager = AppLockManager(enabled: true) {
            try await withCheckedThrowingContinuation { reply = $0; started.fulfill() }
        }
        XCTAssertTrue(manager.isLocked, "Enabled lock must protect the first frame/URL before onAppear")
        manager.initialize(enabled: true)
        let first = Task { await manager.authenticate() }
        await fulfillment(of: [started], timeout: 2)
        manager.lockIfNeeded(enabled: true)
        reply?.resume(returning: true)
        await first.value
        XCTAssertTrue(manager.isLocked, "A previous background cycle cannot unlock the new one")
        XCTAssertNil(manager.authError)
        manager.initialize(enabled: false)
        XCTAssertFalse(manager.isLocked)
    }

    func testInitializationDoesNotRelockAlreadyAuthenticatedSession() async {
        let manager = AppLockManager(enabled: true, authentication: { true })
        manager.initialize(enabled: true)
        await manager.authenticate()
        XCTAssertFalse(manager.isLocked)
        manager.initialize(enabled: true)
        XCTAssertFalse(manager.isLocked)
        manager.lockIfNeeded(enabled: true)
        XCTAssertTrue(manager.isLocked)
    }

    func testAuthenticationFailureRemainsLockedAndCanBeRetried() async {
        var attempts = 0
        let manager = AppLockManager(enabled: true) {
            attempts += 1
            if attempts == 1 { throw NSError(domain: LAError.errorDomain, code: LAError.authenticationFailed.rawValue) }
            return true
        }
        manager.initialize(enabled: true)
        await manager.authenticate()
        XCTAssertTrue(manager.isLocked)
        XCTAssertNotNil(manager.authError)
        await manager.authenticate()
        XCTAssertFalse(manager.isLocked)
        XCTAssertNil(manager.authError)
    }

    func testLockedNavigationNeverOverwritesFilesAndEverySupportedKindDrainsOnce() async {
        let access = IngressAccessRecorder()
        let gate = AppIngressCoordinator<String>(acquire: access.acquire)
        let extensions = ["txt", "epub", "mp3", "m4a", "m4b", "aac", "wav", "flac", "json", "qtheme", "ttf", "otf"]
        let files = extensions.map { URL(fileURLWithPath: "/pending/file." + $0) }
        files.forEach(gate.receive)
        gate.receive(files[0])
        let audio = URL(string: "guanye://audio")!
        let lastOpen = URL(string: "guanye://open?bookId=" + UUID().uuidString)!
        gate.receive(audio)
        gate.receive(lastOpen)
        var prepared: [URL] = []
        var committed: [URL] = []
        var navigated: [URL] = []
        let prepare: @MainActor (URL) async throws -> String = { prepared.append($0); return $0.pathExtension }
        let commit: @MainActor (URL, String) throws -> Void = { url, value in
            XCTAssertEqual(value, url.pathExtension)
            committed.append(url)
        }
        let navigate: @MainActor (URL) -> Void = { navigated.append($0) }
        XCTAssertNil(gate.resume(prepare: prepare, commit: commit, navigate: navigate, reportFailure: { XCTFail($0) }))
        XCTAssertTrue(prepared.isEmpty)
        XCTAssertTrue(navigated.isEmpty)
        XCTAssertEqual(access.starts, files.count)
        XCTAssertEqual(access.stops, 0)
        gate.setLocked(false)
        await gate.resume(prepare: prepare, commit: commit, navigate: navigate, reportFailure: { XCTFail($0) })?.value
        XCTAssertEqual(prepared, files)
        XCTAssertEqual(committed, files)
        XCTAssertEqual(navigated, [lastOpen])
        XCTAssertEqual(access.stops, files.count)
        XCTAssertEqual(gate.pendingFileCount, 0)
        await gate.resume(prepare: prepare, commit: commit, navigate: navigate, reportFailure: { XCTFail($0) })?.value
        XCTAssertEqual(committed.count, files.count)
        XCTAssertEqual(navigated.count, 1)
    }

    func testReLockAfterActualImportPreparationDefersSwiftDataCommitAndToastWithoutReimport() async throws {
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("第一章 开始\n已读正文".utf8).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        let container = try ModelContainer(for: Book.self, Chapter.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let ready = expectation(description: "real importer prepared files")
        var release: CheckedContinuation<Void, Never>?
        var importedID: UUID?
        var preparations = 0
        var toasts = 0
        let access = IngressAccessRecorder()
        let gate = AppIngressCoordinator<ImportedLocalBook?>(acquire: access.acquire)
        gate.receive(input)
        gate.setLocked(false)
        let prepare: @MainActor (URL) async throws -> ImportedLocalBook? = { url in
            preparations += 1
            let result = try await AppFileImport.prepare(url)
            importedID = result?.bookID
            await withCheckedContinuation { release = $0; ready.fulfill() }
            return result
        }
        let commit: @MainActor (URL, ImportedLocalBook?) throws -> Void = { url, result in
            try AppFileImport.commitBook(try XCTUnwrap(result), originalURL: url, modelContext: context)
            toasts += 1
        }
        let first = gate.resume(prepare: prepare, commit: commit, navigate: { _ in XCTFail() }, reportFailure: { XCTFail($0) })
        await fulfillment(of: [ready], timeout: 3)
        defer { if let importedID { LocalFileStorage.deleteBookFiles(for: importedID) } }
        gate.setLocked(true)
        release?.resume()
        await first?.value
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Book>()), 0)
        XCTAssertEqual(toasts, 0)
        XCTAssertEqual(gate.pendingFileCount, 1)
        XCTAssertEqual(access.stops, 0)
        gate.setLocked(false)
        await gate.resume(prepare: prepare, commit: commit, navigate: { _ in XCTFail() }, reportFailure: { XCTFail($0) })?.value
        XCTAssertEqual(preparations, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Book>()).map(\.id), [try XCTUnwrap(importedID)])
        XCTAssertGreaterThan(try context.fetchCount(FetchDescriptor<Chapter>()), 0)
        XCTAssertEqual(toasts, 1)
        XCTAssertEqual(access.stops, 1)
    }

    func testFailureAndOverflowAreReportedOnlyAfterUnlockAndAccessIsBalanced() async {
        let access = IngressAccessRecorder()
        let gate = AppIngressCoordinator<String>(maximumFiles: 1, acquire: access.acquire)
        let file = URL(fileURLWithPath: "/pending/nested/../one.txt")
        gate.receive(file)
        gate.receive(file.standardizedFileURL)
        gate.receive(URL(fileURLWithPath: "/pending/overflow.txt"))
        var failures: [String] = []
        XCTAssertEqual(access.starts, 1)
        XCTAssertEqual(access.urls.map(\.absoluteString), [file.absoluteString], "Acquire the original callback URL; normalize only for deduplication")
        XCTAssertEqual(access.stops, 0)
        gate.setLocked(false)
        await gate.resume(prepare: { _ in throw URLError(.cannotOpenFile) }, commit: { _, _ in XCTFail() }, navigate: { _ in XCTFail() }, reportFailure: { failures.append($0) })?.value
        XCTAssertEqual(failures.count, 2)
        XCTAssertEqual(access.stops, 1)
        let denied = ScopedIngressFile(url: file, start: { _ in false }, stop: { _ in XCTFail("Cannot stop an unacquired scope") })
        denied.release()
        denied.release()
    }
}

private final class IngressAccessRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var acquiredURLs: [URL] = []
    private var stopped = 0
    var starts: Int { lock.withLock { acquiredURLs.count } }
    var urls: [URL] { lock.withLock { acquiredURLs } }
    var stops: Int { lock.withLock { stopped } }
    func acquire(_ url: URL) -> ScopedIngressFile {
        ScopedIngressFile(url: url, start: { [self] url in lock.withLock { acquiredURLs.append(url) }; return true }, stop: { [self] _ in lock.withLock { stopped += 1 } })
    }
}
