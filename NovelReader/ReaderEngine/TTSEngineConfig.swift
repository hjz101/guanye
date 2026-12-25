import Foundation
import Observation

struct TTSEngineConfigSnapshot: Sendable {
    let activeEngine: TTSEngineKind
    var edgeVoiceID: String
    let openAIBaseURL: String
    let openAIAPIKey: String
    let openAIModel: String
    var openAIVoice: String
    let openAIResponseFormat: String
    var customHTTP: CustomHTTPTTSConfig
    let autoFallbackToSystem: Bool
    var credentialFailure: CredentialFailure? = nil
    /// Splits each paragraph into narration and quoted dialogue, spoken with different voices.
    var dualVoiceEnabled: Bool = false
    /// Dialogue voice per engine. Empty falls back to the narration voice, so enabling the switch
    /// before choosing a second voice still speaks instead of going silent.
    var systemDialogueVoiceID: String = ""
    var edgeDialogueVoiceID: String = ""
    var openAIDialogueVoice: String = ""
    /// Applied on top of the user's speed, for dialogue only. 1.0 = same pace as narration.
    var dialogueRateScale: Double = 1.0
    /// `customHTTP` is a single template with one `voiceName`, so it has no second voice to switch to.
    var canSplitVoices: Bool { dualVoiceEnabled && activeEngine != .customHTTP }
}

extension TTSEngineConfigSnapshot {
    /// The same snapshot with the voice a `role` should use. Narration returns `self` unchanged so
    /// the existing path — cache key, request body, preview — stays byte-identical.
    func voice(for role: TTSDialogueRole) -> TTSEngineConfigSnapshot {
        guard role == .dialogue, canSplitVoices else { return self }
        var copy = self
        switch activeEngine {
        case .system, .customHTTP:
            // `systemDialogueVoiceID` is read by the player, which owns `AVSpeechSynthesisVoice`.
            break
        case .edgeTTS:
            if !edgeDialogueVoiceID.isEmpty { copy.edgeVoiceID = edgeDialogueVoiceID }
        case .openAICompat:
            if !openAIDialogueVoice.isEmpty { copy.openAIVoice = openAIDialogueVoice }
        }
        return copy
    }

    /// Speed multiplier for a segment; the dialogue scale never applies to narration.
    func rate(for role: TTSDialogueRole, base: Double) -> Double {
        guard role == .dialogue, canSplitVoices else { return base }
        return min(max(base * dialogueRateScale, 0.5), 2.0)
    }
}

@Observable
@MainActor
final class TTSEngineConfigStore {
    private enum Keys {
        static let activeEngine = "tts.engine.active"
        static let edgeVoiceID = "tts.engine.edgeVoiceID"
        static let openAIBaseURL = "tts.engine.openai.baseURL"
        static let openAIModel = "tts.engine.openai.model"
        static let openAIVoice = "tts.engine.openai.voice"
        static let openAIFormat = "tts.engine.openai.format"
        static let customHTTPJSON = "tts.engine.customHTTP"
        static let customHTTPProfilesJSON = "tts.engine.customHTTP.profiles"
        static let customHTTPSelectedID = "tts.engine.customHTTP.selectedID"
        static let autoFallback = "tts.engine.autoFallback"
        static let apiKeyAccount = "ai.tts.openai.apiKey"
        static let dualVoiceEnabled = "tts.engine.dualVoice.enabled"
        static let systemDialogueVoiceID = "tts.engine.dualVoice.systemVoiceID"
        static let edgeDialogueVoiceID = "tts.engine.dualVoice.edgeVoiceID"
        static let openAIDialogueVoice = "tts.engine.dualVoice.openAIVoice"
        static let dialogueRateScale = "tts.engine.dualVoice.rateScale"
    }

    private let defaults: UserDefaults
    private let credentials: CredentialVault

    var activeEngine: TTSEngineKind {
        didSet { defaults.set(activeEngine.rawValue, forKey: Keys.activeEngine) }
    }

