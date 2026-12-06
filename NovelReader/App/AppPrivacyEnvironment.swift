import SwiftUI

private struct AppPrivacyLockedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var appPrivacyLocked: Bool {
        get { self[AppPrivacyLockedKey.self] }
        set { self[AppPrivacyLockedKey.self] = newValue }
    }
}
