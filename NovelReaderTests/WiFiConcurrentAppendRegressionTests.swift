import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class WiFiConcurrentAppendRegressionTests: XCTestCase {
    private func wav(sample: Int16) -> Data {
        var result = Data()
        func ascii(_ value: String) { result.append(Data(value.utf8)) }
        func u16(_ value: UInt16) { result.append(UInt8(value & 255)); result.append(UInt8(value >> 8)) }
        func u32(_ value: UInt32) {
            result.append(UInt8(value & 255)); result.append(UInt8((value >> 8) & 255))
            result.append(UInt8((value >> 16) & 255)); result.append(UInt8(value >> 24))
        }
        ascii("RIFF"); u32(36 + 1600); ascii("WAVEfmt "); u32(16)
        u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        ascii("data"); u32(1600)
        for _ in 0..<800 { u16(UInt16(bitPattern: sample)) }
        return result
    }

    func testConcurrentWiFiAppendsDoNotReplaceAnAlreadyAcceptedTrack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AuditAudioAppend-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = root.appendingPathComponent("alpha.wav")
        let beta = root.appendingPathComponent("beta.wav")
        let alphaData = wav(sample: 4000)
        let betaData = wav(sample: -4000)
        try alphaData.write(to: alpha)
        try betaData.write(to: beta)
        let provider = LocalAudioProvider(storageRoot: root.appendingPathComponent("books"))
        // Warm AVFoundation before the two real calls race in the same second.
        _ = try await provider.appendAudioFile(from: alpha, toBookID: UUID(), chapterIndex: 0)
        let fraction = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        if fraction > 0.65 { try await Task.sleep(nanoseconds: UInt64((1.05 - fraction) * 1_000_000_000)) }
        let bookID = UUID()
        // Both calls can receive the same count from WiFiTransferView 221-227 because
        // the Chapter is inserted only AFTER the awaited provider call (228-237).
        let indexBeforeEitherInsert = 1
        async let a = provider.appendAudioFile(from: alpha, toBookID: bookID, chapterIndex: indexBeforeEitherInsert)
        async let b = provider.appendAudioFile(from: beta, toBookID: bookID, chapterIndex: indexBeforeEitherInsert)
        let (one, two) = try await (a, b)
        let savedAlpha = try Data(contentsOf: LocalAudioProvider.audioFileURL(for: bookID, relativePath: one.url, root: root.appendingPathComponent("books")))
        let savedBeta = try Data(contentsOf: LocalAudioProvider.audioFileURL(for: bookID, relativePath: two.url, root: root.appendingPathComponent("books")))
        XCTAssertNotEqual(one.url, two.url, "两次已接受上传必须拥有独立文件，秒级时间戳不能代表唯一性")
        XCTAssertEqual(savedAlpha, alphaData, "第二次上传不得替换第一次音频")
        XCTAssertEqual(savedBeta, betaData, "第一次上传不得替换第二次音频")
    }
}
