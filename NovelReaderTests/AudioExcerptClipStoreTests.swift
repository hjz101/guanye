import Foundation
import Testing
@testable import NovelReader

@Suite("有声摘录音频片段存储")
struct AudioExcerptClipStoreTests {

    private func makeSilentWAVData(durationSeconds: Double = 0.5, sampleRate: UInt32 = 8000) -> Data {
        let numSamples = UInt32(Double(sampleRate) * durationSeconds)
        let dataBytes = numSamples * 2
        var data = Data()
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36 + dataBytes))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(UInt16(1)) // Mono
        appendLE(sampleRate)
        appendLE(sampleRate * 2)
        appendLE(UInt16(2))
        appendLE(UInt16(16))
        data.append(contentsOf: "data".utf8)
        appendLE(dataBytes)
        data.append(Data(count: Int(dataBytes)))
        return data
    }

    @Test("保存 WAV 片段自动识别格式、计算时长、跨实例持久化并支持删除")
    @MainActor
    func saveReloadAndDeleteAudioExcerptClip() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("AudioExcerptTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }

        let noteID = UUID()
        let wav = makeSilentWAVData(durationSeconds: 1.0)
        #expect(AudioExcerptClipStore.sniffFileExtension(for: wav) == "wav")

        let store = AudioExcerptClipStore(directoryURL: dir)
        let saved = try store.saveClip(data: wav, for: noteID, voiceLabel: "MiMo-若棠")
        #expect(saved.fileName == "\(noteID.uuidString).wav")
        #expect(saved.durationSeconds >= 0.8)
        #expect(saved.voiceLabel == "MiMo-若棠")

        // Reload fresh instance from disk index
        let reloaded = AudioExcerptClipStore(directoryURL: dir)
        #expect(reloaded.meta(for: noteID)?.fileName == saved.fileName)
        #expect(reloaded.clipFileURL(for: noteID).map { fm.fileExists(atPath: $0.path) } == true)

        reloaded.deleteClip(for: noteID)
        #expect(reloaded.meta(for: noteID) == nil)
        #expect(!fm.fileExists(atPath: dir.appendingPathComponent(saved.fileName).path))
    }
}
