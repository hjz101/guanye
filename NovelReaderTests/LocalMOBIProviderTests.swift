import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("原生 MOBI / AZW3 (KF8) 电子书解析与导入")
struct LocalMOBIProviderTests {

    private func appendUInt16BE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    /// Builds a valid binary PalmDB + PalmDOC + MOBI + EXTH (+ optional cover JPEG) container for testing.
    private func buildSyntheticMOBI(
        title: String,
        author: String,
        htmlBody: String,
        encryptionType: UInt16 = 0,
        compression: UInt16 = 1,
        coverJPEG: Data? = nil
    ) -> Data {
        let textBytes = Data(htmlBody.utf8)

        // Build EXTH block
        var exthRecords = Data()
        func addEXTH(type: UInt32, payload: Data) {
            appendUInt32BE(type, to: &exthRecords)
            appendUInt32BE(UInt32(8 + payload.count), to: &exthRecords)
            exthRecords.append(payload)
        }
        var exthCount: UInt32 = 0
        addEXTH(type: 503, payload: Data(title.utf8)); exthCount += 1
        addEXTH(type: 100, payload: Data(author.utf8)); exthCount += 1
        addEXTH(type: 103, payload: Data("经典测试简介".utf8)); exthCount += 1
        if coverJPEG != nil {
            var covOff = Data()
            appendUInt32BE(0, to: &covOff)
            addEXTH(type: 201, payload: covOff); exthCount += 1
        }

        var exth = Data("EXTH".utf8)
        appendUInt32BE(UInt32(12 + exthRecords.count), to: &exth)
        appendUInt32BE(exthCount, to: &exth)
        exth.append(exthRecords)

        // Build Record 0: 16-byte PalmDOC + 232-byte MOBI + EXTH
        let mobiHeaderLen: UInt32 = 232
        var rec0 = Data(count: 16 + Int(mobiHeaderLen))
        // PalmDOC
        rec0[0] = UInt8((compression >> 8) & 0xFF)
        rec0[1] = UInt8(compression & 0xFF)
        let len = UInt32(textBytes.count)
        rec0[4] = UInt8((len >> 24) & 0xFF)
        rec0[5] = UInt8((len >> 16) & 0xFF)
        rec0[6] = UInt8((len >> 8) & 0xFF)
        rec0[7] = UInt8(len & 0xFF)
        rec0[8] = 0; rec0[9] = 1 // 1 text record
        rec0[10] = 0x10; rec0[11] = 0x00 // record size 4096
        rec0[12] = UInt8((encryptionType >> 8) & 0xFF)
        rec0[13] = UInt8(encryptionType & 0xFF)

        // MOBI header at byte 16
        rec0.replaceSubrange(16..<20, with: Data("MOBI".utf8))
        var mLenData = Data(); appendUInt32BE(mobiHeaderLen, to: &mLenData)
        rec0.replaceSubrange(20..<24, with: mLenData)
        var encData = Data(); appendUInt32BE(65001, to: &encData) // UTF-8
        rec0.replaceSubrange(28..<32, with: encData)
        var firstImgData = Data(); appendUInt32BE(coverJPEG != nil ? 2 : 0xFFFFFFFF, to: &firstImgData)
        rec0.replaceSubrange(108..<112, with: firstImgData)
        var exthFlagData = Data(); appendUInt32BE(0x40, to: &exthFlagData)
        rec0.replaceSubrange(128..<132, with: exthFlagData)
        rec0.append(exth)

        var records: [Data] = [rec0, textBytes]
        if let coverJPEG {
            records.append(coverJPEG)
        }

        // PalmDB 78-byte header + record table
        var pdb = Data(count: 78)
        let nameBytes = Data("TestBook".utf8)
        pdb.replaceSubrange(0..<nameBytes.count, with: nameBytes)
        pdb.replaceSubrange(60..<64, with: Data("BOOK".utf8))
        pdb.replaceSubrange(64..<68, with: Data("MOBI".utf8))
        pdb[76] = UInt8((records.count >> 8) & 0xFF)
        pdb[77] = UInt8(records.count & 0xFF)

        var offset = 78 + records.count * 8
        for (idx, rec) in records.enumerated() {
            appendUInt32BE(UInt32(offset), to: &pdb)
            pdb.append(0)
            pdb.append(0)
            pdb.append(0)
            pdb.append(UInt8(idx & 0xFF))
            offset += rec.count
        }
        for rec in records {
            pdb.append(rec)
        }
        return pdb
    }

