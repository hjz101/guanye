import AVFoundation
import CoreHaptics
import Foundation
import NaturalLanguage
import Observation
import UIKit

// MARK: - Paper Foley Style

enum PaperFoleyStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case xuanPaper
    case hardcover
    case vintageBook

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xuanPaper: return "宣纸轻翻"
        case .hardcover: return "精装硬壳"
        case .vintageBook: return "旧书脆响"
        }
    }

    var subtitle: String {
        switch self {
        case .xuanPaper: return "柔和绵软的高频纤维轻擦声"
        case .hardcover: return "沉稳厚实的铜版纸翻折声"
        case .vintageBook: return "干爽清脆的古旧书页沙沙声"
        }
    }
}

// MARK: - Bionic Reading Engine

enum BionicReadingEngine {
    /// Computes UTF-16 `NSRange` slices to emphasize for both Chinese (word-tokenized via `NLTokenizer`)
    /// and Latin/English words (first ~40% of each word). Runs completely offline.
    static func boldUTF16Ranges(in text: String, strength: Double = 0.45) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let clamped = min(max(strength, 0.25), 0.70)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var ranges: [NSRange] = []
        let nsText = text as NSString

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { tokenRange, _ in
            let token = String(text[tokenRange])
            let count = token.count
            guard count >= 2 else { return true }
            let leadCount: Int
            if token.unicodeScalars.first.map({ $0.value >= 0x4E00 && $0.value <= 0x9FFF }) == true {
                // CJK word: bold the first 1 char (or 2 chars for 4+ char idioms)
                leadCount = count >= 4 && clamped >= 0.45 ? 2 : 1
            } else {
                leadCount = max(1, Int(ceil(Double(count) * clamped)))
            }
            guard let endIdx = text.index(tokenRange.lowerBound, offsetBy: leadCount, limitedBy: tokenRange.upperBound) else {
                return true
            }
            let nsRange = NSRange(tokenRange.lowerBound..<endIdx, in: text)
            if nsRange.location != NSNotFound, nsRange.length > 0, nsRange.location + nsRange.length <= nsText.length {
                ranges.append(nsRange)
            }
            return true
        }
        return ranges
    }
}

// MARK: - Dynamic Scene Ambience Classifier

enum SceneAmbienceMood: String, Sendable {
    case rain
    case fireplace
    case ocean
    case breeze
    case tension
    case neutral

    var displayName: String {
        switch self {
        case .rain: return "雨夜微澜"
        case .fireplace: return "炉火客栈"
        case .ocean: return "江海潮声"
        case .breeze: return "竹林晚风"
        case .tension: return "肃杀对峙"
        case .neutral: return "静谧阅读"
        }
    }

    var mappedSoundKind: AmbientSoundKind? {
        switch self {
        case .rain: return .builtInNightRain
        case .fireplace: return .builtInFireplace
        case .ocean: return .builtInOceanWave
        case .breeze: return .builtInBreezeLeaves
        case .tension, .neutral: return nil
        }
    }
}

enum SceneAmbienceClassifier {
    private static let rainKeywords = ["大雨", "暴雨", "细雨", "雨夜", "雷鸣", "闪电", "雨滴", "滂沱", "雨声", "阴雨", "阵雨"]
    private static let fireKeywords = ["篝火", "炉火", "客栈", "酒馆", "壁炉", "火光", "柴火", "茶馆", "烛火", "灯火"]
    private static let oceanKeywords = ["海浪", "大海", "海风", "渡口", "孤舟", "江水", "涛声", "惊涛", "海岸", "船舱"]
    private static let breezeKeywords = ["竹林", "微风", "树叶", "山风", "林间", "清风", "荒野", "月色", "落叶", "松涛"]
    private static let tensionKeywords = ["杀气", "剑拔弩张", "血战", "轰然", "剧震", "危急", "生死", "绝杀", "冷汗", "心跳"]

