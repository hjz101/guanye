import Foundation
import Security
import XCTest
@testable import NovelReader

@MainActor
final class KeychainPersistenceTests: XCTestCase {
    func testUpdateSucceedsWithoutDeletingOrAdding() {
        let security = KeychainFixture()
        security.values["account"] = Data("old".utf8)
        XCTAssertEqual(KeychainHelper.save("new", account: "account", operations: security.operations), .saved)
        XCTAssertEqual(security.calls, ["update:account"])
        XCTAssertEqual(security.values["account"] as? Data, Data("new".utf8))
    }

    func testOnlyMissingUpdateAddsAndUsesExistingAccessibility() {
        let security = KeychainFixture()
        XCTAssertEqual(KeychainHelper.save("new", account: "account", operations: security.operations), .saved)
        XCTAssertEqual(security.calls, ["update:account", "add:account"])
        XCTAssertEqual(security.lastAdd[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    func testRejectedUpdateRetainsPreviousValueAndDoesNotAdd() {
        let security = KeychainFixture()
        security.values["account"] = Data("old".utf8)
        security.updateStatus = errSecInteractionNotAllowed
        XCTAssertEqual(KeychainHelper.save("new", account: "account", operations: security.operations), .failure(.init(status: errSecInteractionNotAllowed, operation: .write)))
        XCTAssertEqual(security.calls, ["update:account"])
        XCTAssertEqual(security.values["account"] as? Data, Data("old".utf8))
    }

    func testEmptyValueDeletesAndMissingDeleteIsSuccess() {
        let security = KeychainFixture()
        XCTAssertEqual(KeychainHelper.save("", account: "missing", operations: security.operations), .saved)
        XCTAssertEqual(security.calls, ["delete:missing"])
    }

    func testReadDistinguishesMissingDeniedInvalidTypeAndInvalidUTF8() {
        let security = KeychainFixture()
        XCTAssertEqual(KeychainHelper.read(account: "missing", operations: security.operations), .notFound)
        security.readStatus = errSecInteractionNotAllowed
        XCTAssertEqual(KeychainHelper.read(account: "missing", operations: security.operations), .failure(.init(status: errSecInteractionNotAllowed, operation: .read)))
        security.readStatus = nil
        security.values["wrong-type"] = NSNumber(value: 3)
        security.values["invalid-utf8"] = Data([0xff, 0xfe, 0xfd])
        for account in ["wrong-type", "invalid-utf8"] {
            XCTAssertEqual(KeychainHelper.read(account: account, operations: security.operations), .failure(.init(status: errSecDecode, operation: .read)))
        }
    }

    func testDebounceKeepsLatestInputPerAccountAndFlushWritesOnce() async throws {
        let security = KeychainFixture()
        let vault = CredentialVault(operations: security.operations)
        vault.set("first", account: "A")
        vault.set("last", account: "A")
        vault.set("other", account: "B")
        XCTAssertEqual(vault.value(account: "A"), "last")
        XCTAssertEqual(vault.state(account: "A"), .pending)
        XCTAssertTrue(security.calls.isEmpty)
        vault.flush()
        vault.flush()
        XCTAssertEqual(security.calls.filter { $0 == "add:A" }.count, 1)
        XCTAssertEqual(security.calls.filter { $0 == "add:B" }.count, 1)
        XCTAssertEqual(security.values["A"] as? Data, Data("last".utf8))
        XCTAssertEqual(vault.state(account: "A"), .saved)
    }

    func testDebounceAutomaticallyWritesAndDeleteCannotResurrectPendingValue() async {
        let security = KeychainFixture()
        let didSave = expectation(description: "debounced independent account saved")
        security.didAdd = { account in if account == "B" { didSave.fulfill() } }
        let vault = CredentialVault(operations: security.operations, debounceNanoseconds: 20_000_000)
        vault.set("must-not-resurrect", account: "A")
        vault.delete(account: "A")
        vault.set("last", account: "B")
        await fulfillment(of: [didSave], timeout: 1)
        vault.flush()
        XCTAssertNil(security.values["A"])
        XCTAssertFalse(security.calls.contains("update:A"))
        XCTAssertFalse(security.calls.contains("add:A"))
        XCTAssertEqual(vault.state(account: "A"), .notFound)
    }

    func testReadFailureIsVisibleDoesNotWriteBackAndWriteFailureRetainsInput() {
        let security = KeychainFixture()
        security.readStatus = errSecInteractionNotAllowed
        let vault = CredentialVault(operations: security.operations)
        XCTAssertEqual(vault.value(account: "A"), "")
        XCTAssertThrowsError(try vault.requiredValue(account: "A"))
        XCTAssertEqual(vault.state(account: "A"), .failure(.init(status: errSecInteractionNotAllowed, operation: .read)))
        vault.flush()
        XCTAssertTrue(security.calls.isEmpty)
        security.updateStatus = errSecAuthFailed
        vault.set("sensitive-new-input", account: "A", debounce: false)
        XCTAssertEqual(vault.value(account: "A"), "sensitive-new-input")
        let state = vault.state(account: "A")
        XCTAssertEqual(state, .failure(.init(status: errSecAuthFailed, operation: .write)))
        XCTAssertFalse(state.message.contains("sensitive-new-input"))
        XCTAssertTrue(state.message.contains(String(errSecAuthFailed)))
    }

    func testStoreReadFailuresAreDistinctFromMissingAndNeverMigrateOrWriteEmptyValues() throws {
        let suite = "test.keychain-stores.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let security = KeychainFixture()
        security.readStatus = errSecInteractionNotAllowed
        let vault = CredentialVault(operations: security.operations)
        let ai = AIReadingCompanionStore(defaults: defaults, credentials: vault)
        let custom = CustomAPIConfigStore(defaults: defaults, credentials: vault)
        let webdav = WebDAVConfigStore(defaults: defaults, credentials: vault)
        let tts = TTSEngineConfigStore(defaults: defaults, credentials: vault)
        let failure = CredentialFailure(status: errSecInteractionNotAllowed, operation: .read)
        for state in [ai.credentialState, custom.credentialState, webdav.credentialState, tts.credentialState] {
            XCTAssertEqual(state, .failure(failure))
        }
        XCTAssertEqual(custom.snapshot.credentialFailure, failure)
        XCTAssertEqual(webdav.snapshot.credentialFailure, failure)
        XCTAssertEqual(tts.snapshot.credentialFailure, failure)
        XCTAssertThrowsError(try WebDAVSyncService(config: webdav.snapshot).folderURL()) { XCTAssertEqual($0 as? CredentialFailure, failure) }
        vault.flush()
        XCTAssertTrue(security.calls.isEmpty)
    }

    func testAIRequestsSurfaceCredentialReadFailureAndDeletedProfileCannotBeResaved() async throws {
        let suite = "test.ai-keychain.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let security = KeychainFixture()
        security.readStatus = errSecInteractionNotAllowed
        let vault = CredentialVault(operations: security.operations)
        let store = AIReadingCompanionStore(defaults: defaults, credentials: vault)
        do { _ = try await store.testConnection(); XCTFail("Expected credential failure") }
        catch { XCTAssertEqual(error as? CredentialFailure, .init(status: errSecInteractionNotAllowed, operation: .read)) }
        security.readStatus = nil
        let profile = store.addProfile(name: "temporary")
        store.apiKey = "pending-secret"
        store.deleteProfile(profile.id)
        store.flushCredentials()
        vault.flush()
        XCTAssertFalse(store.profiles.contains(where: { $0.id == profile.id }))
        XCTAssertFalse(security.calls.contains("add:ai.companion.profile.\(profile.id).apiKey"))
    }

    func testCustomAPIAndTTSRequestsSurfaceCredentialReadFailureBeforeNetworking() async throws {
        let suite = "test.request-keychain.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let security = KeychainFixture()
        security.readStatus = errSecInteractionNotAllowed
        let vault = CredentialVault(operations: security.operations)
        let custom = CustomAPIConfigStore(defaults: defaults, credentials: vault)
        custom.baseURL = "https://must-not-contact.test"
        custom.useMockMode = false
        let tts = TTSEngineConfigStore(defaults: defaults, credentials: vault)
        let failure = CredentialFailure(status: errSecInteractionNotAllowed, operation: .read)
        do { _ = try await CustomAPIProvider(config: custom.snapshot).search(keyword: "test"); XCTFail("Expected credential failure") }
        catch { XCTAssertEqual(error as? CredentialFailure, failure) }
        do { _ = try await TTSRemoteSynthesizer.synthesizeOpenAICompat(text: "test", rateMultiplier: 1, config: tts.snapshot); XCTFail("Expected credential failure") }
        catch { XCTAssertEqual(error as? CredentialFailure, failure) }
    }

    func testLegadoSynchronousCredentialWritesReadTheirValueAndFailuresRemainVisible() throws {
        let security = KeychainFixture()
        let store = LegadoRuntimeStore(keychain: security.operations)
        let source = "https://source.test"
        XCTAssertEqual(store.putLoginInfo("{\"name\":\"first\"}", sourceKey: source), .saved)
        XCTAssertEqual(store.getLoginInfoMap(sourceKey: source), ["name": "first"])
        security.updateStatus = errSecAuthFailed
        XCTAssertFalse(store.putLoginHeader("sensitive-header", sourceKey: source).isSuccess)
        XCTAssertEqual(store.getLoginHeader(sourceKey: source), "sensitive-header")
        XCTAssertEqual(store.credentialState(sourceKey: source), .failure(.init(status: errSecAuthFailed, operation: .write)))
        security.updateStatus = nil
        store.retryCredentials(sourceKey: source)
        XCTAssertEqual(store.credentialState(sourceKey: source), .saved)
        security.readStatus = errSecInteractionNotAllowed
        _ = store.getLoginInfoJSON(sourceKey: source)
        XCTAssertEqual(store.credentialState(sourceKey: source).readFailure?.status, errSecInteractionNotAllowed)
        let config = LegadoJSContextConfig(baseUrl: source, store: store)
        XCTAssertThrowsError(try LegadoJSSandbox.evaluateSync(script: "source.getLoginInfo()", result: "", config: config))
    }
}

final class KeychainFixture: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    var values: [String: Any] = [:]
    var calls: [String] = []
    var lastAdd: [String: Any] = [:]
    var readStatus: OSStatus?
    var readStatuses: [String: OSStatus] = [:]
    var updateStatus: OSStatus?
    var didAdd: (@Sendable (String) -> Void)?
    var operations: KeychainHelper.Operations {
        .init(copyMatching: { [self] query in
            lock.withLock {
                let account = query[kSecAttrAccount as String] as! String
                let status = readStatuses[account] ?? readStatus ?? (values[account] == nil ? errSecItemNotFound : errSecSuccess)
                return (status, values[account] as AnyObject?)
            }
        }, update: { [self] query, attributes in
            lock.withLock {
                let account = query[kSecAttrAccount as String] as! String
                calls.append("update:\(account)")
                let status = updateStatus ?? (values[account] == nil ? errSecItemNotFound : errSecSuccess)
                if status == errSecSuccess { values[account] = attributes[kSecValueData as String] }
                return status
            }
        }, add: { [self] attributes in
            let account = attributes[kSecAttrAccount as String] as! String
            lock.withLock {
                calls.append("add:\(account)")
                lastAdd = attributes
                values[account] = attributes[kSecValueData as String]
            }
            didAdd?(account)
            return errSecSuccess
        }, delete: { [self] query in
            lock.withLock {
                let account = query[kSecAttrAccount as String] as! String
                calls.append("delete:\(account)")
                return values.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
            }
        })
    }
}
