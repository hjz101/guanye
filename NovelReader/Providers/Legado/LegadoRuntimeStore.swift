import CryptoKit
import Foundation
import Observation
import PublicSuffixList

/// Thread-safe persistent store for Legado 3.0 cookies, cache, source variables, and login credentials.
final class LegadoRuntimeStore: @unchecked Sendable {
    static let shared = LegadoRuntimeStore()
    static let maxSingleVariableBytes = 64 * 1024
    static let maxTotalVariableBytes = 256 * 1024

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let keychain: KeychainHelper.Operations
    private let useKeychainForCookies: Bool
    private let diskCacheDirectory: URL
    private let ownsEphemeralDiskCacheDirectory: Bool
    private let maxDiskCacheEntryBytes: Int
    private let maxDiskCacheTotalBytes: Int
    private let maxDiskCacheFiles: Int
    private var credentialStates: [String: CredentialState] = [:]
    private var failedCredentialWrites: [String: String] = [:]
    private var memoryCache: [String: String] = [:]
    private var sourceVariableCache: [String: String] = [:]
    private var cookieRecordCache: [String: [CookieRecord]] = [:]

    private enum Prefix {
        static let cookie = "legado.cookie."
        static let cookieV2 = "legado.cookie2."
        static let variable = "legado.sourceVar."
        static let runtimeVar = "legado.runtimeVar."
        static let bookVariable = "legado.bookVar."
        static let diskCache = "legado.diskCache."
        static let deviceID = "legado.deviceID"
        static let loginKeychain = "legado.loginInfo."
        static let loginHeaderKeychain = "legado.loginHeader."
    }

    init(
        defaults: UserDefaults = .standard,
        keychain: KeychainHelper.Operations = .system,
        useKeychainForCookies: Bool? = nil,
        diskCacheDirectory: URL? = nil,
        maxDiskCacheEntryBytes: Int = 512 * 1024,
        maxDiskCacheTotalBytes: Int = 16 * 1024 * 1024,
        maxDiskCacheFiles: Int = 256
    ) {
        self.defaults = defaults
        self.keychain = keychain
        self.useKeychainForCookies = useKeychainForCookies ?? (defaults === UserDefaults.standard)
        self.maxDiskCacheEntryBytes = max(1, maxDiskCacheEntryBytes)
        self.maxDiskCacheTotalBytes = max(1, maxDiskCacheTotalBytes)
        self.maxDiskCacheFiles = max(1, maxDiskCacheFiles)
        if let diskCacheDirectory {
            self.diskCacheDirectory = diskCacheDirectory
            self.ownsEphemeralDiskCacheDirectory = false
        } else if defaults === UserDefaults.standard {
            let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.diskCacheDirectory = cachesRoot
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("LegadoDiskCache", isDirectory: true)
            self.ownsEphemeralDiskCacheDirectory = false
        } else {
            self.diskCacheDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LegadoDiskCache-\(UUID().uuidString)", isDirectory: true)
            self.ownsEphemeralDiskCacheDirectory = true
        }
    }

    deinit {
        if ownsEphemeralDiskCacheDirectory, FileManager.default.fileExists(atPath: diskCacheDirectory.path) {
            try? FileManager.default.removeItem(at: diskCacheDirectory)
        }
    }

    // MARK: - Device Identity (app-scoped random UUID, no hardware ID tracking)

