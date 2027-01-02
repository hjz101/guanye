import CryptoKit
import Foundation
import Observation
import SwiftData
import SwiftUI

// MARK: - Multi-Character Audio Drama Voice Casting

@Observable
@MainActor
final class TTSMultiCharacterCastStore {
    static let shared = TTSMultiCharacterCastStore()

    enum GenderHint: String, Sendable {
        case female
        case male
        case unknown
    }

    private enum Keys {
        static let enabled = "tts.multiCharacterTheater.enabled.v1"
        static let emotionEnabled = "tts.multiCharacterTheater.emotionEnabled.v1"
        static let bookCastMap = "tts.multiCharacterTheater.castMap.v1"
    }

    private let defaults: UserDefaults
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    var isEmotionModulationEnabled: Bool {
        didSet { defaults.set(isEmotionModulationEnabled, forKey: Keys.emotionEnabled) }
    }
    /// Per-book map: `bookID.uuidString -> [characterName: voiceID]`.
    private(set) var bookCastMap: [String: [String: String]] = [:]
    @ObservationIgnored private var cachedCustomProfileIDs: [UUID] = []
    @ObservationIgnored private var cachedCustomFemaleIDs: [String] = []
    @ObservationIgnored private var cachedCustomMaleIDs: [String] = []
    @ObservationIgnored private var cachedCustomAllIDs: [String] = []
    @ObservationIgnored private var cachedCustomByID: [String: CustomHTTPTTSConfig] = [:]
    @ObservationIgnored private var cachedFallbackProfilesData: Data? = nil
    @ObservationIgnored private var cachedFallbackProfiles: [CustomHTTPTTSConfig] = []

    private static let edgeFemalePool = [
        "zh-CN-XiaoyiNeural",
        "zh-CN-XiaoxiaoNeural",
        "zh-TW-HsiaoChenNeural",
        "zh-CN-liaoning-XiaobeiNeural"
    ]
    private static let edgeMalePool = [
        "zh-CN-YunxiNeural",
        "zh-CN-YunjianNeural",
        "zh-CN-YunxiaNeural",
        "zh-CN-YunyangNeural",
        "zh-TW-YunJheNeural"
    ]
    private static let openAIFemalePool = ["nova", "coral", "shimmer", "sage"]
    private static let openAIMalePool = ["onyx", "echo", "ash", "alloy", "fable"]

    private nonisolated static let stopSpeakerWords: Set<String> = [
        "这时", "此时", "突然", "忽然", "随后", "接着", "然后", "不过", "只是", "但是",
        "于是", "众人", "大家", "有人", "声音", "耳边", "心中", "心里", "脑海", "开口",
        "说道", "问道", "笑道", "冷笑", "轻声", "低声", "沉声", "大喝", "摇头", "点头",
        "看着", "望着", "听见", "听到", "微微", "缓缓", "淡淡", "轻轻", "冷冷", "慢慢",
        "连忙", "顿时", "不由", "不禁", "一边", "一面", "同时", "最后", "终于", "已经"
    ]

    private nonisolated static let femaleMarkers = ["她", "女", "少女", "女子", "姑娘", "师姐", "师妹", "夫人", "小姐", "公主", "女帝", "仙子", "御姐", "萝莉", "娘", "姐", "妹", "妃", "后"]
    private nonisolated static let maleMarkers = ["他", "男", "少年", "男子", "老者", "老人", "大叔", "青年", "书生", "师兄", "师弟", "公子", "少爷", "长老", "掌门", "皇帝", "将军", "大汉", "兄", "叔", "爷"]

