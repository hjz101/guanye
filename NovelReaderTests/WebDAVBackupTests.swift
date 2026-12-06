import Foundation
import XCTest
@testable import NovelReader

final class WebDAVBackupTests: XCTestCase {
    func testBackupPayloadRoundTripAndBasicAuthHeader() throws {
        let auth = WebDAVSyncService.buildBasicAuthHeader(username: "alice@example.com", password: "secret")
        XCTAssertEqual(auth, "Basic YWxpY2VAZXhhbXBsZS5jb206c2VjcmV0")

        let bookID = UUID()
        let payload = NovelReaderBackupPayload(
            schemaVersion: 1,
            exportedAt: Date(timeIntervalSince1970: 1_760_000_000),
            books: [
                BookBackupDTO(
                    id: bookID,
                    title: "长安夜行录",
                    author: "沈砚",
                    intro: "示例",
                    sourceTypeRaw: BookSourceType.localTXT.rawValue,
                    sourceIdentifier: bookID.uuidString,
                    bookURL: "changan.txt",
                    tocURL: "",
                    coverRemoteURL: nil,
                    currentChapterIndex: 4,
                    currentCharOffset: 320,
                    audioResumeSeconds: 45,
                    totalChapters: 20,
                    isPinned: true,
                    shelfGroup: "古风",
                    lastReadAt: Date(timeIntervalSince1970: 1_760_000_000),
                    bookmarks: [
                        BookmarkBackupDTO(
                            chapterIndex: 4,
                            chapterTitle: "第五章",
                            charOffset: 100,
                            excerpt: "暮鼓三百声刚落",
                            note: "",
                            createdAt: Date(timeIntervalSince1970: 1_760_000_000)
                        )
                    ]
                )
            ],
            bookSources: [
                BookSourceBackupDTO(sourceURL: "https://s.demo", name: "测试源", groupName: "默认", enabled: true, rawJSON: "{}")
            ],
            replaceRules: [
                ReplaceRuleBackupDTO(name: "去广告", pattern: "广告", replacement: "", isRegex: false, isEnabled: true, scope: "")
            ]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(NovelReaderBackupPayload.self, from: data)

        XCTAssertEqual(decoded.books.count, 1)
        XCTAssertEqual(decoded.books[0].shelfGroup, "古风")
        XCTAssertEqual(decoded.books[0].bookmarks.count, 1)
        XCTAssertEqual(decoded.bookSources.count, 1)
        XCTAssertEqual(decoded.replaceRules.count, 1)

        let cfg = WebDAVConfigSnapshot(serverURL: "https://dav.jianguoyun.com/dav", username: "u", password: "p", remoteFolder: "NovelReader")
        let service = WebDAVSyncService(config: cfg)
        let targetURL = try service.backupFileURL()
        XCTAssertEqual(targetURL.absoluteString, "https://dav.jianguoyun.com/dav/NovelReader/novelreader_backup.json")
        let httpURL = WebDAVConfigSnapshot(serverURL: "http://dav.example.com/dav", username: "u", password: "p", remoteFolder: "")
        XCTAssertThrowsError(try WebDAVSyncService(config: httpURL).folderURL())
    }

    func testSanitizedAIErrorTextRedactsCredentials() {
        let raw = """
        {"error":"Authorization: Bearer sk-abcdefghijklmnopqrstuvwxyz012345, x-api-key: sk-abcdefghijklmnopqrstuvwxyz012345"}
        """
        let safe = sanitizedAIErrorText(raw, apiKey: "sk-abcdefghijklmnopqrstuvwxyz012345")
        XCTAssertFalse(safe.contains("sk-abcdefghijklmnopqrstuvwxyz012345"))
        XCTAssertTrue(safe.contains("[REDACTED]"))
    }
}
