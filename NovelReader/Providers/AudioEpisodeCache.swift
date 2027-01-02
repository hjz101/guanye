import AVFoundation
import Foundation
import MediaToolbox

/// Disk cache for online audiobook episodes (`.legadoAudio`) stored under `Caches/NovelReader/AudioCache/<bookID>/`.
final class AudioEpisodeCache: @unchecked Sendable {
    static let shared = AudioEpisodeCache()
    static let didChange = Notification.Name("AudioEpisodeCache.didChange")

    final class PlaybackFile: Sendable {
        let url: URL
        private let release: @Sendable () -> Void

        fileprivate init(url: URL, release: @escaping @Sendable () -> Void) {
            self.url = url
            self.release = release
        }

        deinit { release() }
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }
    private let session: URLSession
    private let allowLoopbackForTesting: Bool

    private let flights = SharedMediaFlights<URL?>()
    private let disk: MediaDiskStore
    let cacheDirectory: URL

    init(
        directory: URL? = nil,
        session: URLSession? = nil,
        byteLimit: Int64 = 2 * 1024 * 1024 * 1024,
        allowLoopbackForTesting: Bool = false
    ) {
        self.session = session ?? Self.makeSession()
        self.allowLoopbackForTesting = allowLoopbackForTesting
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDirectory = directory ?? base.appendingPathComponent("NovelReader/AudioCache", isDirectory: true)
        disk = MediaDiskStore(directory: cacheDirectory, byteLimit: byteLimit, fileLimit: .max) {
            $0.lastPathComponent.hasPrefix("ep_") && ["mp3", "m4a", "m4b", "aac", "wav", "flac", "ogg", "mp4"].contains($0.pathExtension)
        }
    }

    static func isCacheableSingleFileStream(_ url: URL) -> Bool {
        !["m3u8", "mpd"].contains(url.pathExtension.lowercased())
    }

