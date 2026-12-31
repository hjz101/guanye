import Foundation
import LocalAuthentication
import Observation

/// Manages Face ID / Touch ID / device passcode privacy lock for the study.
@Observable
@MainActor
final class AppLockManager {
    static let shared = AppLockManager()

    private(set) var isLocked: Bool
    private(set) var isInitialized = false
    private(set) var authError: String?
    private var enabled: Bool
    private var generation = UUID()
    private var authenticationID: UUID?
    private var context: LAContext?
    private let authentication: (@MainActor () async throws -> Bool)?

    init(enabled: Bool = UserDefaults.standard.bool(forKey: "security.appLockEnabled"), authentication: (@MainActor () async throws -> Bool)? = nil) {
        self.enabled = enabled
        isLocked = enabled
        self.authentication = authentication
    }

    /// Safe at the very first URL callback, before SwiftUI has delivered onAppear.
    func initialize(enabled: Bool) {
        if !isInitialized || self.enabled != enabled { lockIfNeeded(enabled: enabled) }
    }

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

    static func permitsDeviceWithoutPasscode(_ error: NSError?) -> Bool {
        error?.domain == LAError.errorDomain && error?.code == LAError.passcodeNotSet.rawValue
    }

    func lockIfNeeded(enabled: Bool) {
        isInitialized = true
        self.enabled = enabled
        generation = UUID()
        context?.invalidate()
        context = nil
        authenticationID = nil
        isLocked = enabled
        authError = nil
    }

    func authenticate() async {
        guard isLocked, authenticationID == nil, !Task.isCancelled else { return }
        let attempt = UUID()
        let capturedGeneration = generation
        authenticationID = attempt
        defer {
            if authenticationID == attempt {
                authenticationID = nil
                context = nil
            }
        }
        do {
            let success: Bool
            if let authentication { success = try await authentication() }
            else {
                let ctx = LAContext()
                context = ctx
                var error: NSError?
                if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
                    success = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁观页私人书房")
                } else if Self.permitsDeviceWithoutPasscode(error) {
                    // Preserve access on devices without a configured passcode (including fresh simulators).
                    success = true
                } else {
                    throw error ?? NSError(domain: LAError.errorDomain, code: LAError.authenticationFailed.rawValue)
                }
            }
            guard capturedGeneration == generation, authenticationID == attempt, !Task.isCancelled else { return }
            if success {
                isLocked = false
                authError = nil
            }
        } catch {
            guard capturedGeneration == generation, authenticationID == attempt, !Task.isCancelled else { return }
            authError = error.localizedDescription
        }
    }
}
