import Foundation
import Observation

enum AmbientSoundKind: String, Codable, CaseIterable, Hashable, Sendable {
    case builtInNightRain
    case builtInFireplace
    case builtInOceanWave
    case builtInBreezeLeaves
    case customAudio

    var isBuiltIn: Bool {
        self != .customAudio
    }

    var systemImage: String {
        switch self {
        case .builtInNightRain: return "cloud.rain.fill"
        case .builtInFireplace: return "flame.fill"
        case .builtInOceanWave: return "water.waves"
        case .builtInBreezeLeaves: return "wind"
        case .customAudio: return "waveform.circle.fill"
        }
    }

    var badgeTitle: String {
        isBuiltIn ? "内置" : "自定义"
    }
}

struct AmbientSoundItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var subtitle: String
    var kind: AmbientSoundKind
    /// Relative filename inside `AmbientSoundStore.directoryURL` (used for `.customAudio`).
    var audioFilename: String?
    var isBuiltIn: Bool
    var createdAt: Date

    static let builtInNightRainID = "builtin.ambient.nightRain"
    static let builtInFireplaceID = "builtin.ambient.fireplace"
    static let builtInOceanWaveID = "builtin.ambient.oceanWave"
    static let builtInBreezeLeavesID = "builtin.ambient.breezeLeaves"

    static let builtInItems: [AmbientSoundItem] = [
        AmbientSoundItem(
            id: builtInNightRainID,
            name: "听雨书斋",
            subtitle: "绵密夜雨 · 静心伴读",
            kind: .builtInNightRain,
            audioFilename: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        AmbientSoundItem(
            id: builtInFireplaceID,
            name: "松木炉火",
            subtitle: "暖炉微燃 · 深夜围炉",
            kind: .builtInFireplace,
            audioFilename: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        AmbientSoundItem(
            id: builtInOceanWaveID,
            name: "远洋海浪",
            subtitle: "潮汐呼吸 · 舒缓节律",
            kind: .builtInOceanWave,
            audioFilename: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        ),
        AmbientSoundItem(
            id: builtInBreezeLeavesID,
            name: "竹林清风",
            subtitle: "林间轻风 · 古卷雅室",
            kind: .builtInBreezeLeaves,
            audioFilename: nil,
            isBuiltIn: true,
            createdAt: .distantPast
        )
    ]
}

/// Manages built-in offline soundscapes, user-imported looping audio tracks,
/// master toggle/volume, and `.qtheme` theme-pack ambient bindings.
@Observable
@MainActor
final class AmbientSoundStore {
    static let shared = AmbientSoundStore()
    nonisolated static let allowedAudioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "caf", "aiff"]
    nonisolated static let maxSingleAudioBytes: Int = 20 * 1024 * 1024 // 20 MB

    private enum Keys {
        static let isEnabled = "ambient.sound.enabled"
        static let volume = "ambient.sound.volume"
        static let selectedSoundID = "ambient.sound.selectedID"
        static let customItems = "ambient.sound.customItems.v1"
        static let themeBindings = "ambient.sound.themeBindings.v1"
        static let secondarySoundID = "ambient.sound.secondaryID.v1"
        static let secondaryVolume = "ambient.sound.secondaryVolume.v1"
        static let duckDuringTTS = "ambient.sound.duckDuringTTS.v1"
    }

    private let defaults: UserDefaults
    private let fileManager: FileManager
    let directoryURL: URL

    /// Master switch. Theme switching never toggles this automatically so audio never surprises the user.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    /// Output volume in `[0.05, 1.0]` (defaults to gentle `0.28` underlay level).
    var volume: Double {
        didSet {
            let clamped = min(max(volume, 0.05), 1.0)
            if abs(clamped - volume) > 0.0001 {
                volume = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.volume)
        }
    }

    var selectedSoundID: String {
        didSet { defaults.set(selectedSoundID, forKey: Keys.selectedSoundID) }
    }

    /// Optional second overlay ambient track for dual-track mixing (e.g. night rain + fireplace).
    var secondarySoundID: String? {
        didSet {
            if let secondarySoundID, !secondarySoundID.isEmpty {
                defaults.set(secondarySoundID, forKey: Keys.secondarySoundID)
            } else {
                defaults.removeObject(forKey: Keys.secondarySoundID)
            }
        }
    }

    var secondaryVolume: Double {
        didSet {
            let clamped = min(max(secondaryVolume, 0.05), 1.0)
            if abs(clamped - secondaryVolume) > 0.0001 {
                secondaryVolume = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.secondaryVolume)
        }
    }

    /// Softens ambient soundscapes automatically when TTS / audiobook is actively speaking.
    var duckDuringTTS: Bool {
        didSet { defaults.set(duckDuringTTS, forKey: Keys.duckDuringTTS) }
    }

    private(set) var customItems: [AmbientSoundItem] = []
    private(set) var themeBindings: [String: String] = [:]

    var allItems: [AmbientSoundItem] {
        AmbientSoundItem.builtInItems + customItems
    }

    init(
        defaults: UserDefaults = .standard,
        directoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.defaults = defaults
        self.fileManager = fileManager
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.directoryURL = appSupport.appendingPathComponent("AmbientSounds", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)

        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        let storedVolume = defaults.object(forKey: Keys.volume) as? Double ?? 0.28
        self.volume = min(max(storedVolume, 0.05), 1.0)
        self.selectedSoundID = defaults.string(forKey: Keys.selectedSoundID) ?? AmbientSoundItem.builtInNightRainID
        self.secondarySoundID = defaults.string(forKey: Keys.secondarySoundID)
        let storedSecondaryVol = defaults.object(forKey: Keys.secondaryVolume) as? Double ?? 0.22
        self.secondaryVolume = min(max(storedSecondaryVol, 0.05), 1.0)
        self.duckDuringTTS = defaults.object(forKey: Keys.duckDuringTTS) as? Bool ?? true

        if let data = defaults.data(forKey: Keys.customItems),
           let decoded = try? JSONDecoder().decode([AmbientSoundItem].self, from: data) {
            self.customItems = decoded
        }
        if let bindData = defaults.data(forKey: Keys.themeBindings),
           let decodedBindings = try? JSONDecoder().decode([String: String].self, from: bindData) {
            self.themeBindings = decodedBindings
        }
    }

    func item(forID id: String) -> AmbientSoundItem? {
        allItems.first(where: { $0.id == id })
    }

    func boundSoundID(forThemePackID packID: String) -> String? {
        themeBindings[packID]
    }

    func bindSound(_ soundID: String?, forThemePackID packID: String) {
        if let soundID, !soundID.isEmpty, item(forID: soundID) != nil {
            themeBindings[packID] = soundID
        } else {
            themeBindings.removeValue(forKey: packID)
        }
        persistThemeBindings()
    }

    /// Resolves the active sound track: uses a theme-bound sound if the active theme specifies one,
    /// otherwise uses the user's manually selected sound.
    func resolvedSound(forThemePackID packID: String?) -> AmbientSoundItem {
        if let packID,
           let boundID = themeBindings[packID],
           let bound = item(forID: boundID) {
            return bound
        }
        return item(forID: selectedSoundID) ?? AmbientSoundItem.builtInItems[0]
    }

    func isUsingThemeBoundSound(forThemePackID packID: String?) -> Bool {
        guard let packID, let boundID = themeBindings[packID] else { return false }
        return item(forID: boundID) != nil
    }

    func audioFileURL(for item: AmbientSoundItem) -> URL? {
        guard !item.isBuiltIn, let filename = item.audioFilename, !filename.isEmpty else { return nil }
        guard !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              !filename.contains("\0"),
              URL(fileURLWithPath: filename).lastPathComponent == filename else {
            return nil
        }
        let basePath = directoryURL.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = directoryURL.appendingPathComponent(filename)
        let resolvedPath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolvedPath.hasPrefix(basePath + "/"), fileManager.fileExists(atPath: candidate.path) else {
            return nil
        }
        return candidate
    }

    @discardableResult
    func importAudio(from sourceURL: URL, displayName: String? = nil) throws -> AmbientSoundItem {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        guard Self.allowedAudioExtensions.contains(ext) else {
            throw NSError(
                domain: "AmbientSoundStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "仅支持 MP3 / M4A / WAV / AAC / CAF 音频文件"]
            )
        }

        let size = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, size <= Self.maxSingleAudioBytes else {
            throw NSError(
                domain: "AmbientSoundStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "环境音文件需小于 20 MB"]
            )
        }

        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let filename = "ambient_\(UUID().uuidString).\(ext)"
        let dest = directoryURL.appendingPathComponent(filename)
        let data = try Data(contentsOf: sourceURL)
        try data.write(to: dest, options: .atomic)

        let rawName = (displayName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? sourceURL.deletingPathExtension().lastPathComponent
        let cleanName = rawName.isEmpty ? "自定义环境音" : rawName

        let item = AmbientSoundItem(
            id: "custom.ambient.\(UUID().uuidString)",
            name: cleanName,
            subtitle: "自定义导入 · \(ext.uppercased())",
            kind: .customAudio,
            audioFilename: filename,
            isBuiltIn: false,
            createdAt: Date()
        )
        customItems.insert(item, at: 0)
        persistCustomItems()
        return item
    }

    func deleteCustomSound(_ item: AmbientSoundItem) {
        guard !item.isBuiltIn else { return }
        if let url = audioFileURL(for: item) {
            try? fileManager.removeItem(at: url)
        }
        customItems.removeAll { $0.id == item.id }
        persistCustomItems()

        var changedBindings = false
        for (packID, boundID) in themeBindings where boundID == item.id {
            themeBindings.removeValue(forKey: packID)
            changedBindings = true
        }
        if changedBindings {
            persistThemeBindings()
        }
        if selectedSoundID == item.id {
            selectedSoundID = AmbientSoundItem.builtInNightRainID
        }
    }

    private func persistCustomItems() {
        if let data = try? JSONEncoder().encode(customItems) {
            defaults.set(data, forKey: Keys.customItems)
        }
    }

    private func persistThemeBindings() {
        if themeBindings.isEmpty {
            defaults.removeObject(forKey: Keys.themeBindings)
        } else if let data = try? JSONEncoder().encode(themeBindings) {
            defaults.set(data, forKey: Keys.themeBindings)
        }
    }
}