    private nonisolated static let beforeSpeakerRegex = try? NSRegularExpression(
        pattern: #"([\p{Han}]{2,4})(?:微微|淡淡|轻声|低声|沉声|冷冷|冷哼|皱眉|苦笑|微笑|笑了笑|摇头|点头|看着[^，。：:]{0,6}|缓缓|突然|连忙)?(?:说道|开口道|开口|问道|笑道|喝道|冷笑道|叹道|答道|回道|叫道|喊道|低语道|轻语道|沉声道|喃喃道|怒道|道|说|问|笑|叹|哼|喊)[：:，,\s]*$"#
    )
    private nonisolated static let afterSpeakerRegex = try? NSRegularExpression(
        pattern: #"^[\s，,]*([\p{Han}]{2,4})(?:微微|淡淡|轻声|低声|沉声|冷冷|冷笑|微笑|苦笑|皱眉|摇头|点头|缓缓)?(?:说道|开口道|开口|问道|笑道|喝道|叹道|答道|回道|叫道|喊道|喃喃|道|说|问|笑|叹)"#
    )

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        self.isEmotionModulationEnabled = defaults.object(forKey: Keys.emotionEnabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.bookCastMap),
           let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
            self.bookCastMap = decoded
        }
    }

    /// Pure deterministic speaker extraction from narration text surrounding a quote.
    nonisolated static func inferSpeaker(
        before: String,
        after: String,
        knownCharacters: [String] = []
    ) -> (name: String?, genderHint: GenderHint) {
        let trimmedBefore = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAfter = after.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowBefore = String(trimmedBefore.suffix(36))
        let windowAfter = String(trimmedAfter.prefix(24))
        let gender = detectGenderHint(in: windowBefore + " " + windowAfter)

        // 1. Prefer explicitly known character names appearing nearest to the quote.
        let sortedKnown = knownCharacters
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }

        var bestBeforeMatch: (name: String, distFromEnd: Int)? = nil
        for name in sortedKnown {
            if let range = windowBefore.range(of: name, options: .backwards) {
                let dist = windowBefore.distance(from: range.upperBound, to: windowBefore.endIndex)
                if bestBeforeMatch == nil || dist < bestBeforeMatch!.distFromEnd {
                    bestBeforeMatch = (name, dist)
                }
            }
        }
        if let best = bestBeforeMatch {
            return (best.name, detectGenderHint(in: best.name + " " + windowBefore))
        }

        for name in sortedKnown {
            if let range = windowAfter.range(of: name),
               windowAfter.distance(from: windowAfter.startIndex, to: range.lowerBound) <= 6 {
                return (name, detectGenderHint(in: name + " " + windowAfter))
            }
        }

        // 2. Pattern-based CJK name extraction before/after speech verbs.
        if let matched = matchRegex(beforeSpeakerRegex, in: windowBefore),
           !stopSpeakerWords.contains(matched) {
            return (matched, detectGenderHint(in: matched + " " + windowBefore))
        }
        if let matched = matchRegex(afterSpeakerRegex, in: windowAfter),
           !stopSpeakerWords.contains(matched) {
            return (matched, detectGenderHint(in: matched + " " + windowAfter))
        }

        // 3. Fallback pronoun role bucket ("女声角色" / "男声角色") when gender is obvious.
        switch gender {
        case .female: return ("女声角色", .female)
        case .male: return ("男声角色", .male)
        case .unknown: return (nil, .unknown)
        }
    }

    private nonisolated static func matchRegex(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex, !text.isEmpty else { return nil }
        let ns = text as NSString
        guard let hit = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              hit.numberOfRanges >= 2 else {
            return nil
        }
        let range = hit.range(at: 1)
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        return ns.substring(with: range)
    }

    nonisolated static func detectGenderHint(in text: String) -> GenderHint {
        let hasFemale = femaleMarkers.contains { text.contains($0) }
        let hasMale = maleMarkers.contains { text.contains($0) }
        if hasFemale && !hasMale { return .female }
        if hasMale && !hasFemale { return .male }
        return .unknown
    }

    /// Extracts surrounding context around occurrences of `name` in `contextText` so gender hints
    /// can leverage narrative pronouns ("她"/"他"/"少女"/"老者").
    nonisolated static func inferCharacterGender(name: String, in contextText: String) -> GenderHint {
        let direct = detectGenderHint(in: name)
        if direct != .unknown { return direct }
        guard !contextText.isEmpty, !name.isEmpty else { return .unknown }

        var femaleHits = 0
        var maleHits = 0
        var searchStart = contextText.startIndex
        var inspected = 0
        let sentenceDelimiters = CharacterSet(charactersIn: "。！？!?;\n\r")
        while inspected < 6, let range = contextText.range(of: name, range: searchStart..<contextText.endIndex) {
            var left = contextText.index(range.lowerBound, offsetBy: -18, limitedBy: contextText.startIndex) ?? contextText.startIndex
            if let prevBreak = contextText[left..<range.lowerBound].rangeOfCharacter(from: sentenceDelimiters, options: .backwards) {
                left = prevBreak.upperBound
            }
            var right = contextText.index(range.upperBound, offsetBy: 24, limitedBy: contextText.endIndex) ?? contextText.endIndex
            if let nextBreak = contextText[range.upperBound..<right].rangeOfCharacter(from: sentenceDelimiters) {
                right = nextBreak.lowerBound
            }
            let snippet = String(contextText[left..<right])
            switch detectGenderHint(in: snippet) {
            case .female: femaleHits += 1
            case .male: maleHits += 1
            case .unknown: break
            }
            searchStart = range.upperBound
            inspected += 1
        }
        if femaleHits > maleHits { return .female }
        if maleHits > femaleHits { return .male }
        return .unknown
    }

    /// Resolves the concrete TTS voice snapshot for a segment (narration vs character-specific voice).
    func resolveVoiceSnapshot(
        for segment: TTSDialogueSegment,
        base: TTSEngineConfigSnapshot,
        bookID: UUID?,
        savedCustomProfiles: [CustomHTTPTTSConfig]? = nil
    ) -> TTSEngineConfigSnapshot {
        guard isEnabled, segment.role == .dialogue else {
            return base.voice(for: segment.role)
        }
        guard let speaker = segment.speakerName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !speaker.isEmpty else {
            return base.voice(for: .dialogue)
        }

        switch base.activeEngine {
        case .edgeTTS:
            let voiceID = assignVoiceIfNeeded(
                forCharacter: speaker,
                bookID: bookID,
                narrationVoice: base.edgeVoiceID,
                femalePool: Self.edgeFemalePool,
                malePool: Self.edgeMalePool
            )
            var copy = base
            copy.edgeVoiceID = voiceID
            return copy

        case .openAICompat:
            let voiceID = assignVoiceIfNeeded(
                forCharacter: speaker,
                bookID: bookID,
                narrationVoice: base.openAIVoice,
                femalePool: Self.openAIFemalePool,
                malePool: Self.openAIMalePool
            )
            var copy = base
            copy.openAIVoice = voiceID
            return copy

        case .customHTTP:
            let profiles = savedCustomProfiles ?? loadCachedFallbackCustomProfiles()
            guard profiles.count > 1 else {
                return base.voice(for: .dialogue)
            }
            refreshCustomProfileIndexIfNeeded(profiles)
            let resolvedID = assignVoiceIfNeeded(
                forCharacter: speaker,
                bookID: bookID,
                narrationVoice: base.customHTTP.id.uuidString,
                femalePool: cachedCustomFemaleIDs.isEmpty ? cachedCustomAllIDs : cachedCustomFemaleIDs,
                malePool: cachedCustomMaleIDs.isEmpty ? cachedCustomAllIDs : cachedCustomMaleIDs
            )
            if let matchedProfile = cachedCustomByID[resolvedID] {
                var copy = base
                copy.customHTTP = matchedProfile
                return copy
            }
            return base.voice(for: .dialogue)

        case .system:
            return base.voice(for: .dialogue)
        }
    }

    private func loadCachedFallbackCustomProfiles() -> [CustomHTTPTTSConfig] {
        let raw = UserDefaults.standard.data(forKey: "tts.customHTTP.savedList")
        if raw == cachedFallbackProfilesData {
            return cachedFallbackProfiles
        }
        cachedFallbackProfilesData = raw
        if let raw, let decoded = try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: raw) {
            cachedFallbackProfiles = decoded
        } else {
            cachedFallbackProfiles = TTSEngineConfigStore().savedCustomHTTPProfiles
        }
        return cachedFallbackProfiles
    }

    private func refreshCustomProfileIndexIfNeeded(_ profiles: [CustomHTTPTTSConfig]) {
        let ids = profiles.map(\.id)
        guard ids != cachedCustomProfileIDs else { return }
        cachedCustomProfileIDs = ids
        cachedCustomFemaleIDs = profiles.filter { Self.detectGenderHint(in: $0.name) == .female }.map { $0.id.uuidString }
        cachedCustomMaleIDs = profiles.filter { Self.detectGenderHint(in: $0.name) == .male }.map { $0.id.uuidString }
        cachedCustomAllIDs = profiles.map { $0.id.uuidString }
        cachedCustomByID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id.uuidString, $0) })
    }

    func castEntries(for bookID: UUID) -> [(character: String, voiceID: String)] {
        let map = bookCastMap[bookID.uuidString] ?? [:]
        return map.keys.sorted().compactMap { name in
            guard let voice = map[name] else { return nil }
            return (name, voice)
        }
    }

    func setVoice(_ voiceID: String, forCharacter name: String, bookID: UUID) {
        let key = bookID.uuidString
        var cast = bookCastMap[key] ?? [:]
        cast[name] = voiceID
        bookCastMap[key] = cast
        persist()
    }

    func clearCast(for bookID: UUID) {
        bookCastMap.removeValue(forKey: bookID.uuidString)
        persist()
    }

    func mergeFromBackup(
        isEnabled incomingEnabled: Bool,
        emotionModulationEnabled incomingEmotion: Bool,
        bookCastMap incomingCastMap: [String: [String: String]],
        bookIDMapping: [UUID: UUID] = [:]
    ) {
        self.isEnabled = incomingEnabled
        self.isEmotionModulationEnabled = incomingEmotion
        guard !incomingCastMap.isEmpty else { return }
        for (rawBookKey, roles) in incomingCastMap {
            let mappedKey: String
            if let uuid = UUID(uuidString: rawBookKey), let mapped = bookIDMapping[uuid] {
                mappedKey = mapped.uuidString
            } else {
                mappedKey = rawBookKey
            }
            var existing = bookCastMap[mappedKey] ?? [:]
            for (character, voiceID) in roles where existing[character] == nil {
                existing[character] = voiceID
            }
            bookCastMap[mappedKey] = existing
        }
        persist()
    }

    /// Merges known character names for a book from: (1) existing voice cast, (2) archived character
    /// entries, (3) book-scoped non-regex highlight rules, and (4) worldbuilding codex names.
    func resolvedKnownCharacters(
        for bookID: UUID,
        bookTitle: String = "",
        archivedCharacters: [String] = [],
        highlightStore: HighlightRuleStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared
    ) -> [String] {
        var ordered: [String] = []
        var seen: Set<String> = []
        func appendIfValid(_ raw: String) {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2, name.count <= 8, !seen.contains(name) else { return }
            seen.insert(name)
            ordered.append(name)
        }

        for entry in castEntries(for: bookID) { appendIfValid(entry.character) }
        for name in archivedCharacters { appendIfValid(name) }

        let rules = highlightStore.enabledRules(forBookTitle: bookTitle)
        for rule in rules where !rule.isRegex {
            let isCharacterRule = rule.name.contains("人物") || (!bookTitle.isEmpty && rule.scope == bookTitle)
            guard isCharacterRule else { continue }
            let tokens = rule.pattern
                .replacingOccurrences(of: "、", with: ",")
                .replacingOccurrences(of: "|", with: ",")
                .components(separatedBy: ",")
            for token in tokens { appendIfValid(token) }
        }

        for codex in codexStore.entries(for: bookID) where codex.category == .faction || codex.category == .location {
            if codex.name.count <= 3 { appendIfValid(codex.name) }
        }
        return ordered
    }

    /// Syncs up to 24 characters from the AI companion character archive directly into the multi-character
    /// theater voice cast using each character's spoiler-safe summary for accurate gender/role casting.
    @discardableResult
    func syncFromCharacterArchive(
        entries: [BookCharacterEntry],
        for bookID: UUID,
        engine: TTSEngineKind? = nil,
        narrationVoice: String = "",
        customProfiles: [CustomHTTPTTSConfig]? = nil
    ) -> Int {
        guard !entries.isEmpty else { return 0 }
        let configStore = TTSEngineConfigStore()
        let resolvedEngine = engine ?? configStore.activeEngine
        let resolvedCustomProfiles = customProfiles ?? configStore.savedCustomHTTPProfiles
        let femalePool: [String]
        let malePool: [String]
        switch resolvedEngine {
        case .openAICompat:
            femalePool = Self.openAIFemalePool
            malePool = Self.openAIMalePool
        case .customHTTP where resolvedCustomProfiles.count > 1:
            let f = resolvedCustomProfiles.filter { Self.detectGenderHint(in: $0.name) == .female }.map { $0.id.uuidString }
            let m = resolvedCustomProfiles.filter { Self.detectGenderHint(in: $0.name) == .male }.map { $0.id.uuidString }
            let all = resolvedCustomProfiles.map { $0.id.uuidString }
            femalePool = f.isEmpty ? all : f
            malePool = m.isEmpty ? all : m
        default:
            femalePool = Self.edgeFemalePool
            malePool = Self.edgeMalePool
        }
        guard !femalePool.isEmpty || !malePool.isEmpty else { return 0 }

        let bookKey = bookID.uuidString
        var cast = bookCastMap[bookKey] ?? [:]
        var femaleCursor = 0
        var maleCursor = 0
        var assigned = 0

        for entry in entries.prefix(24) {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { continue }
            if cast[name] != nil { continue }
            let hint = Self.detectGenderHint(in: "\(name) \(entry.aliases) \(entry.summary)")
            let pool = (hint == .female) ? femalePool : malePool
            let candidates = pool.filter { $0 != narrationVoice }
            let effective = candidates.isEmpty ? pool : candidates
            guard !effective.isEmpty else { continue }
            let idx = (hint == .female ? femaleCursor : maleCursor) % effective.count
            if hint == .female { femaleCursor += 1 } else { maleCursor += 1 }
            cast[name] = effective[idx]
            assigned += 1
        }
        if assigned > 0 {
            bookCastMap[bookKey] = cast
            isEnabled = true
            persist()
        }
        return assigned
    }

    /// Automatically syncs archived AI characters into the multi-character theater voice cast
    /// whenever multi-character theater mode is enabled.
    @discardableResult
    func syncIfEnabled(
        bookID: UUID,
        modelContext: ModelContext,
        engineConfig: TTSEngineConfigStore = TTSEngineConfigStore(),
        throughChapterIndex: Int = Int.max
    ) -> Int {
        guard isEnabled else { return 0 }
        let entries = BookCharacterStore.entries(
            bookID: bookID,
            throughChapterIndex: throughChapterIndex,
            in: modelContext
        )
        guard !entries.isEmpty else { return 0 }
        let narrationVoice: String
        switch engineConfig.activeEngine {
        case .edgeTTS: narrationVoice = engineConfig.edgeVoiceID
        case .openAICompat: narrationVoice = engineConfig.openAIVoice
        case .customHTTP: narrationVoice = engineConfig.customHTTP.id.uuidString
        case .system: narrationVoice = ""
        }
        return syncFromCharacterArchive(
            entries: entries,
            for: bookID,
            engine: engineConfig.activeEngine,
            narrationVoice: narrationVoice,
            customProfiles: engineConfig.savedCustomHTTPProfiles
        )
    }

    /// Batch-assigns gender-aware voices from the active engine pool for discovered/imported
    /// characters without overwriting existing custom assignments.
    @discardableResult
    func autoCastCharacters(
        _ names: [String],
        contextText: String = "",
        for bookID: UUID,
        engine: TTSEngineKind = .edgeTTS,
        narrationVoice: String = ""
    ) -> [(character: String, voiceID: String, gender: GenderHint)] {
        let femalePool = (engine == .openAICompat) ? Self.openAIFemalePool : Self.edgeFemalePool
        let malePool = (engine == .openAICompat) ? Self.openAIMalePool : Self.edgeMalePool
        let bookKey = bookID.uuidString
        var cast = bookCastMap[bookKey] ?? [:]
        var results: [(character: String, voiceID: String, gender: GenderHint)] = []
        var femaleCursor = 0
        var maleCursor = 0
        var changed = false

        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { continue }
            let gender = Self.inferCharacterGender(name: name, in: contextText)
            if let existing = cast[name], !existing.isEmpty {
                results.append((name, existing, gender))
                continue
            }
            let rawPool: [String]
            let cursor: Int
            switch gender {
            case .female:
                rawPool = femalePool
                cursor = femaleCursor
                femaleCursor += 1
            case .male, .unknown:
                rawPool = malePool
                cursor = maleCursor
                maleCursor += 1
            }
            let filtered = rawPool.filter { $0 != narrationVoice }
            let pool = filtered.isEmpty ? rawPool : filtered
            let chosen = pool[(cast.count + cursor) % pool.count]
            cast[name] = chosen
            changed = true
            results.append((name, chosen, gender))
        }

        if changed {
            bookCastMap[bookKey] = cast
            persist()
        }
        return results
    }

    private func assignVoiceIfNeeded(
        forCharacter name: String,
        bookID: UUID?,
        narrationVoice: String,
        femalePool: [String],
        malePool: [String]
    ) -> String {
        let bookKey = bookID?.uuidString ?? "global"
        if let existing = bookCastMap[bookKey]?[name], !existing.isEmpty {
            return existing
        }

        let gender = Self.detectGenderHint(in: name)
        let primaryPool: [String]
        switch gender {
        case .female: primaryPool = femalePool + malePool
        case .male: primaryPool = malePool + femalePool
        case .unknown: primaryPool = malePool + femalePool
        }
        let filtered = primaryPool.filter { $0 != narrationVoice }
        let pool = filtered.isEmpty ? primaryPool : filtered

        let usedCount = bookCastMap[bookKey]?.count ?? 0
        let chosen = pool[usedCount % pool.count]

        var cast = bookCastMap[bookKey] ?? [:]
        cast[name] = chosen
        bookCastMap[bookKey] = cast
        persist()
        return chosen
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(bookCastMap) {
            defaults.set(data, forKey: Keys.bookCastMap)
        }
    }
}

