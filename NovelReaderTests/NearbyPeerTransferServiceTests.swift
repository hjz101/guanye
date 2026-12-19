import Foundation
import Testing
@testable import NovelReader

@Suite("NearbyPeerTransferServiceTests")
struct NearbyPeerTransferServiceTests {

    @Test("载荷信封 JSON 编解码往返一致")
    func envelopeRoundTrip() throws {
        let original = NearbyTransferEnvelope(
            fileName: "松墨藏书票.guanyedetail.json",
            byteCount: 18_432,
            kind: "json",
            senderName: "iPhone 16 Pro"
        )
        let data = try NearbyTransferSecurity.encodeEnvelope(original)
        let decoded = try NearbyTransferSecurity.decodeEnvelope(data)
        #expect(decoded.fileName == original.fileName)
        #expect(decoded.byteCount == original.byteCount)
        #expect(decoded.senderName == original.senderName)
    }

    @Test("超过 50 MB 文件被安全拦截")
    func rejectsOversizedPayload() {
        #expect(throws: NearbyTransferError.emptyPayload) {
            try NearbyTransferSecurity.validateTransferSize(0)
        }
        let oversized = NearbyTransferSecurity.maxTransferBytes + 1
        #expect(throws: NearbyTransferError.fileTooLarge(actualBytes: oversized, maxBytes: NearbyTransferSecurity.maxTransferBytes)) {
            try NearbyTransferSecurity.validateTransferSize(oversized)
        }
        #expect(throws: Never.self) {
            try NearbyTransferSecurity.validateTransferSize(1024 * 1024)
        }
    }

    @Test("路径穿越与非法文件名净化")
    func sanitizesMaliciousFileNames() {
        #expect(NearbyTransferSecurity.sanitizeFileName("../../etc/passwd") == "passwd")
        #expect(NearbyTransferSecurity.sanitizeFileName("..\\..\\evil.qtheme") == "evil.qtheme")
        #expect(NearbyTransferSecurity.sanitizeFileName("...hidden.json") == "hidden.json")
        #expect(NearbyTransferSecurity.sanitizeFileName("   ") == "received_item.dat")
    }
}
