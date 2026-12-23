import Foundation
import Observation

/// Multi-profile, multi-protocol AI Reading Companion store (OpenAI Chat, OpenAI Responses, Anthropic Claude, Gemini Native).
@Observable
@MainActor
final class AIReadingCompanionStore {
    static let shared = AIReadingCompanionStore()

    private enum Keys {
        static let legacyBaseURL = "ai.companion.baseURL"
        static let legacyModel = "ai.companion.model"
        static let legacyAPIKeyAccount = "ai.companion.apiKey"
        static let profilesJSON = "ai.companion.profiles.v2"
        static let legacyCredentialMigrationTarget = "ai.companion.legacyCredentialMigrationTarget.v1"
        static let activeProfileID = "ai.companion.activeProfileID"
        static let fastProfileID = "ai.companion.fastProfileID.v1"
        static let defaultMode = "ai.companion.defaultMode"
        static let persona = "ai.companion.persona.v1"
        static let activeCustomPersonaID = "ai.companion.activeCustomPersonaID.v1"
        static let customPersonasJSON = "ai.companion.customPersonas.v1"
        static let customCommandsJSON = "ai.companion.customCommands.v1"
        static let autoDigestReminderEnabled = "ai.companion.autoDigestReminderEnabled.v1"
        static let autoDigestChapterInterval = "ai.companion.autoDigestChapterInterval.v1"
        static let contextChapterCount = "ai.companion.contextChapterCount"
        static let customInstruction = "ai.companion.customInstruction"
    }

    private let defaults: UserDefaults
    let session: URLSession
    private let credentials: CredentialVault

    var profiles: [AICompanionProfile] = []
    var activeProfileID: String {
        didSet { defaults.set(activeProfileID, forKey: Keys.activeProfileID) }
    }
    /// Empty string means follow `activeProfileID` for lightweight tasks (inline lookup, digest, podcast).
    var fastProfileID: String {
        didSet { defaults.set(fastProfileID, forKey: Keys.fastProfileID) }
    }
    private var migrationFailures: [String: CredentialFailure] = [:]

