import AVFoundation
import Foundation
import Observation

/// Offline procedural seamless-loop WAV synthesizer for built-in ambient soundscapes.
/// Generates zero-click 8-second 22.05kHz 16-bit mono PCM WAV buffers off the main thread.
enum ProceduralAmbientSynth {
    private static let sampleRate: Int = 22_050
    private static let loopSeconds: Int = 8
    private static let crossfadeSamples: Int = 13_230 // 0.6s cosine crossfade

    private struct SplitMix64 {
        var state: UInt64
        mutating func nextUniform() -> Double {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            z = z ^ (z >> 31)
            return Double(z >> 11) * (1.0 / 9007199254740992.0) * 2.0 - 1.0
        }
    }

    static func synthesizeWAVData(for kind: AmbientSoundKind) -> Data? {
        guard kind.isBuiltIn else { return nil }
        let totalSamples = sampleRate * loopSeconds
        let renderSamples = totalSamples + crossfadeSamples
        var raw = [Double](repeating: 0, count: renderSamples)

        var rng = SplitMix64(state: seed(for: kind))
        // Paul Kellet pink-noise filter state
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0
        var lowPass = 0.0
        var highPassPrev = 0.0
        var crackleEnv = 0.0

        for i in 0..<renderSamples {
            let white = rng.nextUniform()
            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.075
            b6 = white * 0.115926

            let t = Double(i) / Double(sampleRate)
            switch kind {
            case .builtInNightRain:
                // Warm steady rain bed + gentle roof pattering micro-transients
                lowPass = lowPass * 0.82 + pink * 0.18
                let dropTrigger = rng.nextUniform()
                if dropTrigger > 0.9975 {
                    crackleEnv = 0.22 * (0.5 + 0.5 * rng.nextUniform())
                }
                crackleEnv *= 0.972
                let high = (white - highPassPrev) * 0.035
                highPassPrev = white
                raw[i] = lowPass * 1.45 + high + crackleEnv * white

            case .builtInFireplace:
                // Deep brownian hearth rumble + soft intermittent wood crackle
                lowPass = lowPass * 0.965 + pink * 0.035
                let flicker = 0.78 + 0.22 * sin(2.0 * .pi * 0.375 * t)
                let spark = rng.nextUniform()
                if spark > 0.9988 {
                    crackleEnv = 0.42
                }
                crackleEnv *= 0.94
                raw[i] = lowPass * 2.6 * flicker + crackleEnv * white

            case .builtInOceanWave:
                // Smooth 1-cycle-per-loop tidal wave envelope (seamless 8s swell)
                lowPass = lowPass * 0.88 + pink * 0.12
                let phase = 2.0 * .pi * (Double(i) / Double(totalSamples))
                let swell = 0.28 + 0.72 * pow(0.5 - 0.5 * cos(phase), 1.6)
                let foam = (pink - lowPass) * 0.35 * swell
                raw[i] = (lowPass * 1.9 + foam) * swell

            case .builtInBreezeLeaves:
                // Band-pass leaf rustle with dual slow LFOs completing integer cycles per 8s
                lowPass = lowPass * 0.86 + pink * 0.14
                let band = pink - lowPass * 0.55
                let phase1 = 2.0 * .pi * (Double(i) / Double(totalSamples))
                let phase2 = 2.0 * .pi * 2.0 * (Double(i) / Double(totalSamples))
                let gust = 0.42 + 0.36 * (0.5 - 0.5 * cos(phase1)) + 0.22 * (0.5 + 0.5 * sin(phase2))
                raw[i] = band * 1.15 * gust

            case .customAudio:
                raw[i] = 0
            }
        }

        // Seamless cosine crossfade of tail overflow back onto head
        var pcm = [Int16](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            let sample: Double
            if i < crossfadeSamples {
                let frac = Double(i) / Double(crossfadeSamples)
                let fadeIn = 0.5 - 0.5 * cos(.pi * frac)
                let fadeOut = 1.0 - fadeIn
                sample = raw[i] * fadeIn + raw[totalSamples + i] * fadeOut
            } else {
                sample = raw[i]
            }
            let softClipped = tanh(sample * 1.15) * 0.85
            pcm[i] = Int16(max(-32767.0, min(32767.0, softClipped * 32767.0)))
        }

        return encodeMonoWAV(pcmSamples: pcm, sampleRate: sampleRate)
    }