    @Test("PalmDOC LZ77 解压正确处理普通字节、回溯复制与空格组合字节")
    func palmDOCLZ77Decompression() {
        // "ABC" (3 bytes) + space+'D' (0xC4, 2 bytes -> "ABC D", total 5 bytes)
        // + LZ77 copy distance=5, len=3 ("ABC") -> (5 << 3) | 0 = 0x0028 -> 0x80, 0x28
        let compressed = Data([0x41, 0x42, 0x43, 0xC4, 0x80, 0x28])
        let out = LocalMOBIProvider.decompressPalmDOC(compressed)
        #expect(String(data: out, encoding: .utf8) == "ABC DABC")
    }

    @Test("解析含 EXTH 元数据、双章 HTML 与嵌入式封面的 MOBI 并完整导入为本地 EPUB")
    func parseAndImportSyntheticMOBIWithCover() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MOBIImportTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Render a tiny valid 8x8 JPEG cover
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let img = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let coverJPEG = try #require(img.jpegData(compressionQuality: 0.8))

        let html = """
        <html><head><title>ignored</title></head><body>
        <h1>第一章 江南夜雨</h1>
        <p>细雨湿衣看不见，闲花落地听无声。</p>
        <mbp:pagebreak/>
        <h1>第二章 孤舟独钓</h1>
        <p>寒江雪浪千重，&ldquo;青笠绿蓑&rdquo;独自归。</p>
        </body></html>
        """
        let mobiData = buildSyntheticMOBI(
            title: "江南旧事",
            author: "沈复",
            htmlBody: html,
            coverJPEG: coverJPEG
        )
        let mobiFile = root.appendingPathComponent("jiangnan.azw3")
        try mobiData.write(to: mobiFile)

        let imported = try LocalMOBIProvider(storageRoot: root).importFile(from: mobiFile)
        #expect(imported.title == "江南旧事")
        #expect(imported.author == "沈复")
        #expect(imported.sourceType == BookSourceType.localEPUB)
        #expect(imported.coverLocalPath != nil)
        #expect(imported.chapters.count >= 2)

        let ch2 = try #require(imported.chapters.first(where: { $0.title.contains("孤舟独钓") }))
        let descriptor = BookDescriptor(
            id: imported.bookID,
            title: imported.title,
            sourceType: .localEPUB,
            sourceIdentifier: imported.bookID.uuidString,
            bookURL: mobiFile.lastPathComponent,
            tocURL: ""
        )
        let body = try await LocalEPUBProvider(storageRoot: root).fetchContent(for: descriptor, chapter: ch2)
        #expect(body.contains("“青笠绿蓑”"))
    }

    @Test("DRM 加密的 Kindle MOBI 与损坏文件均安全拦截并给出清晰中文提示")
    func drmAndCorruptMOBIAreRejectedGracefully() {
        let drmData = buildSyntheticMOBI(
            title: "加密书",
            author: "作者",
            htmlBody: "<p>secret</p>",
            encryptionType: 2
        )
        #expect(throws: LocalMOBIProvider.MOBIError.self) {
            _ = try LocalMOBIProvider.parse(data: drmData)
        }

        #expect(throws: LocalMOBIProvider.MOBIError.self) {
            _ = try LocalMOBIProvider.parse(data: Data("not-a-mobi-file".utf8))
        }
    }

    @Test("O(N) HTML 实体解码无二次反转义且支持 GB18030 (936/54936) 与 Big5 (950) 编码")
    func htmlEntityLinearDecodeAndCJKCodepages() throws {
        let rawEntities = "&ldquo;&#x4E2D;&#25991;&rdquo;&nbsp;&mdash;&nbsp;&amp;lt;tag&amp;gt;&amp;#65;&#39;&unknown;"
        let decoded = LocalMOBIProvider.decodeHTMLEntities(rawEntities)
        #expect(decoded == "“中文” — &lt;tag&gt;&#65;'&unknown;")

        let bulkInput = String(repeating: "&#27721;&#x5B57;&ldquo;测试&rdquo;", count: 4_000)
        let bulkDecoded = LocalMOBIProvider.decodeHTMLEntities(bulkInput)
        #expect(bulkDecoded == String(repeating: "汉字“测试”", count: 4_000))

        let simplified = "第一章 烟雨江南\n孤舟蓑笠翁，独钓寒江雪。"
        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        let gbBytes = try #require(simplified.data(using: gbEnc))
        #expect(LocalMOBIProvider.decodeString(gbBytes, encodingCode: 936) == simplified)
        #expect(LocalMOBIProvider.decodeString(gbBytes, encodingCode: 54936) == simplified)
        // Even if MOBI header falsely declares 65001 (UTF-8), fallback detects GB18030 cleanly
        #expect(LocalMOBIProvider.decodeString(gbBytes, encodingCode: 65001) == simplified)

        let traditional = "第一章 臺灣風雲\n繁體中文電子書測試，龍飛鳳舞。"
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        )
        let big5Bytes = try #require(traditional.data(using: big5Enc))
        #expect(LocalMOBIProvider.decodeString(big5Bytes, encodingCode: 950) == traditional)
    }
}