// MARK: - Offline TTS Chapter Pre-Synthesis Disk Cache

@Observable
@MainActor
final class TTSOfflineAudioCache {
    static let shared = TTSOfflineAudioCache()

    static let defaultByteLimit: Int64 = 128 * 1024 * 1024
    static let defaultFileLimit: Int = 500

    private let directory: URL
    private let diskStore: MediaDiskStore

    private(set) var isPreSynthesizing = false
    private(set) var completedSegments = 0
    private(set) var totalSegments = 0
    private(set) var statusMessage = ""
    private final class FilenameIndex: @unchecked Sendable {
        private let lock = NSLock()
        private var seeded = false
        private var names: Set<String> = []

        func contains(_ name: String, directory: URL) -> Bool {
            lock.withLock {
                if !seeded {
                    seeded = true
                    if let entries = try? FileManager.default.contentsOfDirectory(
                        at: directory,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) {
                        for url in entries where url.pathExtension == "audio" {
                            names.insert(url.lastPathComponent)
                        }
                    }
                }
                return names.contains(name)
            }
        }

        func insert(_ name: String) {
            lock.lock()
            defer { lock.unlock() }
            if seeded { names.insert(name) }
        }

        func remove(_ name: String) {
            lock.lock()
            defer { lock.unlock() }
            if seeded { names.remove(name) }
        }

