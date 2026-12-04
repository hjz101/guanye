import Foundation
import LocalAuthentication
import Observation

/// Manages Face ID / Touch ID / device passcode privacy lock for the study.
@Observable
@MainActor
final class AppLockManager {
    var isLocked: Bool = false
    var authError: String?

    var biometryDisplayName: String {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return "设备密码"
        }
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "生物识别"
        }
    }

    func canAuthenticate() -> Bool {
        let ctx = LAContext()
        var error: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func lockIfNeeded(enabled: Bool) {
        if enabled {
            isLocked = true
            authError = nil
        } else {
            isLocked = false
        }
    }

    func authenticate() async {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Never permanently lock out on devices without passcode/biometrics (e.g. fresh simulator)
            isLocked = false
            return
        }

        do {
            let success = try await ctx.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "解锁观页私人书房"
            )
            if success {
                isLocked = false
                authError = nil
            }
        } catch {
            authError = error.localizedDescription
        }
    }
}
