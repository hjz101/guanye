import Foundation
import Observation
import SwiftData
import SwiftUI

/// Ambient soundscape cue inferred from chapter/paragraph scene mood and mapped onto built-in `AmbientSoundStore` items.
enum AudioDramaAmbientScene: String, Codable, CaseIterable, Hashable, Sendable {
    case none
    case nightRain
    case fireplace
    case oceanWave
    case breezeLeaves

    nonisolated var displayName: String {
        switch self {
        case .none: return "静默"
        case .nightRain: return "夜雨书斋"
        case .fireplace: return "围炉暖火"
        case .oceanWave: return "江海潮声"
        case .breezeLeaves: return "竹林清风"
        }
    }

    nonisolated var ambientSoundID: String? {
        switch self {
        case .none: return nil
        case .nightRain: return AmbientSoundItem.builtInNightRainID
        case .fireplace: return AmbientSoundItem.builtInFireplaceID
        case .oceanWave: return AmbientSoundItem.builtInOceanWaveID
        case .breezeLeaves: return AmbientSoundItem.builtInBreezeLeavesID
        }
    }

    nonisolated static func detect(in text: String) -> AudioDramaAmbientScene {
        let rainKeys = ["大雨", "暴雨", "细雨", "夜雨", "雷雨", "雨滴", "雨声", "倾盆", "雷鸣", "雷声", "电闪"]
        if rainKeys.contains(where: { text.contains($0) }) { return .nightRain }

        let fireKeys = ["篝火", "火堆", "炉火", "柴火", "炭火", "火光", "客栈", "酒馆", "烛火", "灯火"]
        if fireKeys.contains(where: { text.contains($0) }) { return .fireplace }

        let waveKeys = ["海浪", "大海", "海面", "涛声", "波涛", "船舱", "渡口", "江面", "江风", "海风"]
        if waveKeys.contains(where: { text.contains($0) }) { return .oceanWave }

        let windKeys = ["竹林", "山风", "林间", "树叶", "清风", "微风", "寒风", "朔风", "草原", "荒野", "松涛"]
        if windKeys.contains(where: { text.contains($0) }) { return .breezeLeaves }

        return .none
    }

    nonisolated static func parse(_ raw: String) -> AudioDramaAmbientScene {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "nightrain", "rain", "夜雨", "雨", "雷雨": return .nightRain
        case "fireplace", "fire", "炉火", "篝火", "室内": return .fireplace
        case "oceanwave", "ocean", "sea", "海浪", "江海", "江河": return .oceanWave
        case "breezeleaves", "wind", "forest", "竹林", "清风", "山风", "树林": return .breezeLeaves
        default: return .none
        }
    }
}

/// One directed audio drama utterance line bound to an original chapter paragraph index.
struct AudioDramaScriptLine: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let paragraphIndex: Int
    /// `"narration"` or `"dialogue"`.
    let role: String
    let speaker: String?
    /// Raw value of `TTSDialogueEmotionCue`.
    let emotion: String
    let text: String
    let ambientCue: AudioDramaAmbientScene

    init(
        id: UUID = UUID(),
        paragraphIndex: Int,
        role: String,
        speaker: String?,
        emotion: String,
        text: String,
        ambientCue: AudioDramaAmbientScene = .none
    ) {
        self.id = id
        self.paragraphIndex = paragraphIndex
        self.role = role
        self.speaker = speaker
        self.emotion = emotion
        self.text = text
        self.ambientCue = ambientCue
    }

    nonisolated var asDialogueSegment: TTSDialogueSegment {
        TTSDialogueSegment(
            role: role == "dialogue" ? .dialogue : .narration,
            text: text,
            speakerName: speaker,
            emotion: TTSDialogueEmotionCue(rawValue: emotion) ?? .neutral
        )
    }
}

/// Cached chapter-level Audio Drama 2.0 script with locked speakers, emotion cues, and scene soundscape cues.
struct AudioDramaChapterScript: Codable, Equatable, Sendable {
    let bookID: UUID
    let chapterIndex: Int
    let chapterTitle: String
    /// `"local"` (zero-latency offline director) or `"ai"` (LLM chapter script director).
    let mode: String
    let dominantAmbient: AudioDramaAmbientScene
    let castNames: [String]
    let lines: [AudioDramaScriptLine]
    let generatedAt: Date

    nonisolated func segments(forParagraphIndex index: Int) -> [TTSDialogueSegment]? {
        let matched = lines.filter { $0.paragraphIndex == index }
        guard !matched.isEmpty else { return nil }
        return matched.map(\.asDialogueSegment)
    }

