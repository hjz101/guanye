import Foundation
import Security
import XCTest
@testable import NovelReader

@MainActor
final class AILegacyCredentialMigrationTests: XCTestCase {
    private let target = "ai.companion.profile.default.apiKey"
    private let legacy = "ai.companion.apiKey"

    func testTargetReadFailureCanRetryMigrationWithoutRestart() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        security.readStatuses[target] = errSecInteractionNotAllowed
        let store = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(store.credentialState.readFailure?.status, errSecInteractionNotAllowed)
        XCTAssertNotNil(defaults.data(forKey: "ai.companion.profiles.v2"))
        XCTAssertNil(security.values[target])
        security.readStatuses[target] = nil
        store.retryCredential()
        XCTAssertEqual(store.apiKey, "legacy-secret")
        XCTAssertEqual(security.values[target] as? Data, Data("legacy-secret".utf8))
        XCTAssertEqual(store.credentialState, .saved)
    }

    func testPendingMigrationSurvivesRestartThenRecoveryAndRetry() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        security.readStatuses[target] = errSecInteractionNotAllowed
        _ = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(restarted.credentialState.readFailure?.status, errSecInteractionNotAllowed)
        security.readStatuses[target] = nil
        restarted.retryCredential()
        XCTAssertEqual(restarted.apiKey, "legacy-secret")
        let recovered = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(recovered.apiKey, "legacy-secret")
    }

    func testRestartAfterTargetRecoversCompletesPendingMigrationAutomatically() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        security.readStatuses[target] = errSecInteractionNotAllowed
        _ = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        security.readStatuses[target] = nil
        let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(restarted.apiKey, "legacy-secret")
        XCTAssertEqual(restarted.credentialState, .saved)
    }

    func testLegacyReadFailureSurvivesRestartWithReadableMissingTarget() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        security.readStatuses[legacy] = errSecInteractionNotAllowed
        _ = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(restarted.credentialState.readFailure?.status, errSecInteractionNotAllowed)
        security.readStatuses[legacy] = nil
        restarted.retryCredential()
        XCTAssertEqual(restarted.apiKey, "legacy-secret")
    }

    func testPendingMigrationNeverOverwritesExistingTargetOrCopiesToNewProfile() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        security.values[target] = Data("existing-target".utf8)
        security.readStatuses[target] = errSecInteractionNotAllowed
        let store = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        let unrelated = store.addProfile(name: "Unrelated")
        store.retryCredential()
        XCTAssertEqual(store.apiKey, "")
        XCTAssertNil(security.values["ai.companion.profile.\(unrelated.id).apiKey"])
        security.readStatuses[target] = nil
        store.selectProfile("default")
        store.retryCredential()
        XCTAssertEqual(store.apiKey, "existing-target")
        XCTAssertEqual(security.values[target] as? Data, Data("existing-target".utf8))
    }

    func testExplicitClearOrReplacementWhilePendingDoesNotReviveLegacyAfterRestart() throws {
        for replacement in ["", "user-replacement"] {
            let defaults = try defaults()
            let security = KeychainFixture()
            security.values[legacy] = Data("legacy-secret".utf8)
            security.readStatuses[target] = errSecInteractionNotAllowed
            let store = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
            store.setAPIKey(replacement, for: "default")
            security.readStatuses[target] = nil
            let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
            restarted.retryCredential()
            XCTAssertEqual(restarted.apiKey, replacement)
        }
    }

    func testDeletingPendingTargetOrClearingCompletedMigrationDoesNotReviveLegacy() throws {
        for deletePending in [false, true] {
            let defaults = try defaults()
            let security = KeychainFixture()
            security.values[legacy] = Data("legacy-secret".utf8)
            if deletePending { security.readStatuses[target] = errSecInteractionNotAllowed }
            let store = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
            if deletePending { store.deleteProfile("default") }
            else { store.setAPIKey("", for: "default") }
            security.readStatuses[target] = nil
            let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
            restarted.retryCredential()
            XCTAssertEqual(restarted.apiKey, "")
            XCTAssertNil(security.values[target])
            XCTAssertEqual(security.values[legacy] as? Data, Data("legacy-secret".utf8))
        }
    }

    func testDeletingSuccessfullyMigratedTargetDoesNotMigrateIntoFallbackOnRestart() throws {
        let defaults = try defaults()
        let security = KeychainFixture()
        security.values[legacy] = Data("legacy-secret".utf8)
        let store = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        XCTAssertEqual(store.apiKey, "legacy-secret")
        store.deleteProfile("default")
        let restarted = AIReadingCompanionStore(defaults: defaults, credentials: CredentialVault(operations: security.operations))
        restarted.retryCredential()
        XCTAssertNotEqual(restarted.activeProfile.id, "default")
        XCTAssertEqual(restarted.apiKey, "")
        XCTAssertNil(security.values[target])
    }

    private func defaults() throws -> UserDefaults {
        let suite = "test.ai-legacy-migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}