    var deviceID: String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = defaults.string(forKey: Prefix.deviceID), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(generated, forKey: Prefix.deviceID)
        return generated
    }

    // MARK: - Source Variable & Login Info

    private func runtimeVarPrefix(forSourceKey sourceKey: String) -> String {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return Prefix.runtimeVar + normalizedKey(trimmed) + "."
    }

    private func runtimeVarStorageKey(sourceKey: String, key: String) -> String {
        runtimeVarPrefix(forSourceKey: sourceKey) + normalizedKey(key)
    }

    private func legacyRuntimeVarStorageKeys(sourceKey: String, key: String) -> [String] {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLegacy = Prefix.runtimeVar + normalizedKey(sourceKey + "::" + key)
        let trimmedLegacy = Prefix.runtimeVar + normalizedKey(trimmed + "::" + key)
        return rawLegacy == trimmedLegacy ? [rawLegacy] : [rawLegacy, trimmedLegacy]
    }

    private func totalRuntimeVarBytesLocked(forSourceKey sourceKey: String, excluding excludedStorageKey: String? = nil) -> Int {
        let prefix = runtimeVarPrefix(forSourceKey: sourceKey)
        var total = 0
        for (k, v) in defaults.dictionaryRepresentation() where k.hasPrefix(prefix) && k != excludedStorageKey {
            if let s = v as? String {
                total += s.utf8.count
            }
        }
        return total
    }

    private func readRuntimeVarLocked(sourceKey: String, key: String) -> String {
        let scopedKey = runtimeVarStorageKey(sourceKey: sourceKey, key: key)
        if let val = defaults.string(forKey: scopedKey) {
            return val
        }
        for legacyKey in legacyRuntimeVarStorageKeys(sourceKey: sourceKey, key: key) {
            if let legacyVal = defaults.string(forKey: legacyKey) {
                let existingBytes = totalRuntimeVarBytesLocked(forSourceKey: sourceKey, excluding: scopedKey)
                    + getSourceVariableLocked(sourceKey: sourceKey).utf8.count
                if legacyVal.utf8.count <= Self.maxSingleVariableBytes,
                   existingBytes + legacyVal.utf8.count <= Self.maxTotalVariableBytes {
                    defaults.set(legacyVal, forKey: scopedKey)
                }
                defaults.removeObject(forKey: legacyKey)
                return legacyVal
            }
        }
        return ""
    }

    private func writeRuntimeVarLocked(sourceKey: String, key: String, value: String) {
        for legacyKey in legacyRuntimeVarStorageKeys(sourceKey: sourceKey, key: key) {
            defaults.removeObject(forKey: legacyKey)
        }
        let scopedKey = runtimeVarStorageKey(sourceKey: sourceKey, key: key)
        if value.isEmpty {
            defaults.removeObject(forKey: scopedKey)
            return
        }
        let valueBytes = value.utf8.count
        guard key.utf8.count <= Self.maxSingleVariableBytes,
              valueBytes <= Self.maxSingleVariableBytes else {
            return
        }
        let existingBytes = totalRuntimeVarBytesLocked(forSourceKey: sourceKey, excluding: scopedKey)
            + getSourceVariableLocked(sourceKey: sourceKey).utf8.count
        guard existingBytes + valueBytes <= Self.maxTotalVariableBytes else {
            return
        }
        defaults.set(value, forKey: scopedKey)
    }

    func getSourceVariable(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return getSourceVariableLocked(sourceKey: sourceKey)
    }

    func setSourceVariable(_ value: String, sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        if !value.isEmpty {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let singleCap = trimmed.hasPrefix("{") ? Self.maxTotalVariableBytes : Self.maxSingleVariableBytes
            guard value.utf8.count <= singleCap else { return }
            let rtBytes = totalRuntimeVarBytesLocked(forSourceKey: sourceKey)
            guard rtBytes + value.utf8.count <= Self.maxTotalVariableBytes else { return }
        }
        setSourceVariableLocked(value, sourceKey: sourceKey)
    }

    /// Reads a key from the per-source JSON variable map (`source.get(key)` in Legado 3.0),
    /// falling back to `runtimeVar` only when `sourceVariable` holds a non-JSON string.
    func getSourceVariableKey(_ key: String, sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        let raw = getSourceVariableLocked(sourceKey: sourceKey).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "" }
        if raw.hasPrefix("{"),
           let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            guard let val = dict[key], !(val is NSNull) else { return "" }
            return "\(val)"
        }
        return readRuntimeVarLocked(sourceKey: sourceKey, key: key)
    }

    /// Persists a key in the Keychain-backed per-source JSON variable map (`source.put(key, value)` in Legado 3.0),
    /// falling back to `runtimeVar` only when `sourceVariable` already holds a non-JSON string.
    func putSourceVariableKey(_ key: String, value: String, sourceKey: String) {
        lock.lock()
        defer { lock.unlock() }
        if !value.isEmpty {
            guard key.utf8.count <= Self.maxSingleVariableBytes,
                  value.utf8.count <= Self.maxSingleVariableBytes else {
                return
            }
        }
        let raw = getSourceVariableLocked(sourceKey: sourceKey).trimmingCharacters(in: .whitespacesAndNewlines)
        var dict: [String: Any]
        if raw.isEmpty {
            dict = [:]
        } else if raw.hasPrefix("{"),
                  let data = raw.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = parsed
        } else {
            writeRuntimeVarLocked(sourceKey: sourceKey, key: key, value: value)
            return
        }
        if value.isEmpty {
            dict.removeValue(forKey: key)
        } else {
            dict[key] = value
        }
        if dict.isEmpty {
            setSourceVariableLocked("", sourceKey: sourceKey)
        } else if let encoded = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                  let json = String(data: encoded, encoding: .utf8) {
            if !value.isEmpty {
                let rtBytes = totalRuntimeVarBytesLocked(forSourceKey: sourceKey)
                guard rtBytes + encoded.count <= Self.maxTotalVariableBytes else { return }
            }
            setSourceVariableLocked(json, sourceKey: sourceKey)
        }
    }

    private func getSourceVariableLocked(sourceKey: String) -> String {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalizedKey(trimmed)
        let legacyKey = Prefix.variable + normalized
        if let cached = sourceVariableCache[legacyKey] {
            return cached
        }
        let untrimmedLegacyKey: String? = {
            guard trimmed != sourceKey else { return nil }
            let rawKey = Prefix.variable + normalizedKey(sourceKey)
            return rawKey != legacyKey ? rawKey : nil
        }()
        if useKeychainForCookies {
            if let pending = failedCredentialWrites[legacyKey] {
                sourceVariableCache[legacyKey] = pending
                return pending
            }
            let result = KeychainHelper.read(account: legacyKey, operations: keychain)
            credentialStates[legacyKey] = result.state
            switch result {
            case .value(let stored):
                if !stored.isEmpty {
                    defaults.removeObject(forKey: legacyKey)
                    sourceVariableCache[legacyKey] = stored
                    return stored
                }
                if let legacy = defaults.string(forKey: legacyKey), !legacy.isEmpty {
                    if saveCredentialLocked(legacy, account: legacyKey).isSuccess {
                        defaults.removeObject(forKey: legacyKey)
                    }
                    sourceVariableCache[legacyKey] = legacy
                    return legacy
                }
                sourceVariableCache[legacyKey] = ""
                return ""
            case .notFound:
                if let untrimmedKey = untrimmedLegacyKey {
                    let fallback = KeychainHelper.read(account: untrimmedKey, operations: keychain)
                    if case .value(let rawStored) = fallback, !rawStored.isEmpty {
                        if saveCredentialLocked(rawStored, account: legacyKey).isSuccess {
                            _ = saveCredentialLocked("", account: untrimmedKey)
                        }
                        sourceVariableCache[legacyKey] = rawStored
                        return rawStored
                    }
                }
                if let legacy = defaults.string(forKey: legacyKey)
                    ?? untrimmedLegacyKey.flatMap({ defaults.string(forKey: $0) }),
                   !legacy.isEmpty {
                    if saveCredentialLocked(legacy, account: legacyKey).isSuccess {
                        defaults.removeObject(forKey: legacyKey)
                        if let untrimmedKey = untrimmedLegacyKey {
                            defaults.removeObject(forKey: untrimmedKey)
                        }
                    }
                    sourceVariableCache[legacyKey] = legacy
                    return legacy
                }
                sourceVariableCache[legacyKey] = ""
                return ""
            case .failure:
                return ""
            }
        }
        if let value = defaults.string(forKey: legacyKey) {
            sourceVariableCache[legacyKey] = value
            return value
        }
        if let untrimmedKey = untrimmedLegacyKey, let legacyVal = defaults.string(forKey: untrimmedKey) {
            defaults.set(legacyVal, forKey: legacyKey)
            defaults.removeObject(forKey: untrimmedKey)
            sourceVariableCache[legacyKey] = legacyVal
            return legacyVal
        }
        sourceVariableCache[legacyKey] = ""
        return ""
    }

    private func setSourceVariableLocked(_ value: String, sourceKey: String) {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalizedKey(trimmed)
        let legacyKey = Prefix.variable + normalized
        sourceVariableCache[legacyKey] = value
        let untrimmedLegacyKey: String? = {
            guard trimmed != sourceKey else { return nil }
            let rawKey = Prefix.variable + normalizedKey(sourceKey)
            return rawKey != legacyKey ? rawKey : nil
        }()
        if let untrimmedKey = untrimmedLegacyKey {
            sourceVariableCache.removeValue(forKey: untrimmedKey)
            defaults.removeObject(forKey: untrimmedKey)
            if useKeychainForCookies {
                _ = saveCredentialLocked("", account: untrimmedKey)
            }
        }
        if useKeychainForCookies {
            _ = saveCredentialLocked(value, account: legacyKey)
            defaults.removeObject(forKey: legacyKey)
            return
        }
        if value.isEmpty {
            defaults.removeObject(forKey: legacyKey)
        } else {
            defaults.set(value, forKey: legacyKey)
        }
    }

    /// Removes persisted login credentials, cookies, runtime variables, and source variables when a source or TTS profile is deleted.
    func purgeAllData(forSourceKey sourceKey: String) {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = normalizedKey(trimmed)
        let activeCookieKey = cookieStorageKey(trimmed)
        let rtPrefix = runtimeVarPrefix(forSourceKey: trimmed)
        let memPrefix = trimmed + "::"
        lock.lock()
        defer { lock.unlock() }
        _ = saveCredentialLocked("", account: Prefix.loginKeychain + normalized)
        _ = saveCredentialLocked("", account: Prefix.loginHeaderKeychain + normalized)
        if useKeychainForCookies {
            _ = saveCredentialLocked("", account: Prefix.variable + normalized)
            _ = saveCredentialLocked("", account: Prefix.cookieV2 + normalized)
            _ = saveCredentialLocked("", account: activeCookieKey)
        }
        defaults.removeObject(forKey: Prefix.variable + normalized)
        defaults.removeObject(forKey: Prefix.cookie + normalized)
        defaults.removeObject(forKey: Prefix.cookieV2 + normalized)
        defaults.removeObject(forKey: activeCookieKey)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(rtPrefix) {
            defaults.removeObject(forKey: key)
        }
        for key in Array(memoryCache.keys) where key.hasPrefix(memPrefix) {
            memoryCache.removeValue(forKey: key)
        }
        sourceVariableCache.removeValue(forKey: Prefix.variable + normalized)
        cookieRecordCache.removeValue(forKey: Prefix.cookieV2 + normalized)
        cookieRecordCache.removeValue(forKey: activeCookieKey)
        if self === LegadoRuntimeStore.shared {
            Task { @MainActor in
                await LegadoBrowserRequest.removePersistentWebData(for: trimmed)
            }
        }
    }

    /// Persists `java.put(key, value)` / `java.get(key)` per source so flags like `java.put("dev", "ios")`
    /// written during `ruleToc` remain available later when `ruleContent` executes.
    func putSourceRuntimeVar(sourceKey: String, key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        writeRuntimeVarLocked(sourceKey: sourceKey, key: key, value: value)
    }

    func getSourceRuntimeVar(sourceKey: String, key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return readRuntimeVarLocked(sourceKey: sourceKey, key: key)
    }

    func getLoginInfoJSON(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return readCredentialLocked(account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    func getLoginInfoMap(sourceKey: String) -> [String: String] {
        let raw = getLoginInfoJSON(sourceKey: sourceKey)
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (k, v) in dict {
            result[k] = "\(v)"
        }
        return result
    }

    @discardableResult
    func putLoginInfo(_ json: String, sourceKey: String) -> KeychainWriteResult {
        lock.lock()
        defer { lock.unlock() }
        return saveCredentialLocked(json, account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    @discardableResult
    func removeLoginInfo(sourceKey: String) -> KeychainWriteResult {
        lock.lock()
        defer { lock.unlock() }
        return saveCredentialLocked("", account: Prefix.loginKeychain + normalizedKey(sourceKey))
    }

    func getLoginHeader(sourceKey: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return readCredentialLocked(account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    func getLoginHeaderMap(sourceKey: String) -> [String: String] {
        let raw = getLoginHeader(sourceKey: sourceKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("{"),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (k, v) in dict {
            let str = "\(v)"
            if !str.isEmpty { result[k] = str }
        }
        return result
    }

    @discardableResult
    func putLoginHeader(_ header: String, sourceKey: String) -> KeychainWriteResult {
        lock.lock()
        defer { lock.unlock() }
        return saveCredentialLocked(header, account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    @discardableResult
    func removeLoginHeader(sourceKey: String) -> KeychainWriteResult {
        lock.lock()
        defer { lock.unlock() }
        return saveCredentialLocked("", account: Prefix.loginHeaderKeychain + normalizedKey(sourceKey))
    }

    func credentialState(sourceKey: String) -> CredentialState {
        lock.withLock {
            let accounts = [Prefix.loginKeychain, Prefix.loginHeaderKeychain].map { $0 + normalizedKey(sourceKey) }
            let states = accounts.compactMap { credentialStates[$0] }
            if let failure = states.first(where: { if case .failure = $0 { return true }; return false }) { return failure }
            return states.contains(.saved) ? .saved : .notFound
        }
    }
    func retryCredentials(sourceKey: String) {
        lock.withLock {
            for prefix in [Prefix.loginKeychain, Prefix.loginHeaderKeychain] {
                let account = prefix + normalizedKey(sourceKey)
                if let value = failedCredentialWrites[account] { _ = saveCredentialLocked(value, account: account) }
                else { _ = readCredentialLocked(account: account) }
            }
            let varAccount = Prefix.variable + normalizedKey(sourceKey.trimmingCharacters(in: .whitespacesAndNewlines))
            if let pendingVar = failedCredentialWrites[varAccount] {
                _ = saveCredentialLocked(pendingVar, account: varAccount)
            }
        }
    }
    private func readCredentialLocked(account: String) -> String {
        if let value = failedCredentialWrites[account] { return value }
        let result = KeychainHelper.read(account: account, operations: keychain)
        credentialStates[account] = result.state
        return result.stringValue
    }
    private func saveCredentialLocked(_ value: String, account: String) -> KeychainWriteResult {
        let result = KeychainHelper.save(value, account: account, operations: keychain)
        credentialStates[account] = result.state(value: value)
        if result.isSuccess { failedCredentialWrites.removeValue(forKey: account) }
        else { failedCredentialWrites[account] = value }
        return result
    }

    // MARK: - Book Variable

    func getBookVariable(bookKey: String, key: String? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let raw = defaults.string(forKey: Prefix.bookVariable + normalizedKey(bookKey)) ?? ""
        guard let key, !key.isEmpty else { return raw }
        if let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let val = dict[key] {
            return "\(val)"
        }
        return ""
    }

    func setBookVariable(_ value: String, bookKey: String, key: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let storageKey = Prefix.bookVariable + normalizedKey(bookKey)
        guard let key, !key.isEmpty else {
            if value.isEmpty {
                defaults.removeObject(forKey: storageKey)
                return
            }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let cap = trimmed.hasPrefix("{") ? Self.maxTotalVariableBytes : Self.maxSingleVariableBytes
            guard value.utf8.count <= cap else { return }
            defaults.set(value, forKey: storageKey)
            return
        }
        if !value.isEmpty {
            guard key.utf8.count <= Self.maxSingleVariableBytes,
                  value.utf8.count <= Self.maxSingleVariableBytes else {
                return
            }
        }
        var dict: [String: Any] = [:]
        if let raw = defaults.string(forKey: storageKey),
           let data = raw.data(using: .utf8),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = existing
        }
        if value.isEmpty {
            dict.removeValue(forKey: key)
        } else {
            dict[key] = value
        }
        if dict.isEmpty {
            defaults.removeObject(forKey: storageKey)
            return
        }
        if let encoded = try? JSONSerialization.data(withJSONObject: dict),
           let str = String(data: encoded, encoding: .utf8) {
            if !value.isEmpty {
                guard encoded.count <= Self.maxTotalVariableBytes else { return }
            }
            defaults.set(str, forKey: storageKey)
        }
    }

    // MARK: - Cookie Store

    private static func permitsDomainCookie(_ domain: String) -> Bool {
        let normalized = domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        // URL.host applies IDNA; do not interpret cookie domains as URL authorities or paths.
        guard let url = URL(string: "https://" + normalized),
              url.user == nil, url.password == nil, url.port == nil,
              url.path.isEmpty, url.query == nil, url.fragment == nil,
              let asciiDomain = url.host?.lowercased(),
              let suffix = PublicSuffixList.parsePublicSuffix(asciiDomain)?.suffix else { return false }
        return suffix != asciiDomain
    }

    private struct CookieRecord: Codable {
        let name: String
        let value: String
        let domain: String
        let path: String
        let hostOnly: Bool
        let secure: Bool
        let httpOnly: Bool
        let expires: Date?

        var identity: String { domain + "\n" + path + "\n" + name }
        // PRIVATE suffixes are cookie boundaries too; host-only cookies need no PSL check.
        var hasValidDomain: Bool {
            hostOnly || LegadoRuntimeStore.permitsDomainCookie(domain)
        }
        func matches(_ url: URL) -> Bool {
            guard let host = url.host?.lowercased(),
                  host == domain || (!hostOnly && host.hasSuffix("." + domain)),
                  !secure || url.scheme?.lowercased() == "https" else { return false }
            let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
            let targetPath = encodedPath.isEmpty ? "/" : encodedPath
            return targetPath == path || (targetPath.hasPrefix(path) && (path.hasSuffix("/") || targetPath.dropFirst(path.count).hasPrefix("/")))
        }
        /// Parent/child domain match for explicit same-source Legado JS `cookie.getCookie` / `cookie.getKey`
        /// lookups (e.g. WebView logged in on `m.fanqienovel.com`, script queries `"fanqienovel.com"`),
        /// while enforcing Secure scheme, Path boundary, and sibling subdomain isolation.
        func matchesDomainHierarchy(_ url: URL) -> Bool {
            guard let host = url.host?.lowercased(),
                  host == domain || host.hasSuffix("." + domain) || domain.hasSuffix("." + host),
                  !secure || url.scheme?.lowercased() == "https" else { return false }
            let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
            let targetPath = encodedPath.isEmpty ? "/" : encodedPath
            return targetPath == path || (targetPath.hasPrefix(path) && (path.hasSuffix("/") || targetPath.dropFirst(path.count).hasPrefix("/")))
        }
        var cookie: HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value,
                .domain: hostOnly ? domain : "." + domain, .path: path]
            if secure { properties[.secure] = "TRUE" }
            if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            if let expires { properties[.expires] = expires }
            return HTTPCookie(properties: properties)
        }
    }

    // Version 3 deliberately does not import the old flattened jar: its lost host/path/
    // security metadata cannot be recovered safely. Existing sources may need to log in again.
    private func cookieStorageKey(_ sourceKey: String?) -> String {
        "legado.cookie3." + normalizedKey(sourceKey ?? "")
    }
    private func decodeCookieRecords(from data: Data) -> [CookieRecord]? {
        try? PropertyListDecoder().decode([CookieRecord].self, from: data)
    }
    private func recordsLocked(_ sourceKey: String?) -> [CookieRecord] {
        let key = cookieStorageKey(sourceKey)
        if let cached = cookieRecordCache[key] {
            let now = Date()
            let retained = cached.filter { $0.hasValidDomain && ($0.expires.map { $0 > now } ?? true) }
            if retained.count != cached.count {
                cookieRecordCache[key] = retained
                saveLocked(retained, sourceKey: sourceKey)
            }
            return retained
        }

        let records: [CookieRecord]
        var migratedFromDefaults = false

        if useKeychainForCookies {
            switch KeychainHelper.read(account: key, operations: keychain) {
            case .value(let encoded):
                if defaults.object(forKey: key) != nil {
                    defaults.removeObject(forKey: key)
                }
                guard let data = Data(base64Encoded: encoded),
                      let decoded = decodeCookieRecords(from: data) else {
                    cookieRecordCache[key] = []
                    return []
                }
                records = decoded
            case .notFound:
                guard let legacyData = defaults.data(forKey: key),
                      let decoded = decodeCookieRecords(from: legacyData) else {
                    cookieRecordCache[key] = []
                    return []
                }
                records = decoded
                migratedFromDefaults = true
            case .failure:
                return []
            }
        } else {
            guard let data = defaults.data(forKey: key),
                  let decoded = decodeCookieRecords(from: data) else {
                cookieRecordCache[key] = []
                return []
            }
            records = decoded
        }

        let now = Date()
        let retained = records.filter { $0.hasValidDomain && ($0.expires.map { $0 > now } ?? true) }
        cookieRecordCache[key] = retained
        if migratedFromDefaults {
            if saveLocked(retained, sourceKey: sourceKey) {
                defaults.removeObject(forKey: key)
            }
        } else if retained.count != records.count {
            saveLocked(retained, sourceKey: sourceKey)
        }
        return retained
    }
    @discardableResult
    private func saveLocked(_ records: [CookieRecord], sourceKey: String?) -> Bool {
        let key = cookieStorageKey(sourceKey)
        cookieRecordCache[key] = records
        if useKeychainForCookies {
            if records.isEmpty {
                let result = KeychainHelper.save("", account: key, operations: keychain)
                if result.isSuccess {
                    defaults.removeObject(forKey: key)
                }
                return result.isSuccess
            }
            guard let data = try? PropertyListEncoder().encode(records) else { return false }
            let result = KeychainHelper.save(data.base64EncodedString(), account: key, operations: keychain)
            if result.isSuccess {
                defaults.removeObject(forKey: key)
            }
            return result.isSuccess
        }
        if let data = try? PropertyListEncoder().encode(records) {
            defaults.set(data, forKey: key)
            return true
        }
        return false
    }
    private func mergeLocked(_ incoming: [CookieRecord], sourceKey: String?, fromScript: Bool) {
        var records = recordsLocked(sourceKey)
        for record in incoming {
            if fromScript && records.contains(where: { $0.identity == record.identity && $0.httpOnly }) { continue }
            records.removeAll { $0.identity == record.identity }
            if record.expires.map({ $0 > Date() }) ?? true { records.append(record) }
        }
        saveLocked(records, sourceKey: sourceKey)
    }

    private static func normalizedCookieURL(from urlString: String) -> URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        // Legado scripts frequently pass bare hosts (e.g. "fanqienovel.com") to cookie.getKey/removeCookie.
        guard !trimmed.hasPrefix("/"),
              !trimmed.contains("@"),
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: "https://" + trimmed),
              url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Legado 3.0 `cookie.getCookie` / `cookie.getKey` / `java.getCookie` reads all source-scoped
    /// cookies (including `HttpOnly` login sessions like Fanqie `sessionid`), preferring strict RFC
    /// matches and falling back to parent/child domain matches (e.g. `m.fanqienovel.com` ↔ `fanqienovel.com`).
    func getCookie(for urlString: String, sourceKey: String? = nil) -> String {
        guard let url = Self.normalizedCookieURL(from: urlString) else { return "" }
        return lock.withLock {
            let all = recordsLocked(sourceKey)
            let exact = all
                .filter { $0.matches(url) }
                .sorted { $0.path.count > $1.path.count }
            let related = all
                .filter { !$0.matches(url) && $0.matchesDomainHierarchy(url) }
                .sorted { $0.path.count > $1.path.count }
            var seenNames = Set<String>()
            var ordered: [CookieRecord] = []
            for record in exact + related {
                if seenNames.insert(record.name).inserted {
                    ordered.append(record)
                }
            }
            return ordered.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }
    }
    /// Strict RFC 6265 cookie header for automatic HTTP network transport (enforces Secure, Path, HostOnly).
    func requestCookieHeader(for urlString: String, sourceKey: String?) -> String {
        guard let url = Self.normalizedCookieURL(from: urlString) else { return "" }
        return lock.withLock {
            recordsLocked(sourceKey).filter { $0.matches(url) }
                .sorted { $0.path.count > $1.path.count }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }
    }
    func allCookies(sourceKey: String?) -> [HTTPCookie] {
        lock.withLock { recordsLocked(sourceKey).compactMap(\.cookie) }
    }

    func clearAllCookies(sourceKey: String?) {
        _ = lock.withLock { saveLocked([], sourceKey: sourceKey) }
        if self === LegadoRuntimeStore.shared,
           let key = sourceKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            Task { @MainActor in
                await LegadoBrowserRequest.removePersistentWebData(for: key)
            }
        }
    }

    func exportCookiesJSON(sourceKey: String?) -> String {
        let records = lock.withLock { recordsLocked(sourceKey) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    @discardableResult
    func importCookiesJSON(_ json: String, sourceKey: String?) -> Int {
        guard let data = json.data(using: .utf8) else { return 0 }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([CookieRecord].self, from: data) else {
            return 0
        }
        let now = Date()
        let valid = decoded.filter { $0.hasValidDomain && ($0.expires.map { $0 > now } ?? true) }
        guard !valid.isEmpty else { return 0 }
        lock.withLock { mergeLocked(valid, sourceKey: sourceKey, fromScript: false) }
        return valid.count
    }

    func setCookie(_ cookieString: String, for urlString: String, sourceKey: String? = nil) {
        guard let url = Self.normalizedCookieURL(from: urlString) else { return }
        let parts = cookieString.components(separatedBy: ";")
        let attributes: Set<String> = ["path", "domain", "secure", "httponly", "expires", "max-age", "samesite"]
        let hasAttributes = parts.dropFirst().contains { attributes.contains($0.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")[0].lowercased()) }
        let lines = hasAttributes ? [cookieString] : parts.map { $0 + "; Path=/" }
        let records = lines.flatMap { parseCookieLine($0, url: url, fromScript: true) }
        lock.withLock { mergeLocked(records, sourceKey: sourceKey, fromScript: true) }
    }
    func replaceCookie(_ cookieString: String, for urlString: String, sourceKey: String? = nil) {
        removeCookie(for: urlString, sourceKey: sourceKey)
        setCookie(cookieString, for: urlString, sourceKey: sourceKey)
    }
    func removeCookie(for urlString: String, sourceKey: String? = nil) {
        guard let url = Self.normalizedCookieURL(from: urlString) else { return }
        _ = lock.withLock {
            saveLocked(recordsLocked(sourceKey).filter { !$0.matches(url) && !$0.matchesDomainHierarchy(url) }, sourceKey: sourceKey)
        }
    }
    func getCookieValue(for urlString: String, key: String, sourceKey: String? = nil) -> String {
        for pair in getCookie(for: urlString, sourceKey: sourceKey).split(separator: ";") {
            let parts = pair.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 && parts[0] == key { return String(parts[1]) }
        }
        return ""
    }
    private static let setCookieSeparatorRegex = try? NSRegularExpression(pattern: #",(?=\s*[^\s;,=]+=)"#)

    func captureResponseCookies(from response: HTTPURLResponse, url: URL, sourceKey: String? = nil) {
        // Foundation combines multiple Set-Cookie fields. Split cookie boundaries, not the
        // comma in Expires=Wed, 01 Jan...; Foundation still parses each standard cookie.
        let raw = response.allHeaderFields.first { "\($0.key)".lowercased() == "set-cookie" }.map { "\($0.value)" } ?? ""
        let marked = Self.setCookieSeparatorRegex?.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "\n") ?? raw
        let incoming = marked.components(separatedBy: "\n").flatMap { parseCookieLine($0, url: url, fromScript: false) }
        lock.withLock { mergeLocked(incoming, sourceKey: sourceKey, fromScript: false) }
    }
    private func parseCookieLine(_ line: String, url: URL, fromScript: Bool) -> [CookieRecord] {
        var attributes: [String: String] = [:]
        for part in line.components(separatedBy: ";").dropFirst() {
            let pair = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if let key = pair.first { attributes[key.lowercased()] = pair.count > 1 ? String(pair[1]) : "" }
        }
        // Foundation can discard an invalid Unicode Domain and fall back to the origin host.
        if let domain = attributes["domain"], !Self.permitsDomainCookie(domain) { return [] }
        let now = Date()
        let requestPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        let directory = requestPath.lastIndex(of: "/").map { String(requestPath[..<$0]) } ?? ""
        let defaultPath = directory.isEmpty ? "/" : directory
        let path = attributes["path"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? defaultPath
        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": line], for: url).compactMap { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            guard let host = url.host?.lowercased(), host == domain || host.hasSuffix("." + domain) else { return nil }
            let expiry: Date?
            if let age = attributes["max-age"], let seconds = TimeInterval(age), seconds.isFinite {
                expiry = now.addingTimeInterval(max(-1, min(seconds, 315_360_000)))
            } else { expiry = cookie.expiresDate }
            let record = CookieRecord(name: cookie.name, value: cookie.value, domain: domain,
                path: path, hostOnly: attributes["domain"] == nil,
                secure: cookie.isSecure, httpOnly: !fromScript && cookie.isHTTPOnly, expires: expiry)
            return record.hasValidDomain ? record : nil
        }
    }

    /// Browser stores are ephemeral and seeded only with this source. Preserve HttpOnly
    /// metadata and remove cookies deleted in the browser, without flattening into JS text.
    func synchronizeBrowserCookies(_ cookies: [HTTPCookie], sourceKey: String) {
        let records = Self.browserCookieRecords(cookies)
        _ = lock.withLock { saveLocked(records.filter { $0.hasValidDomain && ($0.expires.map { $0 > Date() } ?? true) }, sourceKey: sourceKey) }
    }

    /// Merges browser login cookies (including `HttpOnly` session cookies like Fanqie `sessionid`)
    /// into this source's jar without wiping cookies for other domains or turning on automatic HTTP jar.
    func mergeBrowserCookies(_ cookies: [HTTPCookie], sourceKey: String) {
        let records = Self.browserCookieRecords(cookies)
            .filter { $0.hasValidDomain && ($0.expires.map { $0 > Date() } ?? true) }
        lock.withLock { mergeLocked(records, sourceKey: sourceKey, fromScript: false) }
    }

    private static func browserCookieRecords(_ cookies: [HTTPCookie]) -> [CookieRecord] {
        cookies.map { cookie in CookieRecord(name: cookie.name, value: cookie.value,
            domain: cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(),
            path: cookie.path, hostOnly: !cookie.domain.hasPrefix("."), secure: cookie.isSecure,
            httpOnly: cookie.isHTTPOnly, expires: cookie.expiresDate) }
    }

    // MARK: - Memory & Disk Cache

    func putMemory(key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        if memoryCache.count >= 512, memoryCache[key] == nil { memoryCache.removeAll(keepingCapacity: true) }
        memoryCache[key] = value
    }

    func getFromMemory(key: String) -> String {
        getFromMemoryOptional(key: key) ?? ""
    }

    func getFromMemoryOptional(key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return memoryCache[key]
    }

    func deleteMemory(key: String) {
        lock.lock()
        defer { lock.unlock() }
        memoryCache.removeValue(forKey: key)
    }

    private static let ttlMarker = "\u{1}exp:"
    private static let diskCacheFileExtension = "cache"

    private func diskCacheFileURL(forHash hash: String) -> URL {
        diskCacheDirectory.appendingPathComponent("\(hash).\(Self.diskCacheFileExtension)")
    }

    private func parseDiskCacheExpiry(fromPrefix data: Data) -> Int? {
        let markerBytes = Data(Self.ttlMarker.utf8)
        guard data.starts(with: markerBytes) else { return nil }
        let rest = data.dropFirst(markerBytes.count)
        guard let sepIndex = rest.firstIndex(of: 0x01) else { return nil }
        guard let epochStr = String(data: rest[..<sepIndex], encoding: .utf8) else { return nil }
        return Int(epochStr)
    }

    private func readDiskCacheExpiryHeader(at url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let prefixData = try? handle.read(upToCount: 40), !prefixData.isEmpty else { return nil }
        return parseDiskCacheExpiry(fromPrefix: prefixData)
    }

    private func pruneDiskCacheLocked() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: diskCacheDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        var entries: [(url: URL, size: Int, modifiedAt: Date)] = []
        var totalBytes = 0

        for url in urls where url.pathExtension == Self.diskCacheFileExtension {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            if let expiry = readDiskCacheExpiryHeader(at: url), nowEpoch >= expiry {
                try? fm.removeItem(at: url)
                continue
            }
            let size = values.fileSize ?? 0
            let modDate = values.contentModificationDate ?? .distantPast
            entries.append((url: url, size: size, modifiedAt: modDate))
            totalBytes += size
        }

        guard entries.count > maxDiskCacheFiles || totalBytes > maxDiskCacheTotalBytes else { return }

        entries.sort { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt < rhs.modifiedAt
            }
            return lhs.url.lastPathComponent < rhs.url.lastPathComponent
        }

        var remainingCount = entries.count
        for entry in entries {
            if remainingCount <= maxDiskCacheFiles && totalBytes <= maxDiskCacheTotalBytes {
                break
            }
            try? fm.removeItem(at: entry.url)
            remainingCount -= 1
            totalBytes -= entry.size
        }
    }

    /// `ttlSeconds <= 0` means no expiry. Expiring entries are stored as `\u{1}exp:<epoch>\u{1}<value>`.
    func putDiskCache(key: String, value: String, ttlSeconds: Int = 0) {
        lock.lock()
        defer { lock.unlock() }
        guard value.utf8.count <= maxDiskCacheEntryBytes else { return }

        let hash = normalizedKey(key)
        defaults.removeObject(forKey: Prefix.diskCache + hash)

        let stored = ttlSeconds > 0
            ? "\(Self.ttlMarker)\(Int(Date().timeIntervalSince1970) + ttlSeconds)\u{1}\(value)"
            : value
        let payload = Data(stored.utf8)

        do {
            try FileManager.default.createDirectory(at: diskCacheDirectory, withIntermediateDirectories: true)
            try payload.write(to: diskCacheFileURL(forHash: hash), options: .atomic)
        } catch {
            return
        }
        pruneDiskCacheLocked()
    }

    func getDiskCache(key: String) -> String {
        getDiskCacheOptional(key: key) ?? ""
    }

    func getDiskCacheOptional(key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let hash = normalizedKey(key)
        let legacyKey = Prefix.diskCache + hash
        let fileURL = diskCacheFileURL(forHash: hash)

        guard let data = try? Data(contentsOf: fileURL),
              let raw = String(data: data, encoding: .utf8) else {
            if defaults.object(forKey: legacyKey) != nil {
                defaults.removeObject(forKey: legacyKey)
            }
            return nil
        }

        if raw.hasPrefix(Self.ttlMarker) {
            let body = raw.dropFirst(Self.ttlMarker.count)
            if let sep = body.firstIndex(of: "\u{1}"), let expiry = Int(body[..<sep]) {
                if Int(Date().timeIntervalSince1970) >= expiry {
                    try? FileManager.default.removeItem(at: fileURL)
                    defaults.removeObject(forKey: legacyKey)
                    return nil
                }
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
                return String(body[body.index(after: sep)...])
            }
        }

        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return raw
    }

    func deleteDiskCache(key: String) {
        lock.lock()
        defer { lock.unlock() }
        let hash = normalizedKey(key)
        try? FileManager.default.removeItem(at: diskCacheFileURL(forHash: hash))
        defaults.removeObject(forKey: Prefix.diskCache + hash)
    }

    // MARK: - Helpers

    private func normalizedKey(_ raw: String) -> String {
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func cookieDomainKey(for urlString: String) -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host?.lowercased(), !host.isEmpty {
            return host
        }
        if let url = URL(string: "https://" + trimmed), let host = url.host?.lowercased(), !host.isEmpty {
            return host
        }
        return trimmed.lowercased()
    }


}

// MARK: - UI Bridge (Toast, Logs, WKWebView Browser Requests)

struct LegadoBrowserRequest: Identifiable, Sendable {
    let id: UUID
    let url: String
    let title: String
    let htmlContent: String?
    /// Book source whose cookies this browser session belongs to.
    var sourceKey: String? = nil
    var enabledCookieJar = false
    var store: LegadoRuntimeStore = .shared
}

struct LegadoBrowserResult: Sendable {
    let url: String
    let body: String
}

@Observable
@MainActor
final class LegadoUIBridge {
    static let shared = LegadoUIBridge()

    struct PendingSearchRequest: Identifiable, Equatable, Sendable {
        let id: UUID
        let keyword: String

        init(id: UUID = UUID(), keyword: String) {
            self.id = id
            self.keyword = keyword
        }
    }

    struct PendingLoginRequest: Identifiable, Equatable, Sendable {
        let id: UUID
        let sourceKey: String

        init(id: UUID = UUID(), sourceKey: String) {
            self.id = id
            self.sourceKey = sourceKey
        }
    }

    var toastMessage: String?
    var toastSourceKey: String?
    var suppressToastOverlayCount: Int = 0
    var suppressExploreCacheInvalidationCount: Int = 0
    var recentLogs: [String] = []
    var activeBrowserRequest: LegadoBrowserRequest?
    var activeVerificationRequest: LegadoVerificationCodeRequest?
    var pendingSearchRequest: PendingSearchRequest?
    var pendingLoginRequest: PendingLoginRequest?
    private(set) var exploreRefreshTokens: [String: UUID] = [:]
    private(set) var loginRefreshTokens: [String: UUID] = [:]

    func openSearch(keyword: String) {
        pendingSearchRequest = PendingSearchRequest(keyword: keyword.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func openLogin(sourceKey: String) {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingLoginRequest = PendingLoginRequest(sourceKey: trimmed)
    }

    func refreshExplore(sourceKey: String) {
        guard !sourceKey.isEmpty else { return }
        exploreRefreshTokens[sourceKey] = UUID()
        if suppressExploreCacheInvalidationCount == 0 {
            DiscoverExploreCache.shared.invalidate(sourceURL: sourceKey)
        }
    }

    func reLoginView(sourceKey: String) {
        guard !sourceKey.isEmpty else { return }
        loginRefreshTokens[sourceKey] = UUID()
    }

    private var toastDismissTask: Task<Void, Never>?
    private var browserCompletion: ((LegadoBrowserResult) -> Void)?
    private var activeBrowserRequestID: UUID?
    private var verificationCompletion: ((String) -> Void)?
    private var activeVerificationRequestID: UUID?

    func showToast(_ message: String, long: Bool = false, sourceKey: String? = nil) {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        toastSourceKey = sourceKey
        toastMessage = cleaned
        appendLog("[Toast] \(cleaned)")

        toastDismissTask?.cancel()
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(long ? 4.0 : 2.5))
            if !Task.isCancelled {
                toastMessage = nil
                toastSourceKey = nil
            }
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        toastMessage = nil
        toastSourceKey = nil
    }

    func appendLog(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentLogs.append(trimmed)
        if recentLogs.count > 120 {
            recentLogs.removeFirst(recentLogs.count - 120)
        }
        let lower = trimmed.lowercased()
        let level: AppDiagnosticLog.Level = {
            if lower.contains("error") || trimmed.contains("失败") || trimmed.contains("异常") || trimmed.contains("无法") {
                return .error
            }
            if lower.contains("warning") || trimmed.hasPrefix("[Toast]") {
                return .warn
            }
            return .debug
        }()
        AppDiagnosticLog.shared.log(level: level, category: .legado, trimmed)
    }

    func clearLogs() {
        recentLogs.removeAll()
    }

    @discardableResult
    func openBrowser(requestID: UUID = UUID(), url: String, title: String, htmlContent: String? = nil, sourceKey: String? = nil, enabledCookieJar: Bool = false, store: LegadoRuntimeStore = .shared, onComplete: ((LegadoBrowserResult) -> Void)? = nil) -> UUID {
        let previous = activeBrowserRequest
        let previousCompletion = browserCompletion
        browserCompletion = onComplete
        activeBrowserRequestID = requestID
        activeBrowserRequest = LegadoBrowserRequest(id: requestID, url: url, title: title, htmlContent: htmlContent, sourceKey: sourceKey, enabledCookieJar: enabledCookieJar, store: store)
        // Single-sheet presentation explicitly completes the superseded waiter now.
        previousCompletion?(LegadoBrowserResult(url: previous?.url ?? "", body: ""))
        return requestID
    }

    /// Cancels a pending await callback when its JS waiter times out.
    func cancelBrowserRequest(_ requestID: UUID) {
        finishBrowser(requestID: requestID, result: LegadoBrowserResult(url: activeBrowserRequest?.url ?? "", body: ""))
    }

    func isBrowserRequestActive(_ requestID: UUID) -> Bool { activeBrowserRequestID == requestID }

    func finishBrowser(requestID: UUID, result: LegadoBrowserResult) {
        guard activeBrowserRequestID == requestID else { return }
        let cb = browserCompletion
        browserCompletion = nil
        activeBrowserRequestID = nil
        activeBrowserRequest = nil
        cb?(result)
    }

    @discardableResult
    func requestVerificationCode(
        requestID: UUID = UUID(),
        imageURL: String,
        sourceName: String,
        sourceKey: String,
        baseUrl: String,
        sourceHeaderJSON: String?,
        enabledCookieJar: Bool,
        store: LegadoRuntimeStore = .shared,
        onComplete: @escaping (String) -> Void
    ) -> UUID {
        let previousCompletion = verificationCompletion
        verificationCompletion = onComplete
        activeVerificationRequestID = requestID
        activeVerificationRequest = LegadoVerificationCodeRequest(
            id: requestID,
            imageURL: imageURL,
            sourceName: sourceName,
            sourceKey: sourceKey,
            baseUrl: baseUrl,
            sourceHeaderJSON: sourceHeaderJSON,
            enabledCookieJar: enabledCookieJar,
            store: store
        )
        previousCompletion?("")
        return requestID
    }

    func cancelVerificationRequest(_ requestID: UUID) {
        finishVerification(requestID: requestID, code: "")
    }

    func finishVerification(requestID: UUID, code: String) {
        guard activeVerificationRequestID == requestID else { return }
        let cb = verificationCompletion
        verificationCompletion = nil
        activeVerificationRequestID = nil
        activeVerificationRequest = nil
        cb?(code)
    }
}