        func clear() {
            lock.lock()
            defer { lock.unlock() }
            seeded = true
            names.removeAll()
        }
    }

    @ObservationIgnored private var preSynthTask: Task<Void, Never>?
    @ObservationIgnored private let filenameIndex = FilenameIndex()

    init(
        directory: URL? = nil,
        fileManager: FileManager = .default,
        byteLimit: Int64 = TTSOfflineAudioCache.defaultByteLimit,
        fileLimit: Int = TTSOfflineAudioCache.defaultFileLimit
    ) {
        let resolvedDirectory: URL
        if let directory {
            resolvedDirectory = directory
        } else {
            let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedDirectory = caches.appendingPathComponent("GuanyeTTSOfflineAudio", isDirectory: true)
        }
        self.directory = resolvedDirectory
        let index = filenameIndex
        self.diskStore = MediaDiskStore(
            directory: resolvedDirectory,
            byteLimit: byteLimit,
            fileLimit: fileLimit,
            accepts: { $0.pathExtension == "audio" },
            onEvict: { url in index.remove(url.lastPathComponent) }
        )
    }

    nonisolated static func diskFilename(forKey key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".audio"
    }

    nonisolated func fileURL(forKey key: String) -> URL {
        directory.appendingPathComponent(Self.diskFilename(forKey: key))
    }