    nonisolated func ambientCue(forParagraphIndex index: Int) -> AudioDramaAmbientScene {
        if let hit = lines.first(where: { $0.paragraphIndex == index && $0.ambientCue != .none }) {
            return hit.ambientCue
        }
        return dominantAmbient
    }
}

/// AI Audio Drama 2.0 Script Director & local disk cache.
/// Produces verbatim-text chapter drama scripts (never altering novel prose), locks cast voices into
/// `TTSMultiCharacterCastStore`, and optionally drives `AmbientSoundStore` scene cues during TTS playback.
@Observable
@MainActor
final class AIAudioDramaScriptEngine {
    static let shared = AIAudioDramaScriptEngine()

    private enum Keys {
        static let autoDriveAmbient = "audioDrama.autoDriveAmbient.v1"
    }

    var autoDriveAmbientScene: Bool {
        didSet { defaults.set(autoDriveAmbientScene, forKey: Keys.autoDriveAmbient) }
    }

    var isDirecting = false
    var statusMessage = ""
    var errorMessage: String? = nil

    private let defaults: UserDefaults
    private let directoryURL: URL
    private var memoryCache: [String: AudioDramaChapterScript] = [:]

    init(defaults: UserDefaults = .standard, directoryURL: URL? = nil) {
        self.defaults = defaults
        self.autoDriveAmbientScene = defaults.bool(forKey: Keys.autoDriveAmbient)
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = appSupport
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("AudioDramaScripts", isDirectory: true)
        }
    }

    private func cacheKey(bookID: UUID, chapterIndex: Int) -> String {
        "\(bookID.uuidString)_\(chapterIndex)"
    }

    private func fileURL(bookID: UUID, chapterIndex: Int) -> URL {
        directoryURL.appendingPathComponent("\(bookID.uuidString)_ch\(max(0, chapterIndex)).json")
    }

    func cachedScript(bookID: UUID, chapterIndex: Int) -> AudioDramaChapterScript? {
        let key = cacheKey(bookID: bookID, chapterIndex: chapterIndex)
        if let hit = memoryCache[key] {
            return hit
        }
        let url = fileURL(bookID: bookID, chapterIndex: chapterIndex)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AudioDramaChapterScript.self, from: data) else {
            return nil
        }
        memoryCache[key] = decoded
        return decoded
    }

    func saveScript(_ script: AudioDramaChapterScript) {
        let key = cacheKey(bookID: script.bookID, chapterIndex: script.chapterIndex)
        memoryCache[key] = script
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(script) {
            try? data.write(to: fileURL(bookID: script.bookID, chapterIndex: script.chapterIndex), options: .atomic)
        }
    }

    func clearScript(bookID: UUID, chapterIndex: Int) {
        let key = cacheKey(bookID: bookID, chapterIndex: chapterIndex)
        memoryCache.removeValue(forKey: key)
        try? FileManager.default.removeItem(at: fileURL(bookID: bookID, chapterIndex: chapterIndex))
    }

    /// Applies the chapter/paragraph ambient soundscape when the user opted into automatic scene cues.
    func applyAmbientCueIfEnabled(bookID: UUID, chapterIndex: Int, paragraphIndex: Int) {
        guard autoDriveAmbientScene,
              let script = cachedScript(bookID: bookID, chapterIndex: chapterIndex) else { return }
        let cue = script.ambientCue(forParagraphIndex: paragraphIndex)
        guard let soundID = cue.ambientSoundID else { return }
        let store = AmbientSoundStore.shared
        if !store.isEnabled {
            store.isEnabled = true
        }
        if store.selectedSoundID != soundID {
            store.selectedSoundID = soundID
        }
    }

    /// Zero-latency offline chapter director: segments paragraphs, infers speakers/emotions/scenes, and locks cast voices.
    @discardableResult
    func buildLocalScript(
        bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphs: [String],
        knownCharacters: [String],
        engineConfig: TTSEngineConfigSnapshot? = nil,
        savedCustomProfiles: [CustomHTTPTTSConfig] = []
    ) -> AudioDramaChapterScript {
        let script = Self.composeLocalScript(
            bookID: bookID,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            paragraphs: paragraphs,
            knownCharacters: knownCharacters
        )
        saveScript(script)
        lockCast(script: script, chapterText: paragraphs.joined(separator: "\n"), engineConfig: engineConfig, savedCustomProfiles: savedCustomProfiles)
        statusMessage = "已完成本章极速剧本化：\(script.castNames.count) 位角色 · 场景「\(script.dominantAmbient.displayName)」"
        errorMessage = nil
        return script
    }

    /// AI chapter script director: sends dialogue paragraphs to configured LLM to disambiguate speakers,
    /// emotion cues, and ambient scenes, while preserving original novel prose 100% verbatim.
    @discardableResult
    func generateAIScript(
        bookID: UUID,
        bookTitle: String,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphs: [String],
        knownCharacters: [String],
        engineConfig: TTSEngineConfigSnapshot? = nil,
        savedCustomProfiles: [CustomHTTPTTSConfig] = []
    ) async throws -> AudioDramaChapterScript {
        isDirecting = true
        errorMessage = nil
        statusMessage = "AI 导演正在分析本章对话角色、情绪与环境音效…"
        defer { isDirecting = false }

        let baseline = Self.composeLocalScript(
            bookID: bookID,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            paragraphs: paragraphs,
            knownCharacters: knownCharacters
        )

        let prompt = Self.buildDirectorPrompt(
            bookTitle: bookTitle,
            chapterTitle: chapterTitle,
            paragraphs: paragraphs,
            knownCharacters: knownCharacters
        )

        do {
            let store = AIReadingCompanionStore.shared
            let usage = AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "广播剧剧本导演")
            let reply = try await store.askWithPrompt(
                systemPrompt: prompt.system,
                userPrompt: prompt.user,
                tier: .fast,
                usageContext: usage
            )
            let merged = Self.mergeAIDirectives(reply, into: baseline)
            saveScript(merged)
            lockCast(script: merged, chapterText: paragraphs.joined(separator: "\n"), engineConfig: engineConfig, savedCustomProfiles: savedCustomProfiles)
            statusMessage = "AI 导演精编完成：\(merged.castNames.count) 位角色 · 场景「\(merged.dominantAmbient.displayName)」"
            return merged
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    private func lockCast(
        script: AudioDramaChapterScript,
        chapterText: String,
        engineConfig: TTSEngineConfigSnapshot?,
        savedCustomProfiles: [CustomHTTPTTSConfig]
    ) {
        guard !script.castNames.isEmpty else { return }
        let castStore = TTSMultiCharacterCastStore.shared
        if !castStore.isEnabled {
            castStore.isEnabled = true
        }
        if let engineConfig {
            _ = castStore.autoCastCharacters(
                script.castNames,
                contextText: chapterText,
                for: script.bookID,
                engine: engineConfig.activeEngine,
                narrationVoice: engineConfig.activeEngine == .openAICompat ? engineConfig.openAIVoice : engineConfig.edgeVoiceID
            )
        }
    }

    // MARK: - Pure Nonisolated Script Composition & Parsing (Testable)

    nonisolated static func composeLocalScript(
        bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphs: [String],
        knownCharacters: [String]
    ) -> AudioDramaChapterScript {
        var lines: [AudioDramaScriptLine] = []
        var castOrder: [String] = []
        var castSeen = Set<String>()
        var sceneHistogram: [AudioDramaAmbientScene: Int] = [:]

        for (pIdx, text) in paragraphs.enumerated() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let scene = AudioDramaAmbientScene.detect(in: trimmed)
            if scene != .none {
                sceneHistogram[scene, default: 0] += 1
            }

            let segs = TTSDialogueSplitter.attributedSegments(in: trimmed, knownCharacters: knownCharacters)
                ?? [TTSDialogueSegment(role: .narration, text: trimmed)]
            for seg in segs {
                if let speaker = seg.speakerName?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !speaker.isEmpty,
                   castSeen.insert(speaker).inserted {
                    castOrder.append(speaker)
                }
                lines.append(AudioDramaScriptLine(
                    paragraphIndex: pIdx,
                    role: seg.role == .dialogue ? "dialogue" : "narration",
                    speaker: seg.speakerName,
                    emotion: seg.emotion.rawValue,
                    text: seg.text,
                    ambientCue: scene
                ))
            }
        }

        let dominant = sceneHistogram.max { $0.value < $1.value }?.key ?? .none
        return AudioDramaChapterScript(
            bookID: bookID,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            mode: "local",
            dominantAmbient: dominant,
            castNames: castOrder,
            lines: lines,
            generatedAt: .now
        )
    }

    nonisolated static func buildDirectorPrompt(
        bookTitle: String,
        chapterTitle: String,
        paragraphs: [String],
        knownCharacters: [String]
    ) -> (system: String, user: String) {
        let system = """
        你是「观页」AI 广播剧导演。请为下面的小说章节段落标注每一段的说话人、情绪与环境音效，严禁改写或省略原文。
        严格按每行一条管道分隔格式输出（不要输出多余解释）：
        段落号|说话人(无对话填旁白)|情绪(neutral/whisper/angry/cheerful/sad/tense)|场景(none/nightRain/fireplace/oceanWave/breezeLeaves)
        示例：
        3|林砚|tense|nightRain
        4|旁白|neutral|nightRain
        """

        let castHint = knownCharacters.isEmpty ? "（自动从正文识别）" : knownCharacters.prefix(24).joined(separator: "、")
        let numbered = paragraphs.enumerated().prefix(80).map { idx, text in
            "[\(idx)] \(String(text.prefix(160)))"
        }.joined(separator: "\n")

        let user = """
        书名：《\(bookTitle)》
        章节：\(chapterTitle)
        已知出场人物：\(castHint)

        请仅针对包含对话或明显环境变化的段落输出导演标注：
        \(numbered)
        """
        return (system, user)
    }

    struct DirectorDirective: Equatable, Sendable {
        let paragraphIndex: Int
        let speaker: String?
        let emotion: TTSDialogueEmotionCue
        let ambient: AudioDramaAmbientScene
    }

    nonisolated static func parseAIDirectives(_ reply: String) -> [Int: DirectorDirective] {
        var map: [Int: DirectorDirective] = [:]
        for rawLine in reply.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.contains("|") else { continue }
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count >= 3 else { continue }
            let idxDigits = parts[0].filter(\.isNumber)
            guard let pIdx = Int(idxDigits) else { continue }
            let rawSpeaker = parts[1]
            let speaker: String? = (rawSpeaker.isEmpty || rawSpeaker == "旁白" || rawSpeaker == "无" || rawSpeaker == "-")
                ? nil
                : String(rawSpeaker.prefix(16))
            let emotion = TTSDialogueEmotionCue(rawValue: parts[2].lowercased()) ?? .neutral
            let ambient = parts.count >= 4 ? AudioDramaAmbientScene.parse(parts[3]) : .none
            map[pIdx] = DirectorDirective(paragraphIndex: pIdx, speaker: speaker, emotion: emotion, ambient: ambient)
        }
        return map
    }

    /// Merges LLM director metadata onto the baseline verbatim lines so novel text is NEVER modified.
    nonisolated static func mergeAIDirectives(
        _ reply: String,
        into baseline: AudioDramaChapterScript
    ) -> AudioDramaChapterScript {
        let directives = parseAIDirectives(reply)
        guard !directives.isEmpty else { return baseline }

        var newLines: [AudioDramaScriptLine] = []
        var castOrder: [String] = []
        var castSeen = Set<String>()
        var sceneHistogram: [AudioDramaAmbientScene: Int] = [:]

        for line in baseline.lines {
            if let dir = directives[line.paragraphIndex] {
                let effectiveSpeaker = (line.role == "dialogue") ? (dir.speaker ?? line.speaker) : nil
                let effectiveEmotion = (line.role == "dialogue" && dir.emotion != .neutral) ? dir.emotion.rawValue : line.emotion
                let effectiveAmbient = (dir.ambient != .none) ? dir.ambient : line.ambientCue
                if let sp = effectiveSpeaker, !sp.isEmpty, castSeen.insert(sp).inserted {
                    castOrder.append(sp)
                }
                if effectiveAmbient != .none {
                    sceneHistogram[effectiveAmbient, default: 0] += 1
                }
                newLines.append(AudioDramaScriptLine(
                    id: line.id,
                    paragraphIndex: line.paragraphIndex,
                    role: line.role,
                    speaker: effectiveSpeaker,
                    emotion: effectiveEmotion,
                    text: line.text,
                    ambientCue: effectiveAmbient
                ))
            } else {
                if let sp = line.speaker, !sp.isEmpty, castSeen.insert(sp).inserted {
                    castOrder.append(sp)
                }
                if line.ambientCue != .none {
                    sceneHistogram[line.ambientCue, default: 0] += 1
                }
                newLines.append(line)
            }
        }

        let dominant = sceneHistogram.max { $0.value < $1.value }?.key ?? baseline.dominantAmbient
        return AudioDramaChapterScript(
            bookID: baseline.bookID,
            chapterIndex: baseline.chapterIndex,
            chapterTitle: baseline.chapterTitle,
            mode: "ai",
            dominantAmbient: dominant,
            castNames: castOrder,
            lines: newLines,
            generatedAt: .now
        )
    }
}

