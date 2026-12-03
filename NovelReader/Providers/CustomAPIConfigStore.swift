import Foundation
import Observation

struct CustomAPISettingsSnapshot: Sendable {
    let baseURL: String
    let bearerToken: String
    let useMockMode: Bool
    let isEnabled: Bool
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

    var baseURL: String {
        didSet { defaults.set(baseURL, forKey: Keys.baseURL) }
    }
    var bearerToken: String {
        didSet { KeychainHelper.save(bearerToken, account: Keys.tokenAccount) }
    }
    var useMockMode: Bool {
        didSet { defaults.set(useMockMode, forKey: Keys.useMock) }
    }
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.baseURL = defaults.string(forKey: Keys.baseURL) ?? ""
        self.bearerToken = KeychainHelper.read(account: Keys.tokenAccount)
        self.useMockMode = defaults.object(forKey: Keys.useMock) as? Bool ?? true
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
    }

    var snapshot: CustomAPISettingsSnapshot {
        CustomAPISettingsSnapshot(
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            bearerToken: bearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            useMockMode: useMockMode,
            isEnabled: isEnabled
        )
    }
}
