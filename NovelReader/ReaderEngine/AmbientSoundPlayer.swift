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

        // Seamless cosine crossfade of tail overflow back onto head, then RMS-normalize to a warm, clearly audible bed
        var blended = [Double](repeating: 0, count: totalSamples)
        var sumSquares = 0.0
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
            blended[i] = sample
            sumSquares += sample * sample
        }

        let rms = sqrt(sumSquares / Double(max(totalSamples, 1)))
        // Target ~0.22 RMS (~-13 dBFS) so even default 28% underlay volume is clearly audible without clipping.
        let targetRMS = 0.22
        let gain = rms > 1e-6 ? min(targetRMS / rms, 8.0) : 1.0

        var pcm = [Int16](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            let softClipped = tanh(blended[i] * gain) * 0.92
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
    private(set) var isTTSSessionActive: Bool = false
    private(set) var isControlPanelOpen: Bool = false
    private(set) var activeThemePackID: String? = nil
    private(set) var sleepFadeMultiplier: Float = 1.0
    private(set) var isAudiblyPlaying: Bool = false
    private(set) var currentlyPlayingSoundID: String? = nil
    private(set) var previewingSoundID: String? = nil
    private(set) var lastPlaybackError: String? = nil

    private var player: AVAudioPlayer?
    private var synthCache: [AmbientSoundKind: Data] = [:]
    private var loadTask: Task<Void, Never>?
    private var secondaryPlayer: AVAudioPlayer?
    private var currentlyPlayingSecondaryID: String?
    private var secondaryLoadTask: Task<Void, Never>?
    private var fadeStopTask: Task<Void, Never>?
    private var previewStopTask: Task<Void, Never>?
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?

    init(store: AmbientSoundStore = .shared) {
        self.store = store
        installAudioSessionInterruptionObserver()
    }

    deinit {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var shouldPlay: Bool {
        previewingSoundID != nil || (store.isEnabled && (isReaderActive || isTTSPlaying || isControlPanelOpen))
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

    func setControlPanelOpen(_ open: Bool, themePackID: String? = nil) {
        isControlPanelOpen = open
        if let themePackID {
            activeThemePackID = themePackID
        }
        if !open {
            cancelPreview()
        }
        syncPlayback(fadeDuration: open ? 0.2 : 0.4)
    }

    func setTTSSessionActive(_ active: Bool) {
        isTTSSessionActive = active
    }

    var shouldConfigureAmbientAudioSession: Bool {
        !isTTSPlaying && !isTTSSessionActive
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
        if let secondaryPlayer, secondaryPlayer.isPlaying {
            secondaryPlayer.volume = effectiveSecondaryOutputVolume
        }
    }

    func setSecondarySound(_ item: AmbientSoundItem?) {
        store.secondarySoundID = item?.id
        syncPlayback(fadeDuration: 0.25)
    }

    func setSecondaryVolume(_ value: Double) {
        store.secondaryVolume = value
        if let secondaryPlayer, secondaryPlayer.isPlaying {
            secondaryPlayer.volume = effectiveSecondaryOutputVolume
        }
    }

    func setDuckDuringTTS(_ enabled: Bool) {
        store.duckDuringTTS = enabled
        if let player, player.isPlaying {
            player.setVolume(effectiveOutputVolume, fadeDuration: 0.2)
        }
        if let secondaryPlayer, secondaryPlayer.isPlaying {
            secondaryPlayer.setVolume(effectiveSecondaryOutputVolume, fadeDuration: 0.2)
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
            secondaryLoadTask?.cancel()
            secondaryLoadTask = nil
            stopWithFade(duration: fadeDuration)
            return
        }

        syncSecondaryTrack(fadeDuration: fadeDuration)

        let target = resolvedActiveItem
        let targetVolume = effectiveOutputVolume
        if currentlyPlayingSoundID == target.id, let existing = player {
            if !existing.isPlaying {
                configureAudioSessionIfNeeded()
                existing.volume = fadeDuration > 0.05 ? max(0.02, targetVolume * 0.15) : targetVolume
                existing.prepareToPlay()
                if existing.play() {
                    if fadeDuration > 0.05 {
                        existing.setVolume(targetVolume, fadeDuration: fadeDuration)
                    }
                    lastPlaybackError = nil
                    isAudiblyPlaying = true
                }
            } else {
                existing.setVolume(targetVolume, fadeDuration: fadeDuration)
                isAudiblyPlaying = true
            }
            return
        }

        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let nextPlayer = await self.preparePlayer(for: target)
            guard !Task.isCancelled, self.shouldPlay, self.resolvedActiveItem.id == target.id else { return }
            guard let nextPlayer else {
                self.lastPlaybackError = "音频解码失败：\(target.name)"
                self.stopWithFade(duration: 0.2)
                return
            }

            if let old = self.player {
                old.stop()
            }
            self.configureAudioSessionIfNeeded()
            let outputVol = self.effectiveOutputVolume
            nextPlayer.numberOfLoops = -1
            // Avoid starting at 0.0 + immediate setVolume(fadeDuration:) which can stall silent on iOS AVAudioPlayer.
            nextPlayer.volume = fadeDuration > 0.05 ? max(0.02, outputVol * 0.15) : outputVol
            nextPlayer.prepareToPlay()
            if nextPlayer.play() {
                if fadeDuration > 0.05 {
                    nextPlayer.setVolume(outputVol, fadeDuration: fadeDuration)
                }
                self.player = nextPlayer
                self.currentlyPlayingSoundID = target.id
                self.isAudiblyPlaying = true
                self.lastPlaybackError = nil
            } else {
                self.lastPlaybackError = "音频会话未能启动播放"
                AppDiagnosticLog.shared.warn(.audio, "伴读白噪音启动失败：AVAudioPlayer.play() 返回 false (\(target.name))")
            }
        }
    }

    private var ttsDuckMultiplier: Float {
        (store.duckDuringTTS && isTTSPlaying) ? 0.45 : 1.0
    }

    private var effectiveOutputVolume: Float {
        let base = Float(min(max(store.volume, 0.05), 1.0))
        return base * sleepFadeMultiplier * ttsDuckMultiplier
    }

    private var effectiveSecondaryOutputVolume: Float {
        let base = Float(min(max(store.secondaryVolume, 0.05), 1.0))
        return base * sleepFadeMultiplier * ttsDuckMultiplier
    }

    private func syncSecondaryTrack(fadeDuration: TimeInterval) {
        let primaryID = resolvedActiveItem.id
        guard previewingSoundID == nil,
              let secID = store.secondarySoundID,
              !secID.isEmpty,
              secID != primaryID,
              let secItem = store.item(forID: secID) else {
            secondaryLoadTask?.cancel()
            secondaryLoadTask = nil
            secondaryPlayer?.stop()
            secondaryPlayer = nil
            currentlyPlayingSecondaryID = nil
            return
        }

        let targetVol = effectiveSecondaryOutputVolume
        if currentlyPlayingSecondaryID == secItem.id, let existing = secondaryPlayer {
            if !existing.isPlaying {
                existing.volume = fadeDuration > 0.05 ? max(0.02, targetVol * 0.15) : targetVol
                existing.prepareToPlay()
                if existing.play(), fadeDuration > 0.05 {
                    existing.setVolume(targetVol, fadeDuration: fadeDuration)
                }
            } else {
                existing.setVolume(targetVol, fadeDuration: fadeDuration)
            }
            return
        }

        secondaryLoadTask?.cancel()
        secondaryLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let nextSec = await self.preparePlayer(for: secItem)
            guard !Task.isCancelled, self.shouldPlay, self.store.secondarySoundID == secItem.id else { return }
            guard let nextSec else { return }
            self.secondaryPlayer?.stop()
            let vol = self.effectiveSecondaryOutputVolume
            nextSec.numberOfLoops = -1
            nextSec.volume = fadeDuration > 0.05 ? max(0.02, vol * 0.15) : vol
            nextSec.prepareToPlay()
            if nextSec.play() {
                if fadeDuration > 0.05 {
                    nextSec.setVolume(vol, fadeDuration: fadeDuration)
                }
                self.secondaryPlayer = nextSec
                self.currentlyPlayingSecondaryID = secItem.id
            }
        }
    }

    private func stopWithFade(duration: TimeInterval) {
        secondaryPlayer?.stop()
        secondaryPlayer = nil
        currentlyPlayingSecondaryID = nil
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
        // When TTS/Audiobook session is active (even while paused), TTSPlayer owns the `.playback` session
        // so lock-screen / AirPods resume controls stay intact; never downgrade to `.mixWithOthers`.
        guard shouldConfigureAmbientAudioSession else { return }
        TTSAudioSession.sharedQueue.async {
            let session = AVAudioSession.sharedInstance()
            do {
                // Use `.playback` + `.mixWithOthers` so user-enabled white noise plays audibly even
                // when the iPhone ringer/silent switch is muted, while still mixing cleanly with other audio.
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true, options: [])
            } catch {
                Task { @MainActor in
                    AppDiagnosticLog.shared.warn(.audio, "伴读白噪音激活音频会话失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func installAudioSessionInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            let rawOpts = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    self.isAudiblyPlaying = false
                case .ended:
                    if opts.contains(.shouldResume), self.shouldPlay {
                        self.syncPlayback(fadeDuration: 0.25)
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func preparePlayer(for item: AmbientSoundItem) async -> AVAudioPlayer? {
        if item.isBuiltIn {
            let wavData: Data?
            if let cached = synthCache[item.kind] {
                wavData = cached
            } else {
                let kind = item.kind
                let generated: Data? = await Task.detached(priority: .userInitiated) {
                    ProceduralAmbientSynth.synthesizeWAVData(for: kind)
                }.value
                if let generated {
                    synthCache[kind] = generated
                }
                wavData = generated
            }
            guard let wavData else { return nil }
            do {
                return try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            } catch {
                AppDiagnosticLog.shared.warn(.audio, "内置白噪音解码失败（\(item.name)）：\(error.localizedDescription)")
                return nil
            }
        }
        guard let url = store.audioFileURL(for: item) else { return nil }
        do {
            return try AVAudioPlayer(contentsOf: url)
        } catch {
            AppDiagnosticLog.shared.warn(.audio, "自定义白噪音解码失败（\(item.name)）：\(error.localizedDescription)")
            return nil
        }
    }
}
