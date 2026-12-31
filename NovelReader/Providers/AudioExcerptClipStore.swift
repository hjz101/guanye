import AVFoundation
import Foundation
import Observation

struct AudioExcerptClipMeta: Codable, Sendable, Equatable {
    let noteID: UUID
    let fileName: String
    let durationSeconds: Double
    let voiceLabel: String
    let createdAt: Date

    var formattedDuration: String {
        let secs = max(1, Int(round(durationSeconds)))
        if secs < 60 { return "\(secs)秒" }
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }
}

/// Persists short audio excerpt clips captured during TTS listening alongside `LocalReaderNote` entries
/// and provides lightweight single-clip playback in `ReadingNotesLibraryView`.
@Observable
@MainActor
final class AudioExcerptClipStore: NSObject {
    static let shared = AudioExcerptClipStore()

    private(set) var clipsByNoteID: [UUID: AudioExcerptClipMeta] = [:]
    private(set) var playingNoteID: UUID? = nil

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private var activePlayer: AVAudioPlayer?

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("AudioExcerptClips", isDirectory: true)
        }
        super.init()
        loadIndex()
    }

    private var indexURL: URL {
        directoryURL.appendingPathComponent("index.json")
    }

    func meta(for noteID: UUID) -> AudioExcerptClipMeta? {
        clipsByNoteID[noteID]
    }

    func clipFileURL(for noteID: UUID) -> URL? {
        guard let meta = clipsByNoteID[noteID] else { return nil }
        return directoryURL.appendingPathComponent(meta.fileName)
    }

    nonisolated static func sniffFileExtension(for data: Data) -> String {
        if data.count >= 4,
           data[0] == 0x52, data[1] == 0x49, data[2] == 0x46, data[3] == 0x46 { // "RIFF"
            return "wav"
        }
        if data.count >= 8,
           data[4] == 0x66, data[5] == 0x74, data[6] == 0x79, data[7] == 0x70 { // "ftyp"
            return "m4a"
        }
        if data.count >= 4,
           data[0] == 0x4F, data[1] == 0x67, data[2] == 0x67, data[3] == 0x53 { // "OggS"
            return "ogg"
        }
        return "mp3"
    }

    @discardableResult
    func saveClip(
        data: Data,
        for noteID: UUID,
        voiceLabel: String,
        durationHint: TimeInterval? = nil
    ) throws -> AudioExcerptClipMeta {
        guard !data.isEmpty else {
            throw NSError(domain: "AudioExcerptClipStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "音频片段为空"])
        }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let ext = Self.sniffFileExtension(for: data)
        let fileName = "\(noteID.uuidString).\(ext)"
        let destURL = directoryURL.appendingPathComponent(fileName)
        try data.write(to: destURL, options: .atomic)

        let measuredDuration: Double
        if let hint = durationHint, hint > 0 {
            measuredDuration = hint
        } else if let probe = try? AVAudioPlayer(data: data), probe.duration > 0 {
            measuredDuration = probe.duration
        } else {
            measuredDuration = max(1.0, Double(data.count) / 16_000.0)
        }

        let meta = AudioExcerptClipMeta(
            noteID: noteID,
            fileName: fileName,
            durationSeconds: measuredDuration,
            voiceLabel: voiceLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date()
        )
        clipsByNoteID[noteID] = meta
        persistIndex()
        return meta
    }

    func deleteClip(for noteID: UUID) {
        if playingNoteID == noteID {
            stopPlayback()
        }
        if let meta = clipsByNoteID.removeValue(forKey: noteID) {
            let fileURL = directoryURL.appendingPathComponent(meta.fileName)
            try? FileManager.default.removeItem(at: fileURL)
            persistIndex()
        }
    }

    func togglePlayback(for noteID: UUID) {
        if playingNoteID == noteID {
            stopPlayback()
            return
        }
        stopPlayback()
        guard let url = clipFileURL(for: noteID),
              FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            if player.play() {
                activePlayer = player
                playingNoteID = noteID
            }
        } catch {
            stopPlayback()
        }
    }

    func stopPlayback() {
        activePlayer?.stop()
        activePlayer = nil
        playingNoteID = nil
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([AudioExcerptClipMeta].self, from: data) else {
            clipsByNoteID = [:]
            return
        }
        var map: [UUID: AudioExcerptClipMeta] = [:]
        let fm = FileManager.default
        for item in list {
            let path = directoryURL.appendingPathComponent(item.fileName).path
            if fm.fileExists(atPath: path) {
                map[item.noteID] = item
            }
        }
        clipsByNoteID = map
    }

    private func persistIndex() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let list = Array(clipsByNoteID.values)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}

extension AudioExcerptClipStore: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.activePlayer.map(ObjectIdentifier.init) == finishedID {
                self.activePlayer = nil
                self.playingNoteID = nil
            }
        }
    }
}
