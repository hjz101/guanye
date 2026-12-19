import Foundation
import LocalAuthentication
import Observation

/// Manages the hidden "藏书暗格" (Private Bookshelf) book IDs using UserDefaults
/// so private books stay hidden from the main shelf, search, and Home Screen widgets
/// without requiring SwiftData schema migrations.
@Observable
@MainActor
final class PrivateBookshelfStore {
    static let shared = PrivateBookshelfStore()

    private enum Keys {
        static let privateBookIDs = "bookshelf.privateBookIDs.v1"
    }

    private let defaults: UserDefaults
    private(set) var privateBookIDs: Set<UUID> = []

    var count: Int { privateBookIDs.count }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func isPrivate(_ bookID: UUID) -> Bool {
        privateBookIDs.contains(bookID)
    }

    func hide(_ bookID: UUID) {
        privateBookIDs.insert(bookID)
        persist()
        RecentBookBridge.clearIfMatching(bookID)
    }

    func unhide(_ bookID: UUID) {
        privateBookIDs.remove(bookID)
        persist()
    }

    func toggle(_ bookID: UUID) {
        if isPrivate(bookID) {
            unhide(bookID)
        } else {
            hide(bookID)
        }
    }

    func removeDeletedBook(_ bookID: UUID) {
        guard privateBookIDs.contains(bookID) else { return }
        privateBookIDs.remove(bookID)
        persist()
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

    func authenticate(reason: String = "验证身份以打开藏书暗格") async -> Bool {
        let ctx = LAContext()
        var error: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            do {
                return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            } catch {
                return false
            }
        } else if AppLockManager.permitsDeviceWithoutPasscode(error) {
            return true
        }
        return false
    }

    private func load() {
        guard let raw = defaults.stringArray(forKey: Keys.privateBookIDs) else {
            privateBookIDs = []
            return
        }
        privateBookIDs = Set(raw.compactMap(UUID.init(uuidString:)))
    }

    private func persist() {
        defaults.set(privateBookIDs.map(\.uuidString), forKey: Keys.privateBookIDs)
    }
}