    var edgeVoiceID: String {
        didSet { defaults.set(edgeVoiceID, forKey: Keys.edgeVoiceID) }
    }

    var openAIBaseURL: String {
        didSet { defaults.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }

    var openAIAPIKey: String {
        get { credentials.value(account: Keys.apiKeyAccount) }
        set { credentials.set(newValue, account: Keys.apiKeyAccount) }
    }
    var credentialState: CredentialState { credentials.state(account: Keys.apiKeyAccount) }
    func retryCredential() { credentials.retry(account: Keys.apiKeyAccount) }
    func flushCredentials() { credentials.flush(account: Keys.apiKeyAccount) }

    var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: Keys.openAIModel) }
    }

    var openAIVoice: String {
        didSet { defaults.set(openAIVoice, forKey: Keys.openAIVoice) }
    }

    var openAIResponseFormat: String {
        didSet { defaults.set(openAIResponseFormat, forKey: Keys.openAIFormat) }
    }

    private static func customHTTPHeaderKeychainAccount(for id: UUID) -> String {
        "tts.customHTTP.headers.\(id.uuidString)"
    }

    private func strippedForDefaults(_ config: CustomHTTPTTSConfig) -> CustomHTTPTTSConfig {
        guard defaults === UserDefaults.standard else { return config }
        let trimmed = config.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = KeychainHelper.save(trimmed, account: Self.customHTTPHeaderKeychainAccount(for: config.id))
        var copy = config
        copy.headersJSON = ""
        return copy
    }

    private static func hydratedFromKeychain(_ config: CustomHTTPTTSConfig, defaults: UserDefaults) -> CustomHTTPTTSConfig {
        guard defaults === UserDefaults.standard else { return config }
        var copy = config
        let account = customHTTPHeaderKeychainAccount(for: config.id)
        let stored = KeychainHelper.read(account: account).stringValue
        if !stored.isEmpty {
            copy.headersJSON = stored
        } else if !copy.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = KeychainHelper.save(copy.headersJSON, account: account)
        }
        return copy
    }

    var customHTTP: CustomHTTPTTSConfig {
        didSet {
            if let data = try? JSONEncoder().encode(strippedForDefaults(customHTTP)) {
                defaults.set(data, forKey: Keys.customHTTPJSON)
            }
        }
    }

    /// Multiple saved custom HTTP audio endpoints that can coexist and be switched freely.
    var savedCustomHTTPProfiles: [CustomHTTPTTSConfig] {
        didSet {
            let safeProfiles = savedCustomHTTPProfiles.map { strippedForDefaults($0) }
            if let data = try? JSONEncoder().encode(safeProfiles) {
                defaults.set(data, forKey: Keys.customHTTPProfilesJSON)
            }
        }
    }

    var selectedCustomHTTPProfileID: UUID? {
        didSet {
            if let id = selectedCustomHTTPProfileID {
                defaults.set(id.uuidString, forKey: Keys.customHTTPSelectedID)
            } else {
                defaults.removeObject(forKey: Keys.customHTTPSelectedID)
            }
        }
    }

    var autoFallbackToSystem: Bool {
        didSet { defaults.set(autoFallbackToSystem, forKey: Keys.autoFallback) }
    }

    // MARK: - Dual Voice (narration vs quoted dialogue)

    var dualVoiceEnabled: Bool {
        didSet {
            defaults.set(dualVoiceEnabled, forKey: Keys.dualVoiceEnabled)
            onDualVoiceChange?()
        }
    }

    var systemDialogueVoiceID: String {
        didSet {
            defaults.set(systemDialogueVoiceID, forKey: Keys.systemDialogueVoiceID)
            onDualVoiceChange?()
        }
    }

    var edgeDialogueVoiceID: String {
        didSet {
            defaults.set(edgeDialogueVoiceID, forKey: Keys.edgeDialogueVoiceID)
            onDualVoiceChange?()
        }
    }

    var openAIDialogueVoice: String {
        didSet {
            defaults.set(openAIDialogueVoice, forKey: Keys.openAIDialogueVoice)
            onDualVoiceChange?()
        }
    }

    var dialogueRateScale: Double {
        didSet {
            let clamped = min(max(dialogueRateScale, 0.5), 2.0)
            if clamped != dialogueRateScale {
                dialogueRateScale = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.dialogueRateScale)
            onDualVoiceChange?()
        }
    }

    /// The player restarts the current paragraph after a voice change, the same way an engine
    /// switch does. Assigned by `TTSPlayer` at construction.
    @ObservationIgnored var onDualVoiceChange: (() -> Void)?

    /// Runtime list of online Edge voices (starts with curated built-ins, can be refreshed online).
    var edgeVoices: [EdgeVoicePreset] = EdgeVoicePreset.builtInChinese

    init(defaults: UserDefaults = .standard, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.credentials = credentials
        self.activeEngine = TTSEngineKind(rawValue: defaults.string(forKey: Keys.activeEngine) ?? "") ?? .system
        self.edgeVoiceID = defaults.string(forKey: Keys.edgeVoiceID) ?? EdgeVoicePreset.builtInChinese[0].id
        self.openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? "https://api.openai.com/v1"
        self.openAIModel = defaults.string(forKey: Keys.openAIModel) ?? "gpt-4o-mini-tts"
        self.openAIVoice = defaults.string(forKey: Keys.openAIVoice) ?? "nova"
        self.openAIResponseFormat = defaults.string(forKey: Keys.openAIFormat) ?? "mp3"
        var loadedCustom: CustomHTTPTTSConfig
        if let data = defaults.data(forKey: Keys.customHTTPJSON),
           let decoded = try? JSONDecoder().decode(CustomHTTPTTSConfig.self, from: data) {
            loadedCustom = decoded
        } else {
            loadedCustom = CustomHTTPTTSConfig()
        }
        var loadedProfiles: [CustomHTTPTTSConfig] = []
        var loadedSelID: UUID? = nil
        var migratedLegacySingle = false
        if let profilesData = defaults.data(forKey: Keys.customHTTPProfilesJSON),
           let decodedProfiles = try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: profilesData) {
            loadedProfiles = decodedProfiles
            if let rawSel = defaults.string(forKey: Keys.customHTTPSelectedID),
               let selID = UUID(uuidString: rawSel),
               decodedProfiles.contains(where: { $0.id == selID }) {
                loadedSelID = selID
            }
        } else if !loadedCustom.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            loadedProfiles = [loadedCustom]
            loadedSelID = loadedCustom.id
            migratedLegacySingle = true
        }
        let hydratedCustom = Self.hydratedFromKeychain(loadedCustom, defaults: defaults)
        let hydratedProfiles = loadedProfiles.map { Self.hydratedFromKeychain($0, defaults: defaults) }
        self.customHTTP = hydratedCustom
        self.savedCustomHTTPProfiles = hydratedProfiles
        self.selectedCustomHTTPProfileID = loadedSelID
        if migratedLegacySingle {
            let safeList = hydratedProfiles.map { config -> CustomHTTPTTSConfig in
                guard defaults === UserDefaults.standard else { return config }
                var copy = config
                copy.headersJSON = ""
                return copy
            }
            if let data = try? JSONEncoder().encode(safeList) {
                defaults.set(data, forKey: Keys.customHTTPProfilesJSON)
            }
            defaults.set(hydratedCustom.id.uuidString, forKey: Keys.customHTTPSelectedID)
        }
        if defaults.object(forKey: Keys.autoFallback) == nil {
            self.autoFallbackToSystem = true
        } else {
            self.autoFallbackToSystem = defaults.bool(forKey: Keys.autoFallback)
        }
        self.dualVoiceEnabled = defaults.bool(forKey: Keys.dualVoiceEnabled)
        self.systemDialogueVoiceID = defaults.string(forKey: Keys.systemDialogueVoiceID) ?? ""
        self.edgeDialogueVoiceID = defaults.string(forKey: Keys.edgeDialogueVoiceID) ?? ""
        self.openAIDialogueVoice = defaults.string(forKey: Keys.openAIDialogueVoice) ?? ""
        let storedScale = defaults.object(forKey: Keys.dialogueRateScale) as? Double ?? 1.0
        self.dialogueRateScale = min(max(storedScale, 0.5), 2.0)
    }

    var snapshot: TTSEngineConfigSnapshot {
        snapshot(forEngine: nil)
    }

    func snapshot(forEngine engineOverride: TTSEngineKind?) -> TTSEngineConfigSnapshot {
        TTSEngineConfigSnapshot(
            activeEngine: engineOverride ?? activeEngine,
            edgeVoiceID: edgeVoiceID,
            openAIBaseURL: openAIBaseURL,
            openAIAPIKey: openAIAPIKey,
            openAIModel: openAIModel,
            openAIVoice: openAIVoice,
            openAIResponseFormat: openAIResponseFormat,
            customHTTP: customHTTP,
            autoFallbackToSystem: autoFallbackToSystem,
            credentialFailure: credentialState.readFailure,
            dualVoiceEnabled: dualVoiceEnabled,
            systemDialogueVoiceID: systemDialogueVoiceID,
            edgeDialogueVoiceID: edgeDialogueVoiceID,
            openAIDialogueVoice: openAIDialogueVoice,
            dialogueRateScale: dialogueRateScale
        )
    }

    func voiceShortLabel(for engine: TTSEngineKind) -> String {
        switch engine {
        case .system:
            return "系统"
        case .edgeTTS:
            if let preset = edgeVoices.first(where: { $0.id == edgeVoiceID }) {
                return "Edge · \(preset.displayName)"
            }
            return "Edge"
        case .openAICompat:
            let tail = openAIVoice.components(separatedBy: ":").last ?? openAIVoice
            let clean = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "AI 语音" : "AI · \(clean)"
        case .customHTTP:
            let name = customHTTP.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "自定义接口" : name
        }
    }

    var activeVoiceShortLabel: String {
        voiceShortLabel(for: activeEngine)
    }

    func applyOpenAIPreset(_ preset: OpenAITTSPreset) {
        openAIBaseURL = preset.baseURL
        openAIModel = preset.model
        openAIVoice = preset.voice
    }

    // MARK: - Multi-Profile Custom HTTP Audio Endpoints

    var selectedCustomHTTPProfile: CustomHTTPTTSConfig? {
        guard let id = selectedCustomHTTPProfileID else { return nil }
        return savedCustomHTTPProfiles.first(where: { $0.id == id })
    }

    var hasUnsavedCustomHTTPChanges: Bool {
        let trimmedURL = customHTTP.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return false }
        guard let selected = selectedCustomHTTPProfile else { return true }
        return !selected.hasSameParameters(as: customHTTP)
    }

    /// Saves the active custom HTTP editor config: updates the selected saved profile in place,
    /// or appends a new saved profile when editing a new draft.
    @discardableResult
    func saveCurrentCustomHTTPProfile() -> (profile: CustomHTTPTTSConfig, isNew: Bool)? {
        let normalized = normalizedCustomHTTP(customHTTP)
        guard !normalized.urlTemplate.isEmpty else { return nil }

        if let selID = selectedCustomHTTPProfileID,
           let idx = savedCustomHTTPProfiles.firstIndex(where: { $0.id == selID }) {
            var updated = normalized
            updated.id = selID
            savedCustomHTTPProfiles[idx] = updated
            customHTTP = updated
            return (updated, false)
        }

        var created = normalized
        created.id = UUID()
        savedCustomHTTPProfiles.append(created)
        selectedCustomHTTPProfileID = created.id
        customHTTP = created
        return (created, true)
    }

    /// Saves a duplicate copy of the current custom HTTP config as an independent new profile.
    @discardableResult
    func saveCurrentCustomHTTPAsNewProfile() -> CustomHTTPTTSConfig? {
        var created = normalizedCustomHTTP(customHTTP)
        guard !created.urlTemplate.isEmpty else { return nil }

        created.id = UUID()
        created.name = uniqueProfileName(basedOn: created.name)
        savedCustomHTTPProfiles.append(created)
        selectedCustomHTTPProfileID = created.id
        customHTTP = created
        return created
    }

    func selectCustomHTTPProfile(_ profile: CustomHTTPTTSConfig) {
        selectedCustomHTTPProfileID = profile.id
        customHTTP = profile
    }

    func createNewCustomHTTPDraft() {
        selectedCustomHTTPProfileID = nil
        customHTTP = CustomHTTPTTSConfig()
    }

    func deleteCustomHTTPProfile(id: UUID) {
        guard let idx = savedCustomHTTPProfiles.firstIndex(where: { $0.id == id }) else { return }
        let removed = savedCustomHTTPProfiles.remove(at: idx)
        if defaults === UserDefaults.standard {
            _ = KeychainHelper.save("", account: Self.customHTTPHeaderKeychainAccount(for: removed.id))
            LegadoRuntimeStore.shared.purgeAllData(forSourceKey: removed.effectiveSourceKey)
            QingYuePersistentStore.shared.removeLoginInfo(sourceKey: removed.effectiveSourceKey)
        }
        if selectedCustomHTTPProfileID == id {
            if let fallback = savedCustomHTTPProfiles.first {
                selectCustomHTTPProfile(fallback)
            } else {
                selectedCustomHTTPProfileID = nil
                customHTTP = CustomHTTPTTSConfig()
            }
        }
    }

    /// Imports one or multiple Legado `httpTTS` JSON entries into `savedCustomHTTPProfiles`
    /// without overwriting unrelated existing profiles, and activates the first imported profile.
    @discardableResult
    func importLegadoHttpTTSProfiles(_ raw: String) -> [CustomHTTPTTSConfig] {
        let parsedList = CustomHTTPTTSConfig.parseLegadoHttpTTSList(raw)
        return importParsedLegadoHttpTTSProfiles(parsedList)
    }

    /// Batch-commits pre-parsed `httpTTS` profiles with a single `UserDefaults` write and O(N) dedup.
    @discardableResult
    func importParsedLegadoHttpTTSProfiles(_ rawList: [CustomHTTPTTSConfig]) -> [CustomHTTPTTSConfig] {
        let parsedList = rawList.map(normalizedCustomHTTP(_:))
        guard !parsedList.isEmpty else { return [] }

        var profiles = savedCustomHTTPProfiles
        var indexByKey: [String: Int] = Dictionary(
            profiles.enumerated().map { ("\($0.element.name)\0\($0.element.urlTemplate)", $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        var imported: [CustomHTTPTTSConfig] = []
        imported.reserveCapacity(parsedList.count)
        for item in parsedList {
            let key = "\(item.name)\0\(item.urlTemplate)"
            if let existingIdx = indexByKey[key] {
                var updated = item
                updated.id = profiles[existingIdx].id
                profiles[existingIdx] = updated
                imported.append(updated)
            } else {
                var fresh = item
                fresh.id = UUID()
                indexByKey[key] = profiles.count
                profiles.append(fresh)
                imported.append(fresh)
            }
        }

        savedCustomHTTPProfiles = profiles
        if let first = imported.first {
            selectCustomHTTPProfile(first)
        }
        return imported
    }

    private func normalizedCustomHTTP(_ raw: CustomHTTPTTSConfig) -> CustomHTTPTTSConfig {
        var out = raw
        out.urlTemplate = raw.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            let host = URL(string: out.urlTemplate)?.host ?? ""
            out.name = host.isEmpty ? "自定义语音接口" : host
        } else {
            out.name = trimmedName
        }
        let m = raw.method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        out.method = m.isEmpty ? "POST" : m
        return out
    }

    private func uniqueProfileName(basedOn base: String) -> String {
        let existingNames = Set(savedCustomHTTPProfiles.map(\.name))
        if !existingNames.contains(base) { return base }
        var n = 2
        while existingNames.contains("\(base) (\(n))") {
            n += 1
        }
        return "\(base) (\(n))"
    }
}
