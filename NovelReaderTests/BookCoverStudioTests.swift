import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("Book Cover Studio Tests")
struct BookCoverStudioTests {

    private static func makeSamplePNGData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 96))
        let img = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 96))
        }
        return img.pngData()!
    }

    @Test("Query cleaner strips noisy extensions, edition tags, brackets and author suffixes")
    func queryCleanerStripsNoise() {
        #expect(BookCoverQueryCleaner.cleanTitle("《绍宋》精校全本.txt") == "绍宋")
        #expect(BookCoverQueryCleaner.cleanTitle("诡秘之主（校对版）作者：爱潜水的乌贼") == "诡秘之主")
        #expect(BookCoverQueryCleaner.cleanTitle("[完结] 凡人修仙传.epub") == "凡人修仙传")
        #expect(BookCoverQueryCleaner.cleanTitle("三体(无删减完整版)") == "三体")
    }

    @Test("Match scoring prioritizes exact title and matching author")
    func matchScoringRanksCandidates() {
        let exact = BookCoverQueryCleaner.titleMatchScore(
            query: "绍宋",
            candidateTitle: "绍宋",
            candidateAuthor: "榴弹怕水",
            bookAuthor: "榴弹怕水"
        )
        let exactNoAuthor = BookCoverQueryCleaner.titleMatchScore(
            query: "绍宋",
            candidateTitle: "绍宋",
            candidateAuthor: "",
            bookAuthor: "榴弹怕水"
        )
        let partial = BookCoverQueryCleaner.titleMatchScore(
            query: "绍宋",
            candidateTitle: "绍宋番外集",
            candidateAuthor: "其他人",
            bookAuthor: "榴弹怕水"
        )
        let unrelated = BookCoverQueryCleaner.titleMatchScore(
            query: "绍宋",
            candidateTitle: "明朝那些事儿",
            candidateAuthor: "当年明月",
            bookAuthor: "榴弹怕水"
        )

        #expect(exact > exactNoAuthor)
        #expect(exactNoAuthor > partial)
        #expect(partial > unrelated)
    }

    @Test("Google Books, Open Library and Bing HTML parsers extract clean cover candidates")
    func webParsersExtractCandidates() throws {
        let googleJSON = """
        {
          "items": [
            {
              "volumeInfo": {
                "title": "绍宋",
                "authors": ["榴弹怕水"],
                "imageLinks": {
                  "thumbnail": "http://books.google.com/books/content?id=123&zoom=1&edge=curl"
                }
              }
            }
          ]
        }
        """
        let googleResults = BookCoverStudioService.parseGoogleBooksResponse(Data(googleJSON.utf8), query: "绍宋", bookAuthor: "榴弹怕水")
        #expect(googleResults.count == 1)
        #expect(googleResults[0].imageURL == "https://books.google.com/books/content?id=123&zoom=2")
        #expect(googleResults[0].origin == .bookDatabase)

        let openLibJSON = """
        {
          "docs": [
            { "title": "三体", "author_name": ["刘慈欣"], "cover_i": 8231991 }
          ]
        }
        """
        let openLibResults = BookCoverStudioService.parseOpenLibraryResponse(Data(openLibJSON.utf8), query: "三体")
        #expect(openLibResults.count == 1)
        #expect(openLibResults[0].imageURL == "https://covers.openlibrary.org/b/id/8231991-L.jpg")

        let bingHTML = #"<a class="iusc" m="{&quot;murl&quot;:&quot;https://img.example.com/shao_song.jpg&quot;,&quot;purl&quot;:&quot;https://example.com/p&quot;,&quot;t&quot;:&quot;绍宋 封面&quot;}"></a>"#
        let bingResults = BookCoverStudioService.parseBingImageHTML(bingHTML, query: "绍宋")
        #expect(bingResults.count == 1)
        #expect(bingResults[0].imageURL == "https://img.example.com/shao_song.jpg")
        #expect(bingResults[0].referer == "https://example.com/p")
        #expect(bingResults[0].origin == .webSearch)
    }

    @Test("AI endpoint URL resolution and OpenAI/Gemini response parsers handle image payloads and safety blocks")
    func aiEndpointAndParsers() async throws {
        #expect(
            BookCoverStudioService.resolveOpenAIImagesURL(from: "https://api.openai.com/v1")?.absoluteString
            == "https://api.openai.com/v1/images/generations"
        )
        #expect(
            BookCoverStudioService.resolveOpenAIImagesURL(from: "https://proxy.example.com/v1/chat/completions")?.absoluteString
            == "https://proxy.example.com/v1/images/generations"
        )
        #expect(
            BookCoverStudioService.resolveOpenAIImagesURL(from: "https://ark.cn-beijing.volces.com/api/v3")?.absoluteString
            == "https://ark.cn-beijing.volces.com/api/v3/images/generations"
        )
        #expect(
            BookCoverStudioService.resolveOpenAIImagesURL(from: "https://open.bigmodel.cn/api/paas/v4")?.absoluteString
            == "https://open.bigmodel.cn/api/paas/v4/images/generations"
        )
        #expect(
            BookCoverStudioService.resolveOpenAIImagesURL(from: "https://generativelanguage.googleapis.com/v1beta/openai")?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/openai/images/generations"
        )
        #expect(
            BookCoverStudioService.resolveGeminiImageURL(from: "https://generativelanguage.googleapis.com", model: "gemini-2.5-flash-image")?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-image:generateContent"
        )
        #expect(
            BookCoverStudioService.resolveGeminiImageURL(from: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.5-flash-image")?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-image:generateContent"
        )

        let b64 = Self.makeSamplePNGData().base64EncodedString()
        let openAIPayload = #"{"data":[{"b64_json":"\#(b64)"}]}"#
        let openAIImg = try await BookCoverStudioService.parseOpenAIImageResponse(Data(openAIPayload.utf8))
        #expect(openAIImg.size.width > 0)

        let geminiPayload = #"{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/png","data":"\#(b64)"}}]}}]}"#
        let geminiImg = try BookCoverStudioService.parseGeminiImageResponse(Data(geminiPayload.utf8))
        #expect(geminiImg.size.width > 0)

        let blockedPayload = #"{"promptFeedback":{"blockReason":"SAFETY"}}"#
        do {
            _ = try BookCoverStudioService.parseGeminiImageResponse(Data(blockedPayload.utf8))
            Issue.record("Expected safetyBlocked error")
        } catch BookCoverStudioError.safetyBlocked {
            // expected
        }
        #expect(BookCoverStudioService.isSafetyRefusalMessage("Your request was rejected as a result of our safety system."))
    }

    @Test("Native composite cover renderer outputs 900x1200 JPEG for all 4 overlay styles")
    func compositeCoverRendererProducesCrispOutput() {
        let baseArtwork = UIImage(data: Self.makeSamplePNGData())!
        for style in CoverTitleOverlayStyle.allCases {
            let rendered = BookCoverStudioService.renderCompositeCover(
                artwork: baseArtwork,
                title: "《绍宋》精校全本.txt",
                author: "榴弹怕水",
                style: style
            )
            #expect(Int(rendered.size.width) == 900)
            #expect(Int(rendered.size.height) == 1200)
            let jpeg = BookCoverStudioService.downsampleToCoverJPEG(rendered)
            #expect((jpeg?.count ?? 0) > 1_000)
        }
    }

    @Test("BookshelfSheetRouter supports chained batchCoverFill -> coverStudio transitions")
    @MainActor
    func bookshelfRouterHandlesCoverStudioRoutes() {
        let router = BookshelfSheetRouter()
        let sampleBook = Book(
            title: "测试小说",
            author: "测试作者",
            sourceType: .localTXT,
            sourceIdentifier: "local",
            bookURL: "test.txt"
        )
        router.present(.batchCoverFill)
        #expect(router.activeSheet?.id == "batchCoverFill")

        // Chained transition queues coverStudio until batchCoverFill dismisses
        router.present(.coverStudio(sampleBook))
        #expect(router.activeSheet == nil)
        router.handleSheetDismissed()
        #expect(router.activeSheet?.id == "coverStudio-\(sampleBook.id.uuidString)")
    }
}
