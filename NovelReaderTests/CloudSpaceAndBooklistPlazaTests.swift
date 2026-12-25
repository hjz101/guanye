import Foundation
import Testing
@testable import NovelReader

@Suite("观页云空间与书荒广场客户端")
struct CloudSpaceAndBooklistPlazaTests {

    @Test("云空间从订阅源 URL 正确提取源站并拼接 API 与网页工作台地址")
    func cloudSpaceOriginResolution() {
        let origin = GuanyeCloudSpaceService.resolveBaseOrigin(fromCatalogURL: "https://themes.huaiju.xyz/catalog.json")
        #expect(origin == "https://themes.huaiju.xyz")
        #expect(GuanyeCloudSpaceService.endpointURL(path: "/api/v1/cloud-sync/status", catalogURL: "https://themes.huaiju.xyz/catalog.json")?.absoluteString == "https://themes.huaiju.xyz/api/v1/cloud-sync/status")
        #expect(GuanyeCloudSpaceService.workspaceWebURL(catalogURL: "https://themes.huaiju.xyz/catalog.json")?.absoluteString == "https://themes.huaiju.xyz/")
    }

    @Test("云空间状态 JSON 与社区书单 JSON 解码一致")
    func decodeCloudStatusAndBooklist() throws {
        let statusJSON = """
        {
          "hasSnapshot": true,
          "updatedAt": "2026-12-25T10:00:00Z",
          "deviceName": "iPhone 17 Pro",
          "schemaVersion": 2,
          "payloadBytes": 42000,
          "sha256": "deadbeef",
          "summary": {
            "booksCount": 12,
            "notesCount": 35,
            "bookmarksCount": 8,
            "sourcesCount": 6,
            "aiArchivesCount": 4,
            "recentBooks": [
              {"title": "绍宋", "author": "榴弹怕水", "currentChapterIndex": 120, "totalChapters": 400}
            ],
            "recentNotes": [
              {"bookTitle": "绍宋", "chapterTitle": "第121章", "excerpt": "山河", "content": "精彩"}
            ]
          }
        }
        """
        let status = try JSONDecoder().decode(GuanyeCloudSyncStatus.self, from: Data(statusJSON.utf8))
        #expect(status.hasSnapshot == true)
        #expect(status.summary?.booksCount == 12)
        #expect(status.summary?.recentBooks.first?.title == "绍宋")

        let blJSON = """
        {
          "id": "bl_123",
          "authorId": "u1",
          "authorName": "墨客",
          "title": "历史穿越口碑榜",
          "tagline": "稳健不水",
          "tags": ["历史", "完结"],
          "items": [
            {"title": "绍宋", "author": "榴弹怕水", "rating": 5, "review": "历史文标杆"}
          ],
          "booksCount": 1,
          "likesCount": 7,
          "importsCount": 3,
          "likedByMe": true,
          "createdAt": "2026-12-25T10:00:00Z",
          "updatedAt": "2026-12-25T10:00:00Z"
        }
        """
        let bl = try JSONDecoder().decode(CommunityBooklist.self, from: Data(blJSON.utf8))
        #expect(bl.id == "bl_123")
        #expect(bl.items.first?.title == "绍宋")
        #expect(bl.likedByMe == true)
    }

    @Test("书荒广场深链 guanye://booklist?id=... 正确解析")
    func deepLinkBooklistParsing() {
        let valid = URL(string: "guanye://booklist?id=bl_abc999")!
        #expect(BooklistPlazaService.parseDeepLinkBooklistID(from: valid) == "bl_abc999")
        let invalid = URL(string: "guanye://theme/install?id=abc")!
        #expect(BooklistPlazaService.parseDeepLinkBooklistID(from: invalid) == nil)
    }
}