    private static func seed(for kind: AmbientSoundKind) -> UInt64 {
        switch kind {
        case .builtInNightRain: return 0x5241494E_0001
        case .builtInFireplace: return 0x46495245_0002
        case .builtInOceanWave: return 0x57415645_0003
        case .builtInBreezeLeaves: return 0x57494E44_0004
        case .customAudio: return 0x0001
        }
    }

    private static func encodeMonoWAV(pcmSamples: [Int16], sampleRate: Int) -> Data {
        let dataByteCount = UInt32(pcmSamples.count * 2)
        let riffChunkSize = UInt32(36) + dataByteCount
        let byteRate = UInt32(sampleRate * 2)

        var data = Data(capacity: 44 + Int(dataByteCount))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLE(riffChunkSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLE(UInt32(16), to: &data)                   // PCM chunk size
        appendLE(UInt16(1), to: &data)                    // PCM format
        appendLE(UInt16(1), to: &data)                    // Mono
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(byteRate, to: &data)
        appendLE(UInt16(2), to: &data)                    // Block align
        appendLE(UInt16(16), to: &data)                   // Bits per sample
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLE(dataByteCount, to: &data)
        pcmSamples.withUnsafeBytes { rawBuf in
            data.append(contentsOf: rawBuf)
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

/// Manages looping ambient soundscape playback mixed cleanly underneath reading or TTS speech.
/// Lifecycle: plays inside ReaderView or while background TTS is active; fades out smoothly on exit
/// or when the TTS sleep timer fades out.
@Observable
@MainActor
final class AmbientSoundPlayer {
    static let shared = AmbientSoundPlayer()

    let store: AmbientSoundStore

    private(set) var isReaderActive: Bool = false
    private(set) var isTTSPlaying: Bool = false
    private(set) var activeThemePackID: String? = nil
    private(set) var sleepFadeMultiplier: Float = 1.0
    private(set) var isAudiblyPlaying: Bool = false
    private(set) var currentlyPlayingSoundID: String? = nil
    private(set) var previewingSoundID: String? = nil

    private var player: AVAudioPlayer?
    private var synthCache: [AmbientSoundKind: Data] = [:]
    private var loadTask: Task<Void, Never>?
    private var fadeStopTask: Task<Void, Never>?
    private var previewStopTask: Task<Void, Never>?

    init(store: AmbientSoundStore = .shared) {
        self.store = store
    }

    var shouldPlay: Bool {
        previewingSoundID != nil || (store.isEnabled && (isReaderActive || isTTSPlaying))
    }

    var resolvedActiveItem: AmbientSoundItem {
        if let previewID = previewingSoundID, let preview = store.item(forID: previewID) {
            return preview
        }
        return store.resolvedSound(forThemePackID: activeThemePackID)
    }

    func setReaderActive(_ active: Bool, themePackID: String?) {
        isReaderActive = active
        activeThemePackID = themePackID
        if !active {
            cancelPreview()
        }
        syncPlayback(fadeDuration: active ? 0.35 : 0.6)
    }

    /// Updates theme binding context. Never flips `store.isEnabled` on; if already playing,
    /// smoothly switches track to the new theme's bound sound (or falls back to user selection).
    func setActiveThemePackID(_ packID: String?) {
        guard activeThemePackID != packID else { return }
        activeThemePackID = packID
        syncPlayback(fadeDuration: 0.35)
    }

    func setTTSPlaybackActive(_ playing: Bool) {
        guard isTTSPlaying != playing else { return }
        isTTSPlaying = playing
        if !playing {
            sleepFadeMultiplier = 1.0
        }
        syncPlayback(fadeDuration: playing ? 0.25 : 0.6)
    }

    func setSleepFadeMultiplier(_ multiplier: Float) {
        let clamped = min(max(multiplier, 0.0), 1.0)
        sleepFadeMultiplier = clamped
        if let player, player.isPlaying {
            player.volume = effectiveOutputVolume
        }
    }

    func setEnabled(_ enabled: Bool) {
        store.isEnabled = enabled
        if !enabled {
            cancelPreview()
        }
        syncPlayback(fadeDuration: enabled ? 0.25 : 0.45)
    }

    func setVolume(_ volume: Double) {
        store.volume = volume
        if let player, player.isPlaying {
            player.volume = effectiveOutputVolume
        }
    }

    func selectSound(_ item: AmbientSoundItem) {
        store.selectedSoundID = item.id
        // If current theme had a bound override and user explicitly picks another sound in reader,
        // keep theme binding untouched unless edited in Theme Editor; reflect selection via override.
        if let packID = activeThemePackID, store.boundSoundID(forThemePackID: packID) != nil {
            store.bindSound(item.id, forThemePackID: packID)
        }
        syncPlayback(fadeDuration: 0.25)
    }

    /// Plays a brief 4-second audition snippet outside ReaderView (e.g. inside Theme Editor).
    func previewSound(_ item: AmbientSoundItem) {
        previewStopTask?.cancel()
        if previewingSoundID == item.id {
            cancelPreview()
            syncPlayback(fadeDuration: 0.25)
            return
        }
        previewingSoundID = item.id
        syncPlayback(fadeDuration: 0.2)
        previewStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            self.previewingSoundID = nil
            self.syncPlayback(fadeDuration: 0.4)
        }
    }

    func cancelPreview() {
        previewStopTask?.cancel()
        previewStopTask = nil
        previewingSoundID = nil
    }

    func syncPlayback(fadeDuration: TimeInterval = 0.3) {
        fadeStopTask?.cancel()
        fadeStopTask = nil

        guard shouldPlay else {
            loadTask?.cancel()
            loadTask = nil
            stopWithFade(duration: fadeDuration)
            return
        }

        let target = resolvedActiveItem
        if currentlyPlayingSoundID == target.id, let existing = player {
            if !existing.isPlaying {
                configureAudioSessionIfNeeded()
                existing.volume = 0
                existing.play()
            }
            existing.setVolume(effectiveOutputVolume, fadeDuration: fadeDuration)
            isAudiblyPlaying = true
            return
        }

        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let nextPlayer = await self.preparePlayer(for: target)
            guard !Task.isCancelled, self.shouldPlay, self.resolvedActiveItem.id == target.id else { return }
            guard let nextPlayer else {
                self.stopWithFade(duration: 0.2)
                return
            }

            if let old = self.player {
                old.stop()
            }
            self.configureAudioSessionIfNeeded()
            nextPlayer.numberOfLoops = -1
            nextPlayer.volume = 0
            nextPlayer.prepareToPlay()
            if nextPlayer.play() {
                nextPlayer.setVolume(self.effectiveOutputVolume, fadeDuration: fadeDuration)
                self.player = nextPlayer
                self.currentlyPlayingSoundID = target.id
                self.isAudiblyPlaying = true
            }
        }
    }

    private var effectiveOutputVolume: Float {
        let base = Float(min(max(store.volume, 0.05), 1.0))
        return base * sleepFadeMultiplier
    }

    private func stopWithFade(duration: TimeInterval) {
        guard let active = player else {
            isAudiblyPlaying = false
            currentlyPlayingSoundID = nil
            return
        }
        if duration > 0.05 && active.isPlaying {
            active.setVolume(0, fadeDuration: duration)
            let tokenPlayer = active
            fadeStopTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(duration * 1000) + 40))
                guard let self, !Task.isCancelled, !self.shouldPlay, self.player === tokenPlayer else { return }
                tokenPlayer.stop()
                self.player = nil
                self.isAudiblyPlaying = false
                self.currentlyPlayingSoundID = nil
            }
        } else {
            active.stop()
            player = nil
            isAudiblyPlaying = false
            currentlyPlayingSoundID = nil
        }
    }

    private func configureAudioSessionIfNeeded() {
        // When TTS/Audiobook is active, TTSPlayer owns the `.playback` session; leave it undisturbed.
        guard !isTTSPlaying else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true, options: [])
    }

    private func preparePlayer(for item: AmbientSoundItem) async -> AVAudioPlayer? {
        if item.isBuiltIn {
            if let cached = synthCache[item.kind] {
                return try? AVAudioPlayer(data: cached)
            }
            let kind = item.kind
            let wavData: Data? = await Task.detached(priority: .userInitiated) {
                ProceduralAmbientSynth.synthesizeWAVData(for: kind)
            }.value
            if let wavData {
                synthCache[kind] = wavData
                return try? AVAudioPlayer(data: wavData)
            }
            return nil
        }
        guard let url = store.audioFileURL(for: item) else { return nil }
        return try? AVAudioPlayer(contentsOf: url)
    }
}