    static func classify(chapterText: String) -> SceneAmbienceMood {
        let sample = String(chapterText.prefix(2400))
        guard !sample.isEmpty else { return .neutral }
        let scores: [(SceneAmbienceMood, Int)] = [
            (.rain, score(sample, rainKeywords)),
            (.fireplace, score(sample, fireKeywords)),
            (.ocean, score(sample, oceanKeywords)),
            (.breeze, score(sample, breezeKeywords)),
            (.tension, score(sample, tensionKeywords))
        ]
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 >= 2 else {
            return .neutral
        }
        return best.0
    }

    private static func score(_ text: String, _ keywords: [String]) -> Int {
        var total = 0
        for kw in keywords {
            var searchStart = text.startIndex
            while let range = text.range(of: kw, range: searchStart..<text.endIndex) {
                total += 1
                searchStart = range.upperBound
                if total >= 12 { return total }
            }
        }
        return total
    }
}

// MARK: - Paper Foley & Tactile Engine

@MainActor
final class PaperFoleyEngine {
    static let shared = PaperFoleyEngine()

    private var wavCache: [PaperFoleyStyle: Data] = [:]
    private var activePlayer: AVAudioPlayer?
    private var hapticEngine: CHHapticEngine?

    private init() {
        prepareHapticsIfSupported()
    }

    func playPageTurnFeedback(store: ReadingEnhancementStore) {
        if store.paperHapticsEnabled {
            triggerHaptic(style: store.paperFoleyStyle)
        }
        guard store.paperFoleyEnabled else { return }
        if store.paperFoleyHeadphonesOnly && !Self.isHeadphoneOutputActive() {
            return
        }
        let style = store.paperFoleyStyle
        let data: Data
        if let cached = wavCache[style] {
            data = cached
        } else {
            let synthesized = Self.synthesizePaperTurnWAV(style: style)
            wavCache[style] = synthesized
            data = synthesized
        }
        do {
            let player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
            player.volume = Float(min(max(store.paperFoleyVolume, 0.1), 1.0))
            player.prepareToPlay()
            player.play()
            activePlayer = player
        } catch {
            // Silently ignore audio route errors during fast page turns
        }
    }