    nonisolated func hasAudio(forKey key: String) -> Bool {
        let name = Self.diskFilename(forKey: key)
        return filenameIndex.contains(name, directory: directory)
    }

    func loadAudio(forKey key: String) -> Data? {
        diskStore.read(fileURL(forKey: key))
    }

    nonisolated func loadAudioAsync(forKey key: String) async -> Data? {
        let url = fileURL(forKey: key)
        let store = diskStore
        return await Task.detached(priority: .utility) {
            store.read(url)
        }.value
    }

    func saveAudio(_ data: Data, forKey key: String) {
        guard !data.isEmpty else { return }
        let name = Self.diskFilename(forKey: key)
        if (try? diskStore.write(data, to: directory.appendingPathComponent(name))) != nil {
            filenameIndex.insert(name)
        }
    }

    nonisolated func saveAudioAsync(_ data: Data, forKey key: String) async {
        guard !data.isEmpty else { return }
        let name = Self.diskFilename(forKey: key)
        let url = directory.appendingPathComponent(name)
        let store = diskStore
        let index = filenameIndex
        await Task.detached(priority: .utility) {
            if (try? store.write(data, to: url)) != nil {
                index.insert(name)
            }
        }.value
    }

    func totalCachedBytes() -> Int64 {
        diskStore.sizeBytes()
    }

    func cachedSegmentCount() -> Int {
        diskStore.allFiles().count
    }