    func bookFolder(for bookID: UUID) -> URL { cacheDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true) }

    func cachedFileURL(bookID: UUID, chapterIndex: Int) -> URL? {
        disk.find(in: bookFolder(for: bookID), prefix: String(format: "ep_%05d.", chapterIndex), minimumSize: 1024)
    }

    /// Lookup and pin are atomic with eviction; the lease lasts as long as its AVPlayer item.
    func playbackFile(bookID: UUID, chapterIndex: Int) -> PlaybackFile? {
        guard let url = disk.find(in: bookFolder(for: bookID), prefix: String(format: "ep_%05d.", chapterIndex), minimumSize: 1024, pin: true) else { return nil }
        return PlaybackFile(url: url) { [disk] in
            disk.unpin(url)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    func cachedIndices(for bookID: UUID) -> Set<Int> {
        Set(disk.allFiles(in: bookFolder(for: bookID), minimumSize: 1024).compactMap { url in
            Int(url.lastPathComponent.dropFirst(3).prefix { $0.isNumber })
        })
    }

    /// Request identity is separate from the offline chapter slot: changed authorization never joins an old download.
    func downloadEpisode(bookID: UUID, chapterIndex: Int, stream: LegadoProvider.ResolvedAudioStream,
                         sourceBaseURL: String? = nil,
                         beforeCommit: (@MainActor @Sendable () throws -> Void)? = nil) async throws -> URL? {
        try Task.checkCancellation()
        guard let scheme = stream.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw BookProviderError.networkError("音频下载地址仅支持 HTTP/HTTPS")
        }
        if !allowLoopbackForTesting {
            guard WebArticleImporter.isAllowedBookSourceURL(stream.url, sourceBaseURL: sourceBaseURL) else {
                throw BookProviderError.networkError("音频下载地址不安全，已拦截")
            }
        }
        guard Self.isCacheableSingleFileStream(stream.url) else { return nil }
        var request = URLRequest(url: stream.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        for key in stream.headers.keys.sorted() { request.setValue(stream.headers[key], forHTTPHeaderField: key) }
        let identity = mediaRequestKey(request)
        let folder = bookFolder(for: bookID)
        let stem = String(format: "ep_%05d", chapterIndex)
        let revision = disk.reserve(target: folder.appendingPathComponent(stem).path, identity: identity)
        let prefix = stem + "." + identity + "."
        let key = "\(bookID.uuidString)|\(chapterIndex)|\(identity)|\(revision.id)" + (beforeCommit == nil ? "" : "|\(UUID())")
        return try await flights.value(for: key) { [self, request] token in
            try token.check()
            if let existing = disk.find(in: folder, prefix: prefix, minimumSize: 1024) { return existing }
            let redirectDelegate = allowLoopbackForTesting ? nil : WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: sourceBaseURL)
            let (temporary, response) = try await session.download(for: request, delegate: redirectDelegate)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try token.check()
            if redirectDelegate?.didBlockRedirect == true {
                throw BookProviderError.networkError("音频重定向目标不安全，已拦截")
            }
            guard let http = response as? HTTPURLResponse else {
                throw BookProviderError.networkError("音频下载响应无效")
            }
            if !(200...299).contains(http.statusCode) {
                throw BookProviderError.networkError("音频下载失败（HTTP \(http.statusCode)）")
            }
            let mime = (response.mimeType ?? "").lowercased()
            guard !mime.contains("mpegurl"), !mime.contains("html"), !mime.contains("json") else { return nil }
            guard (try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 1024 else { return nil }
            let rawExtension = stream.url.pathExtension.lowercased()
            let ext: String
            if ["mp3", "m4a", "m4b", "aac", "wav", "flac", "ogg", "mp4"].contains(rawExtension) {
                ext = rawExtension
            } else {
                ext = mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") ? "m4a" : "mp3"
            }
            let destination = folder.appendingPathComponent(prefix + ext)
            let saved: URL?
            if let beforeCommit {
                // Validation and atomic publication share one MainActor turn. Directory/privacy
                // changes cannot interleave between the identity check and the file move.
                saved = try await MainActor.run {
                    try beforeCommit()
                    return try token.commit { try disk.move(temporary, to: destination, revision: revision) }
                }
            } else {
                saved = try token.commit { try disk.move(temporary, to: destination, revision: revision) }
            }
            NotificationCenter.default.post(name: Self.didChange, object: nil)
            return saved
        }
    }

    func diskCacheSizeBytes() -> Int64 { disk.sizeBytes() }

    func diskCacheSizeBytes(for bookID: UUID) -> Int64 {
        disk.allFiles(in: bookFolder(for: bookID)).reduce(0) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clearCache(for bookID: UUID? = nil) {
        flights.clear(where: { key in bookID.map { key.hasPrefix($0.uuidString + "|") } ?? true }) {
            disk.clear(in: bookID.map(bookFolder(for:)))
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func clearCache(excluding protectedBookID: UUID?) {
        guard let protectedBookID else { clearCache(); return }
        let folders = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), id != protectedBookID else { continue }
            clearCache(for: id)
        }
    }
}

enum AudioTonePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard
    case voiceBoost
    case bedtimeSoft

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "原声标准"
        case .voiceBoost: return "人声增强"
        case .bedtimeSoft: return "睡前轻柔"
        }
    }

    var subtitle: String {
        switch self {
        case .standard: return "保留录音原始动态"
        case .voiceBoost: return "滤除低频沉闷并柔限提升人声响度"
        case .bedtimeSoft: return "柔和削弱高频刺耳声，更适合夜间入睡"
        }
    }
}

/// Real-time soft-limiting vocal boost (`+7 dB` gain with `tanhf` limiter + gentle 120Hz rumble cut)
/// and bedtime warm low-pass filter attached to `AVPlayerItem.audioMix` via `MTAudioProcessingTap`.
enum AudioVoiceBoostProcessor {
    private final class TapState {
        let preset: AudioTonePreset
        let smartSpeedMeter: (@Sendable (Float, Double) -> Void)?
        var sampleRate: Float = 44100
        var isFloat32: Bool = true
        var isNonInterleaved: Bool = true
        var prevIn: [Float] = [0, 0]
        var prevOut: [Float] = [0, 0]
        var meterSumSquares: Double = 0
        var meterSampleCount: Int = 0
        var meterFrameCount: Int = 0

        init(preset: AudioTonePreset, smartSpeedMeter: (@Sendable (Float, Double) -> Void)?) {
            self.preset = preset
            self.smartSpeedMeter = smartSpeedMeter
        }
    }

