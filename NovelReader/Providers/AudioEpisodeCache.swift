import AVFoundation
import Foundation
import MediaToolbox

/// Disk cache for online audiobook episodes (`.legadoAudio`) stored under `Caches/NovelReader/AudioCache/<bookID>/`.
final class AudioEpisodeCache: @unchecked Sendable {
    static let shared = AudioEpisodeCache()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    private let lock = NSLock()
    private var inFlight: [String: Task<URL?, Error>] = [:]

    let cacheDirectory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.cacheDirectory = directory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = base.appendingPathComponent("NovelReader/AudioCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    static func isCacheableSingleFileStream(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "m3u8" || ext == "mpd" { return false }
        return true
    }

    func bookFolder(for bookID: UUID) -> URL {
        cacheDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
    }

    func cachedFileURL(bookID: UUID, chapterIndex: Int) -> URL? {
        let dir = bookFolder(for: bookID)
        let prefix = String(format: "ep_%05d.", chapterIndex)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return nil
        }
        guard let match = names.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let url = dir.appendingPathComponent(match)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return size > 1024 ? url : nil
    }

    func cachedIndices(for bookID: UUID) -> Set<Int> {
        let dir = bookFolder(for: bookID)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return []
        }
        var result: Set<Int> = []
        for name in names where name.hasPrefix("ep_") {
            let stem = name.dropFirst(3).prefix { $0.isNumber }
            if let idx = Int(stem) {
                result.insert(idx)
            }
        }
        return result
    }

    /// Downloads an online episode to disk using the stream's anti-hotlink headers.
    /// Returns `nil` for HLS/DASH playlist URLs (which stream directly via AVPlayer).
    func downloadEpisode(
        bookID: UUID,
        chapterIndex: Int,
        stream: LegadoProvider.ResolvedAudioStream
    ) async throws -> URL? {
        if let existing = cachedFileURL(bookID: bookID, chapterIndex: chapterIndex) {
            return existing
        }
        guard Self.isCacheableSingleFileStream(stream.url) else {
            return nil
        }

        let key = "\(bookID.uuidString)#\(chapterIndex)"
        if let existingTask = lock.withLock({ inFlight[key] }) {
            return try await existingTask.value
        }

        let task = Task<URL?, Error> { [weak self] in
            guard let self else { return nil }

            var request = URLRequest(url: stream.url)
            for (k, v) in stream.headers {
                request.setValue(v, forHTTPHeaderField: k)
            }

            let (tempFileURL, response) = try await self.session.download(for: request)
            defer { try? FileManager.default.removeItem(at: tempFileURL) }

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw BookProviderError.networkError("音频下载失败（HTTP \(http.statusCode)）")
            }

            let mime = (response.mimeType ?? "").lowercased()
            if mime.contains("mpegurl") || mime.contains("html") || mime.contains("json") {
                return nil
            }

            let rawExt = stream.url.pathExtension.lowercased()
            let ext: String
            if ["mp3", "m4a", "m4b", "aac", "wav", "flac", "ogg", "mp4"].contains(rawExt) {
                ext = rawExt
            } else if mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") {
                ext = "m4a"
            } else {
                ext = "mp3"
            }

            let dir = self.bookFolder(for: bookID)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(String(format: "ep_%05d.%@", chapterIndex, ext))
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: tempFileURL, to: dest)
            return dest
        }

        lock.withLock { inFlight[key] = task }
        do {
            let result = try await task.value
            lock.withLock {
                if inFlight[key] == task { inFlight.removeValue(forKey: key) }
            }
            return result
        } catch {
            lock.withLock {
                if inFlight[key] == task { inFlight.removeValue(forKey: key) }
            }
            throw error
        }
    }

    func diskCacheSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearCache(for bookID: UUID? = nil) {
        if let bookID {
            try? FileManager.default.removeItem(at: bookFolder(for: bookID))
        } else {
            try? FileManager.default.removeItem(at: cacheDirectory)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }
}

/// Real-time soft-limiting vocal boost (`+7 dB` gain with `tanhf` limiter + gentle 120Hz rumble cut)
/// attached to `AVPlayerItem.audioMix` via `MTAudioProcessingTap`.
enum AudioVoiceBoostProcessor {
    private final class TapState {
        var sampleRate: Float = 44100
        var isFloat32: Bool = true
        var prevIn: [Float] = [0, 0]
        var prevOut: [Float] = [0, 0]
    }

    @MainActor
    static func buildAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let audioTrack = tracks.first else {
            return nil
        }

        let state = TapState()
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
                guard st.isFloat32, !st.prevIn.isEmpty else { return }
                let sr = Float(processingFormat.pointee.mSampleRate)
                if sr > 1000 { st.sampleRate = sr }
                st.isFloat32 = (processingFormat.pointee.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                    && processingFormat.pointee.mBitsPerChannel == 32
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
                let rc: Float = 1.0 / (2.0 * Float.pi * 120.0)
                let dt: Float = 1.0 / max(8000.0, st.sampleRate)
                let alpha: Float = rc / (rc + dt)
                let gain: Float = 2.25

                let abl = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                for (bufIdx, buffer) in abl.enumerated() {
                    guard let mData = buffer.mData else { continue }
                    let sampleCount = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    let samples = mData.bindMemory(to: Float.self, capacity: sampleCount)
                    let chIdx = min(bufIdx, max(0, st.prevIn.count - 1))
                    var lastIn = st.prevIn[chIdx]
                    var lastOut = st.prevOut[chIdx]

                    for i in 0..<sampleCount {
                        let x = samples[i]
                        // Subtle 120Hz high-pass removes low rumble on older recordings
                        let hp = alpha * (lastOut + x - lastIn)
                        lastIn = x
                        lastOut = hp
                        // Soft-limiting vocal gain (+7 dB without harsh digital clipping)
                        samples[i] = tanhf(hp * gain) * 0.96
                    }
                    st.prevIn[chIdx] = lastIn
                    st.prevOut[chIdx] = lastOut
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

        let params = AVMutableAudioMixInputParameters(track: audioTrack)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