    func clearAll() {
        cancelPreSynthesis()
        diskStore.clear()
        filenameIndex.clear()
        statusMessage = "已清空 TTS 离线音频缓存"
    }

    func cancelPreSynthesis() {
        preSynthTask?.cancel()
        preSynthTask = nil
        isPreSynthesizing = false
    }

    /// Pre-synthesizes every speakable segment in `paragraphs` into the local disk cache
    /// so subsequent offline/subway playback reads straight from disk with zero network calls.
    @discardableResult
    func preSynthesizeParagraphs(
        bookID: UUID?,
        paragraphs: [String],
        rateMultiplier: Double,
        baseSnapshot: TTSEngineConfigSnapshot,
        knownCharacters: [String] = [],
        synthesize: @escaping @Sendable (String, Double, TTSEngineConfigSnapshot) async throws -> Data = { text, rate, cfg in
            try await TTSRemoteSynthesizer.synthesize(text: text, rateMultiplier: rate, config: cfg)
        }
    ) async -> (synthesized: Int, skippedCached: Int, failed: Int) {
        guard baseSnapshot.activeEngine != .system else {
            statusMessage = "系统离线语音本身完全离线，无需预合成。"
            return (0, 0, 0)
        }

        let castStore = TTSMultiCharacterCastStore.shared
        var plan: [(text: String, rate: Double, snapshot: TTSEngineConfigSnapshot, key: String)] = []
        for para in paragraphs {
            let segs: [TTSDialogueSegment]
            if castStore.isEnabled,
               let attributed = TTSDialogueSplitter.attributedSegments(in: para, knownCharacters: knownCharacters) {
                segs = attributed
            } else if baseSnapshot.canSplitVoices,
                      let split = TTSDialogueSplitter.segments(in: para) {
                segs = split
            } else {
                segs = [TTSDialogueSegment(role: .narration, text: para)]
            }
            for seg in segs {
                let voiceSnap = castStore.resolveVoiceSnapshot(for: seg, base: baseSnapshot, bookID: bookID)
                let segRate = TTSDialogueSplitter.effectiveRate(
                    baseRate: baseSnapshot.rate(for: seg.role, base: rateMultiplier),
                    emotion: seg.emotion,
                    emotionEnabled: castStore.isEnabled && castStore.isEmotionModulationEnabled
                )
                let spokenText = TTSPronunciationStore.shared.apply(to: seg.text, bookID: bookID)
                let key = TTSPlayer.cacheKey(for: spokenText, rate: segRate, config: voiceSnap)
                plan.append((spokenText, segRate, voiceSnap, key))
            }
        }

        isPreSynthesizing = true
        completedSegments = 0
        totalSegments = plan.count
        statusMessage = "正在预合成离线音频…"

        var synthesized = 0
        var skipped = 0
        var failed = 0

        for item in plan {
            if Task.isCancelled { break }
            if hasAudio(forKey: item.key) {
                skipped += 1
            } else {
                do {
                    let data = try await synthesize(item.text, item.rate, item.snapshot)
                    await saveAudioAsync(data, forKey: item.key)
                    synthesized += 1
                } catch {
                    failed += 1
                }
            }
            completedSegments += 1
        }

        isPreSynthesizing = false
        statusMessage = failed == 0
            ? "本章离线音频就绪（新合成 \(synthesized) 句，复用缓存 \(skipped) 句）"
            : "预合成完成：成功 \(synthesized + skipped) 句，失败 \(failed) 句"
        return (synthesized, skipped, failed)
    }

    func startChapterPreSynthesis(
        player: TTSPlayer,
        knownCharacters: [String],
        chapterCount: Int = 1
    ) {
        guard !isPreSynthesizing else { return }
        let clampedChapters = min(max(chapterCount, 1), 10)
        let book = player.activeBook
        let bookID = book?.id
        let chapters = player.chapters
        let startIndex = player.currentChapterIndex
        let initialParagraphs = player.paragraphs
        let rate = player.rateMultiplier
        let snap = player.effectiveEngineSnapshotForActiveBook()
        let modelContext = player.boundModelContext
        let apiConfig = player.boundAPIConfig ?? CustomAPISettingsSnapshot(
            baseURL: "",
            bearerToken: "",
            isEnabled: false
        )

        preSynthTask = Task { @MainActor [weak self, weak player] in
            guard let self else { return }
            if clampedChapters <= 1 || book == nil || chapters.isEmpty {
                _ = await self.preSynthesizeParagraphs(
                    bookID: bookID,
                    paragraphs: initialParagraphs,
                    rateMultiplier: rate,
                    baseSnapshot: snap,
                    knownCharacters: knownCharacters
                )
                return
            }

            self.isPreSynthesizing = true
            defer { self.isPreSynthesizing = false }
            let endIndex = min(chapters.count - 1, startIndex + clampedChapters - 1)
            let totalChapters = max(1, endIndex - startIndex + 1)
            var totalSynth = 0
            var totalSkip = 0
            var totalFail = 0
            var doneChapters = 0

            for idx in startIndex...endIndex {
                if Task.isCancelled { break }
                let chapterParagraphs: [String]
                if idx == startIndex {
                    chapterParagraphs = initialParagraphs
                } else if let player, let book {
                    self.statusMessage = "正在加载第 \(doneChapters + 1)/\(totalChapters) 章正文…"
                    guard let rawText = try? await player.resolveChapterPlainText(
                        book: book,
                        chapter: chapters[idx],
                        modelContext: modelContext,
                        apiConfigSnapshot: apiConfig,
                        requestEpoch: player.chapterLoadEpoch,
                        requestPrivacyGeneration: player.privacyGeneration
                    ) else {
                        doneChapters += 1
                        continue
                    }
                    let cleaned = player.applyReplaceRules(to: rawText, bookTitle: book.title, modelContext: modelContext)
                    chapterParagraphs = TTSPlayer.splitSpeakableChunks(title: chapters[idx].title, text: cleaned)
                } else {
                    break
                }

                guard !chapterParagraphs.isEmpty else {
                    doneChapters += 1
                    continue
                }

                let res = await self.preSynthesizeParagraphs(
                    bookID: bookID,
                    paragraphs: chapterParagraphs,
                    rateMultiplier: rate,
                    baseSnapshot: snap,
                    knownCharacters: knownCharacters
                )
                self.isPreSynthesizing = !Task.isCancelled
                totalSynth += res.synthesized
                totalSkip += res.skippedCached
                totalFail += res.failed
                doneChapters += 1
                self.statusMessage = "已完成 \(doneChapters)/\(totalChapters) 章预合成（新合成 \(totalSynth) 句，复用 \(totalSkip) 句）"
            }

            self.statusMessage = totalFail == 0
                ? "连续 \(doneChapters) 章离线音频就绪（新合成 \(totalSynth) 句，复用 \(totalSkip) 句）"
                : "连续 \(doneChapters) 章预合成完成：成功 \(totalSynth + totalSkip) 句，失败 \(totalFail) 句"
        }
    }
}

