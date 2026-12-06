import Foundation
import Observation

struct CustomAPISettingsSnapshot: Sendable {
    let baseURL: String
    let bearerToken: String
    let useMockMode: Bool
    let isEnabled: Bool
    var credentialFailure: CredentialFailure? = nil
}

@Observable
@MainActor
final class CustomAPIConfigStore {
    private enum Keys {
        static let baseURL = "customAPI.baseURL"
        static let useMock = "customAPI.useMock"
        static let isEnabled = "customAPI.isEnabled"
        static let tokenAccount = "customAPI.bearerToken"
    }

    private let defaults: UserDefaults
    private let credentials: CredentialVault

    var baseURL: String {
        didSet { defaults.set(baseURL, forKey: Keys.baseURL) }
    }
    var bearerToken: String {
        get { credentials.value(account: Keys.tokenAccount) }
        set { credentials.set(newValue, account: Keys.tokenAccount) }
    }
    var credentialState: CredentialState { credentials.state(account: Keys.tokenAccount) }
    func retryCredential() { credentials.retry(account: Keys.tokenAccount) }
    func flushCredentials() { credentials.flush(account: Keys.tokenAccount) }
    var useMockMode: Bool {
        didSet { defaults.set(useMockMode, forKey: Keys.useMock) }
    }
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    init(defaults: UserDefaults = .standard, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.credentials = credentials
        self.baseURL = defaults.string(forKey: Keys.baseURL) ?? ""
        self.useMockMode = defaults.object(forKey: Keys.useMock) as? Bool ?? true
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
    }

    var snapshot: CustomAPISettingsSnapshot {
        CustomAPISettingsSnapshot(
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            bearerToken: bearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            useMockMode: useMockMode,
            isEnabled: isEnabled,
            credentialFailure: credentialState.readFailure
        )
    }
}