    func triggerTensionPulse() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.45)
    }

    private func triggerHaptic(style: PaperFoleyStyle) {
        if CHHapticEngine.capabilitiesForHardware().supportsHaptics, let engine = hapticEngine {
            do {
                try engine.start()
                let intensity: Float
                let sharpness: Float
                switch style {
                case .xuanPaper: intensity = 0.32; sharpness = 0.28
                case .hardcover: intensity = 0.58; sharpness = 0.45
                case .vintageBook: intensity = 0.44; sharpness = 0.72
                }
                let event = CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                    ],
                    relativeTime: 0
                )
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                let player = try engine.makePlayer(withPattern: pattern)
                try player.start(atTime: 0)
                return
            } catch {
                // Fallback to UIKit feedback generator
            }
        }
        let generator = UIImpactFeedbackGenerator(style: style == .hardcover ? .medium : .light)
        generator.impactOccurred(intensity: style == .xuanPaper ? 0.42 : 0.65)
    }

    private func prepareHapticsIfSupported() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        hapticEngine = try? CHHapticEngine()
        hapticEngine?.isAutoShutdownEnabled = true
    }

    static func isHeadphoneOutputActive() -> Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { port in
            port.portType == .headphones ||
            port.portType == .bluetoothA2DP ||
            port.portType == .bluetoothLE ||
            port.portType == .bluetoothHFP ||
            port.portType == .usbAudio
        }
    }

    /// Synthesizes a realistic ~135ms paper-turn swish WAV procedurally (zero bundle asset needed).
    private static func synthesizePaperTurnWAV(style: PaperFoleyStyle) -> Data {
        let sampleRate = 22_050
        let durationMs: Int
        let cutoffAlpha: Double
        let peakGain: Double
        switch style {
        case .xuanPaper:
            durationMs = 150; cutoffAlpha = 0.35; peakGain = 0.30
        case .hardcover:
            durationMs = 120; cutoffAlpha = 0.18; peakGain = 0.45
        case .vintageBook:
            durationMs = 135; cutoffAlpha = 0.62; peakGain = 0.38
        }
        let count = sampleRate * durationMs / 1000
        var pcm = [Int16](repeating: 0, count: count)
        var seed: UInt64 = style == .xuanPaper ? 0x101 : (style == .hardcover ? 0x202 : 0x303)
        var lp = 0.0
        var prev = 0.0
        for i in 0..<count {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let white = Double(Int64(bitPattern: seed) >> 33) / Double(Int32.max)
            lp = lp + cutoffAlpha * (white - lp)
            let hp = lp - prev * 0.72
            prev = lp
            let frac = Double(i) / Double(max(count - 1, 1))
            // Smooth rise-peak-decay paper rustle envelope
            let env = sin(.pi * pow(frac, 0.72)) * (1.0 - 0.35 * frac)
            let sample = tanh(hp * env * peakGain * 4.2) * 0.85
            pcm[i] = Int16(max(-32767.0, min(32767.0, sample * 32767.0)))
        }
        return encodeMonoWAV(pcm: pcm, sampleRate: sampleRate)
    }

    private static func encodeMonoWAV(pcm: [Int16], sampleRate: Int) -> Data {
        let dataBytes = UInt32(pcm.count * 2)
        let riffSize = UInt32(36) + dataBytes
        let byteRate = UInt32(sampleRate * 2)
        var data = Data(capacity: 44 + Int(dataBytes))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
        appendLE(riffSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45, 0x66, 0x6D, 0x74, 0x20])
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(byteRate, to: &data)
        appendLE(UInt16(2), to: &data)
        appendLE(UInt16(16), to: &data)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
        appendLE(dataBytes, to: &data)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ val: T, to data: inout Data) {
        var le = val.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - ReadingEnhancementStore

@Observable
@MainActor
final class ReadingEnhancementStore {
    static let shared = ReadingEnhancementStore()

    private enum Keys {
        static let bionicEnabled = "reader.enhance.bionicEnabled.v1"
        static let bionicStrength = "reader.enhance.bionicStrength.v1"
        static let rulerEnabled = "reader.enhance.rulerEnabled.v1"
        static let rulerHeight = "reader.enhance.rulerHeight.v1"
        static let rulerDimOpacity = "reader.enhance.rulerDimOpacity.v1"
        static let rulerYFraction = "reader.enhance.rulerYFraction.v1"
        static let sceneAmbienceEnabled = "reader.enhance.sceneAmbience.v1"
        static let paperFoleyEnabled = "reader.enhance.paperFoleyEnabled.v1"
        static let paperFoleyStyle = "reader.enhance.paperFoleyStyle.v1"
        static let paperFoleyHeadphonesOnly = "reader.enhance.paperFoleyHeadphonesOnly.v1"
        static let paperFoleyVolume = "reader.enhance.paperFoleyVolume.v1"
        static let paperHapticsEnabled = "reader.enhance.paperHapticsEnabled.v1"
        static let rsvpWPM = "reader.enhance.rsvpWPM.v1"
    }

    private let defaults: UserDefaults

    var bionicReadingEnabled: Bool {
        didSet { defaults.set(bionicReadingEnabled, forKey: Keys.bionicEnabled) }
    }
    var bionicStrength: Double {
        didSet { defaults.set(bionicStrength, forKey: Keys.bionicStrength) }
    }

    var readingRulerEnabled: Bool {
        didSet { defaults.set(readingRulerEnabled, forKey: Keys.rulerEnabled) }
    }
    var readingRulerHeight: Double {
        didSet { defaults.set(readingRulerHeight, forKey: Keys.rulerHeight) }
    }
    var readingRulerDimOpacity: Double {
        didSet { defaults.set(readingRulerDimOpacity, forKey: Keys.rulerDimOpacity) }
    }
    var readingRulerYFraction: Double {
        didSet { defaults.set(readingRulerYFraction, forKey: Keys.rulerYFraction) }
    }

    var sceneAmbienceAutoEnabled: Bool {
        didSet { defaults.set(sceneAmbienceAutoEnabled, forKey: Keys.sceneAmbienceEnabled) }
    }
    private(set) var detectedSceneMood: SceneAmbienceMood = .neutral

    var paperFoleyEnabled: Bool {
        didSet { defaults.set(paperFoleyEnabled, forKey: Keys.paperFoleyEnabled) }
    }
    var paperFoleyStyle: PaperFoleyStyle {
        didSet { defaults.set(paperFoleyStyle.rawValue, forKey: Keys.paperFoleyStyle) }
    }
    var paperFoleyHeadphonesOnly: Bool {
        didSet { defaults.set(paperFoleyHeadphonesOnly, forKey: Keys.paperFoleyHeadphonesOnly) }
    }
    var paperFoleyVolume: Double {
        didSet { defaults.set(paperFoleyVolume, forKey: Keys.paperFoleyVolume) }
    }
    var paperHapticsEnabled: Bool {
        didSet { defaults.set(paperHapticsEnabled, forKey: Keys.paperHapticsEnabled) }
    }

    var rsvpWordsPerMinute: Int {
        didSet { defaults.set(rsvpWordsPerMinute, forKey: Keys.rsvpWPM) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.bionicReadingEnabled = defaults.bool(forKey: Keys.bionicEnabled)
        let savedStrength = defaults.double(forKey: Keys.bionicStrength)
        self.bionicStrength = savedStrength > 0 ? savedStrength : 0.45
        self.readingRulerEnabled = defaults.bool(forKey: Keys.rulerEnabled)
        let savedRulerH = defaults.double(forKey: Keys.rulerHeight)
        self.readingRulerHeight = savedRulerH > 20 ? savedRulerH : 112
        let savedDim = defaults.object(forKey: Keys.rulerDimOpacity) as? Double
        self.readingRulerDimOpacity = savedDim ?? 0.36
        let savedY = defaults.object(forKey: Keys.rulerYFraction) as? Double
        self.readingRulerYFraction = savedY ?? 0.42
        self.sceneAmbienceAutoEnabled = defaults.bool(forKey: Keys.sceneAmbienceEnabled)
        self.paperFoleyEnabled = defaults.bool(forKey: Keys.paperFoleyEnabled)
        self.paperFoleyStyle = PaperFoleyStyle(rawValue: defaults.string(forKey: Keys.paperFoleyStyle) ?? "") ?? .xuanPaper
        self.paperFoleyHeadphonesOnly = defaults.object(forKey: Keys.paperFoleyHeadphonesOnly) as? Bool ?? true
        let savedVol = defaults.double(forKey: Keys.paperFoleyVolume)
        self.paperFoleyVolume = savedVol > 0 ? savedVol : 0.55
        self.paperHapticsEnabled = defaults.object(forKey: Keys.paperHapticsEnabled) as? Bool ?? false
        let savedWPM = defaults.integer(forKey: Keys.rsvpWPM)
        self.rsvpWordsPerMinute = savedWPM >= 200 ? savedWPM : 520
    }

    /// Evaluates current chapter text and gently crossfades `AmbientSoundPlayer` if Dynamic Scene Ambience is enabled.
    func applyDynamicSceneAmbienceIfNeeded(for chapterText: String) {
        let mood = SceneAmbienceClassifier.classify(chapterText: chapterText)
        detectedSceneMood = mood
        guard sceneAmbienceAutoEnabled else { return }
        if mood == .tension {
            PaperFoleyEngine.shared.triggerTensionPulse()
            return
        }
        guard let targetKind = mood.mappedSoundKind else { return }
        let ambientStore = AmbientSoundStore.shared
        if let targetItem = ambientStore.allSounds.first(where: { $0.kind == targetKind }) {
            if !ambientStore.isEnabled {
                AmbientSoundPlayer.shared.setEnabled(true)
            }
            AmbientSoundPlayer.shared.selectSound(targetItem)
        }
    }
}