// MARK: - Theater Casting & Offline Synthesis Sheet

struct TTSTheaterAndOfflineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let player: TTSPlayer

    @State private var castStore = TTSMultiCharacterCastStore.shared
    @State private var offlineCache = TTSOfflineAudioCache.shared
    @State private var cachedBytes: Int64 = 0
    @State private var cachedCount: Int = 0
    @State private var newCharacterName = ""
    @State private var castImportStatus: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableVoices: [(id: String, name: String)] {
        switch player.engineConfig.activeEngine {
        case .edgeTTS:
            return EdgeVoicePreset.builtInChinese.map { ($0.id, "\($0.displayName) · \($0.styleNote)") }
        case .openAICompat:
            let voices = OpenAITTSPreset.presets.first?.suggestedVoices ?? ["nova", "onyx", "alloy", "echo", "shimmer"]
            return voices.map { ($0, $0) }
        case .customHTTP:
            return player.engineConfig.savedCustomHTTPProfiles.map { ($0.id.uuidString, $0.name) }
        case .system:
            return []
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AIAudioDramaDirectorCard(player: player, palette: palette)
                    multiCharacterCard
                    offlineSynthesisCard
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("多角色剧场与离线合成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { refreshCacheStats() }
            .onChange(of: offlineCache.isPreSynthesizing) { _, _ in refreshCacheStats() }
        }
    }

    private var multiCharacterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $castStore.isEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI 多角色广播剧配音")
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("自动识别对话说话人，为不同角色分配固定专属音色（支持 Edge / OpenAI / 自定义 httpTTS 多音色）")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            if castStore.isEnabled, let bookID = player.activeBook?.id {
                let entries = castStore.castEntries(for: bookID)
                Divider().opacity(0.35)
                Toggle(isOn: $castStore.isEmotionModulationEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("对话情绪节奏微调")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("根据「轻声 / 怒喝 / 叹息 / 惊呼」等上下文微调语速与音量")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .tint(palette.accent)
                Divider().opacity(0.35)
                HStack(spacing: 10) {
                    Text("本书角色配音表（\(entries.count) 位）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                    Spacer()
                    Button("从人名/词典导入") {
                        importCharactersFromAllSources(bookID: bookID)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    if !entries.isEmpty {
                        Button("重置") {
                            castStore.clearCast(for: bookID)
                            castImportStatus = nil
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    TextField("手动添加角色名（如 萧炎 / 林动）", text: $newCharacterName)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Button("添加") {
                        addManualCharacter(bookID: bookID)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let castImportStatus {
                    Text(castImportStatus)
                        .font(.caption2)
                        .foregroundStyle(palette.accent)
                }

                if entries.isEmpty {
                    Text("开始朗读包含人物对话的章节后，系统会自动识别并记录角色音色；也可随时在此调整。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                } else {
                    ForEach(entries, id: \.character) { item in
                        HStack {
                            Text(item.character)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            if !availableVoices.isEmpty {
                                Picker(item.character, selection: Binding(
                                    get: { item.voiceID },
                                    set: { castStore.setVoice($0, forCharacter: item.character, bookID: bookID) }
                                )) {
                                    ForEach(availableVoices, id: \.id) { v in
                                        Text(v.name).tag(v.id)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .tint(palette.accent)
                            } else {
                                Text(item.voiceID)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private var offlineSynthesisCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("离线章节音频预合成")
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("将远程 AI 神经语音提前合成为本地离线片段，地铁/飞行零流量连续听")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }

            HStack {
                Text("边听边预加载段数")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Picker("边听边预加载段数", selection: Binding(
                    get: { player.prefetchLookaheadCount },
                    set: { player.prefetchLookaheadCount = $0 }
                )) {
                    ForEach([2, 4, 6, 8, 12], id: \.self) { count in
                        Text("提前 \(count) 段").tag(count)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            HStack {
                Text("离线预合成章数")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Picker("离线预合成章数", selection: Binding(
                    get: { player.offlinePreloadChapterCount },
                    set: { player.offlinePreloadChapterCount = $0 }
                )) {
                    Text("仅当前 1 章").tag(1)
                    Text("连续 3 章").tag(3)
                    Text("连续 5 章").tag(5)
                    Text("连续 10 章").tag(10)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            if offlineCache.isPreSynthesizing {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(
                        value: Double(offlineCache.completedSegments),
                        total: Double(max(1, offlineCache.totalSegments))
                    )
                    .tint(palette.accent)
                    HStack {
                        Text("已完成 \(offlineCache.completedSegments) / \(offlineCache.totalSegments) 句")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Button("停止") {
                            offlineCache.cancelPreSynthesis()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    }
                }
            } else {
                let effectiveChapters = player.chapters.isEmpty
                    ? 1
                    : min(player.offlinePreloadChapterCount, max(1, player.chapters.count - player.currentChapterIndex))
                Button {
                    let known: [String]
                    if let bookID = player.activeBook?.id {
                        let archived = BookCharacterStore.entries(
                            bookID: bookID,
                            throughChapterIndex: player.currentChapterIndex,
                            in: modelContext
                        ).map(\.name)
                        known = castStore.resolvedKnownCharacters(
                            for: bookID,
                            bookTitle: player.activeBook?.title ?? "",
                            archivedCharacters: archived
                        )
                    } else {
                        known = []
                    }
                    offlineCache.startChapterPreSynthesis(
                        player: player,
                        knownCharacters: known,
                        chapterCount: effectiveChapters
                    )
                } label: {
                    Label(
                        effectiveChapters > 1
                            ? "离线预合成连续 \(effectiveChapters) 章"
                            : "离线预合成当前章（\(player.paragraphs.count) 段）",
                        systemImage: "arrow.down.circle.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(player.paragraphs.isEmpty || player.engineConfig.activeEngine == .system)
            }

            if !offlineCache.statusMessage.isEmpty {
                Text(offlineCache.statusMessage)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            TTSAudiobookExportRow(
                player: player,
                palette: palette,
                cachedCount: cachedCount
            )

            Divider().opacity(0.35)

            HStack {
                Text("已缓存 \(cachedCount) 段 · \(ByteCountFormatter.string(fromByteCount: cachedBytes, countStyle: .file))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                if cachedCount > 0 {
                    Button("清空缓存", role: .destructive) {
                        offlineCache.clearAll()
                        refreshCacheStats()
                    }
                    .font(.caption.weight(.medium))
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func importCharactersFromAllSources(bookID: UUID) {
        let archivedEntries = BookCharacterStore.entries(
            bookID: bookID,
            throughChapterIndex: player.currentChapterIndex,
            in: modelContext
        )
        let archived = archivedEntries.map(\.name)
        let bookTitle = player.activeBook?.title ?? ""
        let merged = castStore.resolvedKnownCharacters(
            for: bookID,
            bookTitle: bookTitle,
            archivedCharacters: archived
        )
        guard !merged.isEmpty else {
            castImportStatus = "当前书籍尚未发现人物，可先在高亮规则中运行「扫描高频人名」或在 AI 伴读整理人物志。"
            return
        }
        let existingCount = castStore.castEntries(for: bookID).count
        let context = player.paragraphs.joined(separator: "\n")
        let snap = player.effectiveEngineSnapshotForActiveBook()
        let narrationVoice: String
        switch snap.activeEngine {
        case .edgeTTS: narrationVoice = snap.edgeVoiceID
        case .openAICompat: narrationVoice = snap.openAIVoice
        case .customHTTP: narrationVoice = snap.customHTTP.id.uuidString
        case .system: narrationVoice = ""
        }
        if !archivedEntries.isEmpty {
            _ = castStore.syncFromCharacterArchive(
                entries: archivedEntries,
                for: bookID,
                engine: snap.activeEngine,
                narrationVoice: narrationVoice,
                customProfiles: player.engineConfig.savedCustomHTTPProfiles
            )
        }
        _ = castStore.autoCastCharacters(
            merged,
            contextText: context,
            for: bookID,
            engine: snap.activeEngine,
            narrationVoice: narrationVoice
        )
        let added = max(0, castStore.castEntries(for: bookID).count - existingCount)
        castImportStatus = added > 0 ? "已结合人物志与正文一键导入 \(added) 位角色并按人设分配音色" : "所有已知角色均已在配音表中"
    }

    private func addManualCharacter(bookID: UUID) {
        let trimmed = newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let existingCount = castStore.castEntries(for: bookID).count
        let pool = availableVoices.map(\.id)
        let voice = pool.isEmpty ? "zh-CN-YunxiNeural" : pool[existingCount % pool.count]
        castStore.setVoice(voice, forCharacter: trimmed, bookID: bookID)
        newCharacterName = ""
        castImportStatus = "已为「\(trimmed)」分配专属配音"
    }

    private func refreshCacheStats() {
        cachedBytes = offlineCache.totalCachedBytes()
        cachedCount = offlineCache.cachedSegmentCount()
    }
}