// MARK: - SwiftUI Director Card (Embedded in TTSTheaterAndOfflineSheet)

struct AIAudioDramaDirectorCard: View {
    @Environment(\.modelContext) private var modelContext

    let player: TTSPlayer
    let palette: AppSkinPalette

    @State private var engine = AIAudioDramaScriptEngine.shared
    @State private var castStore = TTSMultiCharacterCastStore.shared

    private var activeScript: AudioDramaChapterScript? {
        guard let bookID = player.activeBook?.id else { return nil }
        return engine.cachedScript(bookID: bookID, chapterIndex: player.currentChapterIndex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "theatermasks.fill")
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI 广播剧 2.0 · 章节剧本导演")
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("整章自动分角色、定情绪、配场景白噪音，原文零篡改")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
                if let script = activeScript {
                    Text(script.mode == "ai" ? "AI 精编" : "极速剧本")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                }
            }

            Toggle(isOn: $engine.autoDriveAmbientScene) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("场景白噪音自动联动")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("按剧本场景（夜雨/围炉/江海/竹风）自动切换环境氛围音")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            HStack(spacing: 10) {
                Button {
                    runLocalDirector()
                } label: {
                    Label("极速剧本化", systemImage: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(player.paragraphs.isEmpty || engine.isDirecting)

                Button {
                    runAIDirector()
                } label: {
                    Label(engine.isDirecting ? "导演编排中…" : "AI 导演精编", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(player.paragraphs.isEmpty || engine.isDirecting)
            }

            if !engine.statusMessage.isEmpty {
                Text(engine.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
            if let err = engine.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }

            if let script = activeScript {
                let dialogueLines = script.lines.filter { $0.role == "dialogue" }.prefix(4)
                if !dialogueLines.isEmpty {
                    Divider().opacity(0.35)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("本章剧本预览 · 场景「\(script.dominantAmbient.displayName)」")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                            Spacer()
                            Button("清除剧本") {
                                if let bookID = player.activeBook?.id {
                                    engine.clearScript(bookID: bookID, chapterIndex: player.currentChapterIndex)
                                    engine.statusMessage = ""
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(dialogueLines)) { line in
                            HStack(alignment: .top, spacing: 6) {
                                Text(line.speaker ?? "角色")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(minWidth: 42, alignment: .leading)
                                Text(line.text)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func knownCharacters(for bookID: UUID) -> [String] {
        let archived = BookCharacterStore.entries(
            bookID: bookID,
            throughChapterIndex: player.currentChapterIndex,
            in: modelContext
        ).map(\.name)
        return castStore.resolvedKnownCharacters(
            for: bookID,
            bookTitle: player.activeBook?.title ?? "",
            archivedCharacters: archived
        )
    }

    private func runLocalDirector() {
        guard let bookID = player.activeBook?.id else { return }
        _ = engine.buildLocalScript(
            bookID: bookID,
            chapterIndex: player.currentChapterIndex,
            chapterTitle: player.currentChapterTitle,
            paragraphs: player.paragraphs,
            knownCharacters: knownCharacters(for: bookID),
            engineConfig: player.effectiveEngineSnapshotForActiveBook(),
            savedCustomProfiles: player.engineConfig.savedCustomHTTPProfiles
        )
        engine.applyAmbientCueIfEnabled(
            bookID: bookID,
            chapterIndex: player.currentChapterIndex,
            paragraphIndex: player.currentParagraphIndex
        )
    }

    private func runAIDirector() {
        guard let book = player.activeBook else { return }
        let known = knownCharacters(for: book.id)
        let snapshot = player.effectiveEngineSnapshotForActiveBook()
        let customProfiles = player.engineConfig.savedCustomHTTPProfiles
        Task {
            _ = try? await engine.generateAIScript(
                bookID: book.id,
                bookTitle: book.title,
                chapterIndex: player.currentChapterIndex,
                chapterTitle: player.currentChapterTitle,
                paragraphs: player.paragraphs,
                knownCharacters: known,
                engineConfig: snapshot,
                savedCustomProfiles: customProfiles
            )
            engine.applyAmbientCueIfEnabled(
                bookID: book.id,
                chapterIndex: player.currentChapterIndex,
                paragraphIndex: player.currentParagraphIndex
            )
        }
    }
}
