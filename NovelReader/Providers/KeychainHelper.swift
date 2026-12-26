import Foundation
import Observation
import Security

struct CredentialFailure: Error, Equatable, Sendable, LocalizedError {
    enum Operation: Sendable { case read, write }
    let status: OSStatus
    let operation: Operation
    var errorDescription: String? {
        operation == .read ? "钥匙串读取失败（OSStatus \(status)），请重试" : "凭据未保存（OSStatus \(status)），请重试"
    }
}

enum CredentialState: Equatable, Sendable {
    case notFound, pending, saved, failure(CredentialFailure)
    var message: String {
        switch self {
        case .notFound: return "尚未设置凭据"
        case .pending: return "正在保存凭据…"
        case .saved: return "凭据已保存到系统钥匙串"
        case .failure(let error): return error.localizedDescription
        }
    }
    var failure: CredentialFailure? {
        if case .failure(let error) = self { return error }
        return nil
    }
    var readFailure: CredentialFailure? {
        if case .failure(let error) = self, error.operation == .read { return error }
        return nil
    }
}

enum KeychainReadResult: Equatable, Sendable {
    case value(String), notFound, failure(CredentialFailure)
    var stringValue: String { if case .value(let value) = self { return value }; return "" }
    var state: CredentialState {
        switch self {
        case .value: return .saved
        case .notFound: return .notFound
        case .failure(let error): return .failure(error)
        }
    }
}

enum KeychainWriteResult: Equatable, Sendable {
    case saved, failure(CredentialFailure)
    var isSuccess: Bool { self == .saved }
    func state(value: String) -> CredentialState {
        if case .failure(let error) = self { return .failure(error) }
        return value.isEmpty ? .notFound : .saved
    }
}

/// Uses the existing service/account/accessibility; errors never include credential values or account identifiers.
enum KeychainHelper {
    private static let service = "com.novelreader.app.credentials"

    struct Operations: Sendable {
        let copyMatching: @Sendable ([String: Any]) -> (OSStatus, AnyObject?)
        let update: @Sendable ([String: Any], [String: Any]) -> OSStatus
        let add: @Sendable ([String: Any]) -> OSStatus
        let delete: @Sendable ([String: Any]) -> OSStatus
        static let system = Operations(copyMatching: { query in
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result)
        }, update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
           add: { SecItemAdd($0 as CFDictionary, nil) },
           delete: { SecItemDelete($0 as CFDictionary) })
    }

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    @discardableResult
    static func save(_ value: String, account: String, operations: Operations = .system) -> KeychainWriteResult {
        let query = query(account: account)
        if value.isEmpty {
            let status = operations.delete(query)
            return status == errSecSuccess || status == errSecItemNotFound ? .saved : .failure(.init(status: status, operation: .write))
        }
        let data = Data(value.utf8)
        let status = operations.update(query, [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ])
        if status == errSecSuccess { return .saved }
        guard status == errSecItemNotFound else { return .failure(.init(status: status, operation: .write)) }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = operations.add(insert)
        return added == errSecSuccess ? .saved : .failure(.init(status: added, operation: .write))
    }

    static func read(account: String, operations: Operations = .system) -> KeychainReadResult {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = operations.copyMatching(query)
        if status == errSecItemNotFound { return .notFound }
        guard status == errSecSuccess else { return .failure(.init(status: status, operation: .read)) }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            return .failure(.init(status: errSecDecode, operation: .read))
        }
        return .value(value)
    }
}

/// Main-thread UI binding overlay. Programmatic callers can persist immediately; only editing is debounced.
@Observable
@MainActor
final class CredentialVault {
    static let shared = CredentialVault()
    private let operations: KeychainHelper.Operations
    private let debounceNanoseconds: UInt64
    private var values: [String: String] = [:]
    private var states: [String: CredentialState] = [:]
    @ObservationIgnored private var pending: [String: (id: UUID, value: String, task: Task<Void, Never>)] = [:]

    init(operations: KeychainHelper.Operations = .system, debounceNanoseconds: UInt64 = 450_000_000) {
        self.operations = operations
        self.debounceNanoseconds = debounceNanoseconds
    }
    func value(account: String) -> String {
        if let value = values[account] { return value }
        reload(account: account)
        return values[account] ?? ""
    }
    func state(account: String) -> CredentialState {
        _ = value(account: account)
        return states[account] ?? .notFound
    }
    func requiredValue(account: String) throws -> String {
        let value = value(account: account)
        if let error = states[account]?.readFailure { throw error }
        return value
    }
    func set(_ value: String, account: String, debounce: Bool = true) {
        pending.removeValue(forKey: account)?.task.cancel()
        values[account] = value
        states[account] = .pending
        if !debounce {
            states[account] = KeychainHelper.save(value, account: account, operations: operations).state(value: value)
            return
        }
        let id = UUID()
        let delay = debounceNanoseconds
        let task = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.persist(account: account, id: id)
        }
        pending[account] = (id, value, task)
    }
    func flush(account: String? = nil) {
        let accounts = account.map { [$0] } ?? Array(pending.keys)
        for account in accounts { if let entry = pending[account] { persist(account: account, id: entry.id) } }
    }
    func delete(account: String) {
        set("", account: account, debounce: false)
    }
    func retry(account: String) {
        if state(account: account).readFailure != nil { reload(account: account) }
        else { set(value(account: account), account: account, debounce: false) }
    }
    private func reload(account: String) {
        let result = KeychainHelper.read(account: account, operations: operations)
        values[account] = result.stringValue
        states[account] = result.state
    }
    private func persist(account: String, id: UUID) {
        guard let entry = pending[account], entry.id == id else { return }
        pending.removeValue(forKey: account)?.task.cancel()
        states[account] = KeychainHelper.save(entry.value, account: account, operations: operations).state(value: entry.value)
    }
}