    var defaultMode: AICompanionMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Keys.defaultMode) }
    }
    var persona: AICompanionPersona {
        didSet { defaults.set(persona.rawValue, forKey: Keys.persona) }
    }
    /// Non-empty ID selects a user-authored custom persona over built-in `persona`.
    var activeCustomPersonaID: String {
        didSet { defaults.set(activeCustomPersonaID, forKey: Keys.activeCustomPersonaID) }
    }
    var customPersonas: [AICompanionCustomPersona] = []
    var customCommands: [AICompanionCustomCommand] = []
    var autoDigestReminderEnabled: Bool {
        didSet { defaults.set(autoDigestReminderEnabled, forKey: Keys.autoDigestReminderEnabled) }
    }
    var autoDigestChapterInterval: Int {
        didSet {
            let clamped = min(max(autoDigestChapterInterval, 3), 20)
            if clamped != autoDigestChapterInterval {
                autoDigestChapterInterval = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.autoDigestChapterInterval)
        }
    }
    var contextChapterCount: Int {
        didSet {
            let clamped = min(max(contextChapterCount, 1), 8)
            if clamped != contextChapterCount {
                contextChapterCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.contextChapterCount)
        }
    }
    var customInstruction: String {
        didSet { defaults.set(customInstruction, forKey: Keys.customInstruction) }
    }

    // MARK: - Active Profile Computed Properties (Backward-Compatible)

    var activeProfile: AICompanionProfile {
        if let found = profiles.first(where: { $0.id == activeProfileID }) {
            return found
        }
        return profiles.first ?? AICompanionProfile(name: "默认 OpenAI", baseURL: "https://api.openai.com/v1", modelName: "gpt-4o-mini")
    }

    /// Resolved lightweight/fast profile; falls back to `activeProfile` if unset or unconfigured.
    var resolvedFastProfile: AICompanionProfile {
        if !fastProfileID.isEmpty,
           let candidate = profiles.first(where: { $0.id == fastProfileID }),
           isProfileConfigured(candidate) {
            return candidate
        }
        return activeProfile
    }

    var activeCustomPersona: AICompanionCustomPersona? {
        guard !activeCustomPersonaID.isEmpty else { return nil }
        return customPersonas.first(where: { $0.id == activeCustomPersonaID })
    }

    var effectivePersonaDisplayName: String {
        activeCustomPersona?.name ?? persona.displayName
    }

    var effectivePersonaDirective: String {
        let custom = activeCustomPersona?.directive.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? persona.promptDirective : custom
    }

    var activeProfileName: String {
        get { activeProfile.name }
        set { mutateActiveProfile { $0.name = newValue } }
    }

    var apiProtocol: AICompanionProtocol {
        get { activeProfile.apiProtocol }
        set { mutateActiveProfile { $0.apiProtocol = newValue } }
    }

    var baseURL: String {
        get { activeProfile.baseURL }
        set { mutateActiveProfile { $0.baseURL = newValue } }
    }

    var modelName: String {
        get { activeProfile.modelName }
        set { mutateActiveProfile { $0.modelName = newValue } }
    }

    var apiKey: String {
        get { apiKey(for: activeProfile.id) }
        set { setAPIKey(newValue, for: activeProfile.id, debounce: true) }
    }
    var credentialState: CredentialState { credentialState(for: activeProfile.id) }
    func credentialState(for profileID: String) -> CredentialState {
        if let error = migrationFailures[profileID] { return .failure(error) }
        return credentials.state(account: keychainAccount(for: profileID))
    }
    func flushCredentials() {
        for profile in profiles { credentials.flush(account: keychainAccount(for: profile.id)) }
    }
    func retryCredential() {
        let id = activeProfile.id
        credentials.retry(account: keychainAccount(for: id))
        if defaults.string(forKey: Keys.legacyCredentialMigrationTarget) == id {
            migrationFailures.removeValue(forKey: id)
            if credentials.state(account: Keys.legacyAPIKeyAccount).readFailure != nil {
                credentials.retry(account: Keys.legacyAPIKeyAccount)
            }
            migrateLegacyCredential(to: id)
        }
    }

    var isConfigured: Bool {
        isProfileConfigured(activeProfile)
    }

    func isProfileConfigured(_ profile: AICompanionProfile) -> Bool {
        !profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.session = session
        self.credentials = credentials
        self.activeProfileID = defaults.string(forKey: Keys.activeProfileID) ?? ""
        self.fastProfileID = defaults.string(forKey: Keys.fastProfileID) ?? ""
        self.activeCustomPersonaID = defaults.string(forKey: Keys.activeCustomPersonaID) ?? ""
        self.autoDigestReminderEnabled = defaults.object(forKey: Keys.autoDigestReminderEnabled) as? Bool ?? true
        let storedInterval = defaults.object(forKey: Keys.autoDigestChapterInterval) as? Int ?? 8
        self.autoDigestChapterInterval = min(max(storedInterval, 3), 20)

        if let rawMode = defaults.string(forKey: Keys.defaultMode),
           let parsedMode = AICompanionMode(rawValue: rawMode) {
            self.defaultMode = parsedMode
        } else {
            self.defaultMode = .recap
        }
        if let rawPersona = defaults.string(forKey: Keys.persona),
           let parsedPersona = AICompanionPersona(rawValue: rawPersona) {
            self.persona = parsedPersona
        } else {
            self.persona = .balanced
        }
        let storedCount = defaults.object(forKey: Keys.contextChapterCount) as? Int ?? 4
        self.contextChapterCount = min(max(storedCount, 1), 8)
        self.customInstruction = defaults.string(forKey: Keys.customInstruction) ?? ""

        if let data = defaults.data(forKey: Keys.customPersonasJSON),
           let decoded = try? JSONDecoder().decode([AICompanionCustomPersona].self, from: data) {
            self.customPersonas = decoded
        }
        if let data = defaults.data(forKey: Keys.customCommandsJSON),
           let decoded = try? JSONDecoder().decode([AICompanionCustomCommand].self, from: data) {
            self.customCommands = decoded
        }

        loadOrMigrateProfiles()
    }

    private func loadOrMigrateProfiles() {
        if let data = defaults.data(forKey: Keys.profilesJSON),
           let decoded = try? JSONDecoder().decode([AICompanionProfile].self, from: data),
           !decoded.isEmpty {
            self.profiles = decoded
        } else {
            let legacyBase = defaults.string(forKey: Keys.legacyBaseURL) ?? "https://api.openai.com/v1"
            let legacyModel = defaults.string(forKey: Keys.legacyModel) ?? "gpt-4o-mini"
            let initial = AICompanionProfile(
                id: "default",
                name: "默认 AI 接口",
                apiProtocol: .openAIChatCompletions,
                baseURL: legacyBase,
                modelName: legacyModel
            )
            self.profiles = [initial]
            defaults.set(initial.id, forKey: Keys.legacyCredentialMigrationTarget)
            persistProfiles()
        }
        if let target = defaults.string(forKey: Keys.legacyCredentialMigrationTarget) {
            if profiles.contains(where: { $0.id == target }) { migrateLegacyCredential(to: target) }
            else { completeLegacyCredentialMigration(for: target) }
        }

        for profile in profiles {
            _ = credentials.value(account: keychainAccount(for: profile.id))
        }

        if !profiles.contains(where: { $0.id == activeProfileID }), let first = profiles.first {
            activeProfileID = first.id
        }
    }

    private func keychainAccount(for profileID: String) -> String {
        "ai.companion.profile.\(profileID).apiKey"
    }
    private func migrateLegacyCredential(to profileID: String) {
        let targetAccount = keychainAccount(for: profileID)
        let targetState = credentials.state(account: targetAccount)
        // A failed target read is not proof of absence. Keep eligibility on disk
        // until a retry/restart can confirm whether copying is safe.
        if case .failure = targetState { return }
        guard targetState == .notFound else {
            completeLegacyCredentialMigration(for: profileID)
            return
        }
        let legacyKey = credentials.value(account: Keys.legacyAPIKeyAccount)
        if let error = credentials.state(account: Keys.legacyAPIKeyAccount).readFailure {
            migrationFailures[profileID] = error
            return
        }
        if !legacyKey.isEmpty {
            credentials.set(legacyKey, account: targetAccount, debounce: false)
            guard credentials.state(account: targetAccount) == .saved else { return }
        }
        completeLegacyCredentialMigration(for: profileID)
    }

    private func completeLegacyCredentialMigration(for profileID: String) {
        migrationFailures.removeValue(forKey: profileID)
        if defaults.string(forKey: Keys.legacyCredentialMigrationTarget) == profileID {
            defaults.removeObject(forKey: Keys.legacyCredentialMigrationTarget)
        }
    }

    func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Keys.profilesJSON)
        }
    }

    private func mutateActiveProfile(_ mutate: (inout AICompanionProfile) -> Void) {
        if let idx = profiles.firstIndex(where: { $0.id == activeProfileID }) {
            mutate(&profiles[idx])
            persistProfiles()
        } else if !profiles.isEmpty {
            activeProfileID = profiles[0].id
            mutate(&profiles[0])
            persistProfiles()
        }
    }

    // MARK: - Profile Management

    func apiKey(for profileID: String) -> String {
        credentials.value(account: keychainAccount(for: profileID))
    }

    func setAPIKey(_ value: String, for profileID: String, debounce: Bool = false) {
        // Explicit input (including clearing) takes ownership from legacy migration.
        completeLegacyCredentialMigration(for: profileID)
        credentials.set(value, account: keychainAccount(for: profileID), debounce: debounce)
    }

    func selectProfile(_ id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileID = id
    }

    @discardableResult
    func addProfile(
        name: String,
        apiProtocol: AICompanionProtocol = .openAIChatCompletions,
        baseURL: String = "https://api.openai.com/v1",
        modelName: String = "gpt-4o-mini",
        apiKey: String = ""
    ) -> AICompanionProfile {
        let profile = AICompanionProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "新 AI 配置 \(profiles.count + 1)" : name,
            apiProtocol: apiProtocol,
            baseURL: baseURL,
            modelName: modelName
        )
        profiles.append(profile)
        persistProfiles()
        if !apiKey.isEmpty {
            setAPIKey(apiKey, for: profile.id)
        }
        activeProfileID = profile.id
        return profile
    }

    func deleteProfile(_ id: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        completeLegacyCredentialMigration(for: id)
        credentials.delete(account: keychainAccount(for: id))
        if case .failure = credentials.state(account: keychainAccount(for: id)) { return }
        profiles.remove(at: idx)
        migrationFailures.removeValue(forKey: id)
        if profiles.isEmpty {
            let fallback = AICompanionProfile(name: "默认 OpenAI", baseURL: "https://api.openai.com/v1", modelName: "gpt-4o-mini")
            profiles = [fallback]
        }
        if activeProfileID == id || !profiles.contains(where: { $0.id == activeProfileID }) {
            activeProfileID = profiles[0].id
        }
        if fastProfileID == id {
            fastProfileID = ""
        }
        persistProfiles()
    }

    // MARK: - Custom Personas & Quick Commands

    func selectBuiltInPersona(_ preset: AICompanionPersona) {
        persona = preset
        activeCustomPersonaID = ""
    }

    func selectCustomPersona(_ id: String) {
        guard customPersonas.contains(where: { $0.id == id }) else { return }
        activeCustomPersonaID = id
    }

    @discardableResult
    func saveCustomPersona(_ item: AICompanionCustomPersona) -> AICompanionCustomPersona {
        let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDirective = item.directive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanDirective.isEmpty else { return item }
        var normalized = item
        normalized.name = String(cleanName.prefix(16))
        normalized.directive = String(cleanDirective.prefix(400))
        if let idx = customPersonas.firstIndex(where: { $0.id == normalized.id }) {
            customPersonas[idx] = normalized
        } else {
            customPersonas.append(normalized)
        }
        persistCustomPersonas()
        return normalized
    }

    func deleteCustomPersona(_ id: String) {
        customPersonas.removeAll { $0.id == id }
        if activeCustomPersonaID == id {
            activeCustomPersonaID = ""
        }
        persistCustomPersonas()
    }

    @discardableResult
    func saveCustomCommand(_ item: AICompanionCustomCommand) -> AICompanionCustomCommand {
        let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanPrompt.isEmpty else { return item }
        var normalized = item
        normalized.title = String(cleanTitle.prefix(14))
        normalized.prompt = String(cleanPrompt.prefix(320))
        if let idx = customCommands.firstIndex(where: { $0.id == normalized.id }) {
            customCommands[idx] = normalized
        } else {
            customCommands.append(normalized)
        }
        persistCustomCommands()
        return normalized
    }

    func deleteCustomCommand(_ id: String) {
        customCommands.removeAll { $0.id == id }
        persistCustomCommands()
    }

    private func persistCustomPersonas() {
        if let data = try? JSONEncoder().encode(customPersonas) {
            defaults.set(data, forKey: Keys.customPersonasJSON)
        }
    }

    private func persistCustomCommands() {
        if let data = try? JSONEncoder().encode(customCommands) {
            defaults.set(data, forKey: Keys.customCommandsJSON)
        }
    }
}