    @MainActor
    static func buildAudioMix(
        for asset: AVAsset,
        preset: AudioTonePreset = .voiceBoost,
        smartSpeedMeter: (@Sendable (Float, Double) -> Void)? = nil
    ) async -> AVAudioMix? {
        guard preset != .standard || smartSpeedMeter != nil else { return nil }
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let audioTrack = tracks.first else {
            return nil
        }

        guard let tap = createProcessingTap(preset: preset, smartSpeedMeter: smartSpeedMeter) else {
            return nil
        }

        let params = AVMutableAudioMixInputParameters(track: audioTrack)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    /// Creates the `MTAudioProcessingTap` in a `nonisolated` scope so Swift 6 does not inject
    /// `@MainActor` executor assertions (`_dispatch_assert_queue_fail`) into CoreMedia audio-thread callbacks.
    private nonisolated static func createProcessingTap(
        preset: AudioTonePreset,
        smartSpeedMeter: (@Sendable (Float, Double) -> Void)?
    ) -> MTAudioProcessingTap? {
        let state = TapState(preset: preset, smartSpeedMeter: smartSpeedMeter)
        let unmanaged = Unmanaged.passRetained(state)

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: unmanaged.toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapState>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let st = Unmanaged<TapState>.fromOpaque(storage).takeUnretainedValue()
                let sr = Float(processingFormat.pointee.mSampleRate)
                if sr > 1000 { st.sampleRate = sr }
                let flags = processingFormat.pointee.mFormatFlags
                st.isFloat32 = (flags & kAudioFormatFlagIsFloat) != 0
                    && processingFormat.pointee.mBitsPerChannel == 32
                st.isNonInterleaved = (flags & kAudioFormatFlagIsNonInterleaved) != 0
                let channels = max(1, Int(processingFormat.pointee.mChannelsPerFrame))
                st.prevIn = [Float](repeating: 0, count: channels)
                st.prevOut = [Float](repeating: 0, count: channels)
            },
            unprepare: nil,
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    nil,
                    numberFramesOut
                )
                guard status == noErr else { return }

                let storage = MTAudioProcessingTapGetStorage(tap)
                let st = Unmanaged<TapState>.fromOpaque(storage).takeUnretainedValue()
                guard st.isFloat32, !st.prevIn.isEmpty else { return }
                let dt: Float = 1.0 / max(8000.0, st.sampleRate)
                let hpRC: Float = 1.0 / (2.0 * Float.pi * 120.0)
                let hpAlpha: Float = hpRC / (hpRC + dt)
                let lpRC: Float = 1.0 / (2.0 * Float.pi * 3200.0)
                let lpAlpha: Float = dt / (lpRC + dt)
                let gain: Float = 2.25

                let abl = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                for (bufIdx, buffer) in abl.enumerated() {
                    guard let mData = buffer.mData else { continue }
                    let sampleCount = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    guard sampleCount > 0 else { continue }
                    let samples = mData.bindMemory(to: Float.self, capacity: sampleCount)
                    let strideCount = st.isNonInterleaved ? 1 : max(1, Int(buffer.mNumberChannels))

                    for chOffset in 0..<strideCount {
                        let chIdx = min(st.isNonInterleaved ? bufIdx : chOffset, max(0, st.prevIn.count - 1))
                        var lastIn = st.prevIn[chIdx]
                        var lastOut = st.prevOut[chIdx]

                        switch st.preset {
                        case .voiceBoost:
                            var i = chOffset
                            while i < sampleCount {
                                let x = samples[i]
                                let hp = hpAlpha * (lastOut + x - lastIn)
                                lastIn = x
                                lastOut = hp
                                samples[i] = tanhf(hp * gain) * 0.96
                                i += strideCount
                            }
                        case .bedtimeSoft:
                            var i = chOffset
                            while i < sampleCount {
                                let x = samples[i]
                                let lp = lastOut + lpAlpha * (x - lastOut)
                                lastIn = x
                                lastOut = lp
                                samples[i] = tanhf(lp * 0.88) * 0.90
                                i += strideCount
                            }
                        case .standard:
                            break
                        }
                        st.prevIn[chIdx] = lastIn
                        st.prevOut[chIdx] = lastOut
                    }

                    if st.smartSpeedMeter != nil, bufIdx == 0 {
                        var sumSq: Double = 0
                        var idx = 0
                        while idx < sampleCount {
                            let s = Double(samples[idx])
                            sumSq += s * s
                            idx += strideCount
                        }
                        let chSamples = max(1, sampleCount / strideCount)
                        st.meterSumSquares += sumSq
                        st.meterSampleCount += chSamples
                    }
                }

                if let meter = st.smartSpeedMeter {
                    st.meterFrameCount += Int(numberFramesOut.pointee)
                    let windowDuration = Double(st.meterFrameCount) / Double(max(8000.0, st.sampleRate))
                    if windowDuration >= 0.08, st.meterSampleCount > 0 {
                        let rms = sqrt(st.meterSumSquares / Double(st.meterSampleCount))
                        let db: Float = rms > 1e-6 ? max(-100.0, min(0.0, Float(20.0 * log10(rms)))) : -100.0
                        st.meterSumSquares = 0
                        st.meterSampleCount = 0
                        st.meterFrameCount = 0
                        meter(db, windowDuration)
                    }
                }
            }
        )

        var tapOut: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapOut
        )
        guard err == noErr, let tap = tapOut else {
            unmanaged.release()
            return nil
        }
        return tap
    }
}
