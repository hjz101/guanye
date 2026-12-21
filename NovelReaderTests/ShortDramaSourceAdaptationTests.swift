import Foundation
import XCTest
@testable import NovelReader

final class ShortDramaSourceAdaptationTests: XCTestCase {

    private static let hongguoSourceJSON = #"""
    [
      {
        "bookSourceGroup" : "二月无雪",
        "bookSourceName" : "红果短剧",
        "bookSourceType" : 4,
        "bookSourceUrl" : "https://www.hongguostudio.com",
        "concurrentRate" : "1/1.5",
        "customButton" : false,
        "customOrder" : 4,
        "enabled" : true,
        "enabledCookieJar" : true,
        "enabledExplore" : true,
        "eventListener" : false,
        "exploreUrl" : "[{\"title\":\"全部\",\"url\":\"https://www.hongguostudio.com/vodshow/1--------{{page}}---1.html\",\"style\":{\"layout_flexGrow\":1,\"layout_flexBasisPercent\":0.4}},{\"title\":\"古装\",\"url\":\"https://www.hongguostudio.com/vodshow/51---%E5%8F%A4%E8%A3%85-----{{page}}---.html\",\"style\":{\"layout_flexGrow\":1,\"layout_flexBasisPercent\":0.4}}]",
        "header" : "{\"User-Agent\":\"Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36\",\"Referer\":\"https://www.hongguostudio.com/\"}",
        "respondTime" : 20000,
        "ruleBookInfo" : {
          "author" : "@css:li.hl-col-xs-12:contains(导演) a@text",
          "coverUrl" : "@css:.hl-dc-pic .hl-item-thumb@data-original",
          "intro" : "<useweb>\n<style>.card{color:inherit}</style>\n<div class=\"card\">\n  <div class=\"section\"><h3>影片信息</h3>\n    <div class=\"facts\">\n      <div class=\"fact\"><span class=\"off\">年份</span><span class=\"val\">{{java.getString('li.hl-col-xs-12:contains(\\'年份\\')@text##^年份：##')}}</span></div>\n      <div class=\"fact-full\"><span class=\"off\">类型</span><span class=\"val\">{{java.getString('li.hl-col-xs-12:contains(\\'类型\\') a@text').replace(/\\n+/g,'、')}}</span></div>\n      <div class=\"fact\"><span class=\"off\">状态</span><span class=\"val\">{{java.getString('li.hl-col-xs-12:contains(\\'状态\\') span@text')}}</span></div>\n    </div>\n  </div>\n  <div class=\"section\"><h3>内容简介</h3><div class=\"intro-text\">{{java.getString('.hl-content-text@text')}}</div></div>\n</div>\n</useweb>",
          "name" : "@css:.hl-dc-title@text"
        },
        "ruleContent" : {
          "content" : "@js:\nvar s=src||'';var u='';\ntry{var m=s.match(/var\\s+player_aaaa\\s*=\\s*(\\{[\\s\\S]*?\\})\\s*<\\/script>/);if(m)u=JSON.parse(m[1]).url||'';}catch(e){}\nif(!u){try{var m2=s.replace(/\\\\\\//g,'/').match(/https?:\\/\\/[^\\s\"'<>]+\\.m3u8[^\\s\"'<>]*/);if(m2)u=m2[0];}catch(e){}}\nif (book.durChapterIndex == chapter.index) { result=u; }\nelse { result=u; }\n",
          "nextContentUrl" : "@js:\nvar s=src||'';var u='';\ntry{var m=s.match(/var\\s+player_aaaa\\s*=\\s*(\\{[\\s\\S]*?\\})\\s*<\\/script>/);if(m)u=JSON.parse(m[1]).link_next||'';}catch(e){}\nresult = u ? ('https://www.hongguostudio.com' + u) : '';\n"
        },
        "ruleExplore" : {
          "bookList" : "@css:li.hl-list-item",
          "bookUrl" : "@css:a.hl-item-thumb@href",
          "coverUrl" : "@css:a.hl-item-thumb@data-original",
          "name" : "@css:a.hl-item-thumb@title"
        },
        "ruleSearch" : {
          "author" : "@css:p.hl-item-sub.hl-hidden-xs@text",
          "bookList" : "@css:li.hl-list-item",
          "bookUrl" : "@css:a.hl-item-thumb@href",
          "coverUrl" : "@css:a.hl-item-thumb@data-original",
          "intro" : "@css:p.hl-item-sub.hl-lc-2@text",
          "name" : "@css:a.hl-item-thumb@title"
        },
        "ruleToc" : {
          "chapterList" : "@css:.hl-plays-list li a[href*=\"vodplay\"]",
          "chapterName" : "@text",
          "chapterUrl" : "@href",
          "isVolume" : "false"
        },
        "searchUrl" : "https://www.hongguostudio.com/vodsearch/{{key}}----------{{page}}---.html"
      }
    ]
    """#

    private func decodeSource() throws -> LegadoBookSource {
        let sources = try JSONDecoder().decode([LegadoBookSource].self, from: Data(Self.hongguoSourceJSON.utf8))
        return try XCTUnwrap(sources.first)
    }

    func testBookSourceType4RecognizedAsShortDramaAndDecimalConcurrentRateParsed() throws {
        let source = try decodeSource()
        XCTAssertEqual(source.bookSourceType, 4)
        XCTAssertTrue(source.isVideoSource)
        XCTAssertEqual(source.preferredBookSourceType, .legadoVideo)
        XCTAssertEqual(source.mediaCategoryLabel, "短剧")

        let spec = LegadoConcurrentRateLimiter.parseRateSpec(source.concurrentRate)
        XCTAssertEqual(spec, LegadoConcurrentRateLimiter.RateSpec(maxRequests: 1, windowMilliseconds: 1500))

        let kinds = LegadoProvider.parseExploreKinds(from: source.exploreUrl ?? "")
        XCTAssertEqual(kinds.count, 2)
        XCTAssertEqual(kinds[0].title, "全部")
        XCTAssertEqual(kinds[1].title, "古装")
    }

    func testExploreBookInfoQuotedContainsTemplateAndTOCRules() async throws {
        let source = try decodeSource()
        let exploreHTML = """
        <ul>
          <li class="hl-list-item">
            <a class="hl-item-thumb" href="/voddetail/62404.html" title="我自风雨来" data-original="https://cdn.example.com/cover.jpg"></a>
          </li>
        </ul>
        """
        let exploreEngine = LegadoRuleEngine(config: LegadoJSContextConfig(source: source, baseUrl: source.bookSourceUrl))
        let exploreRule = try XCTUnwrap(LegadoProvider.effectiveExploreRule(explore: source.ruleExplore, search: source.ruleSearch))
        let books = try await exploreEngine.extractBookResultsAsync(
            rule: exploreRule,
            in: exploreHTML,
            sourceName: source.bookSourceName,
            sourceIdentifier: source.bookSourceUrl
        )
        XCTAssertEqual(books.count, 1)
        XCTAssertEqual(books[0].title, "我自风雨来")
        XCTAssertEqual(books[0].sourceType, .legadoVideo)
        XCTAssertEqual(books[0].bookURL, "https://www.hongguostudio.com/voddetail/62404.html")
        XCTAssertEqual(books[0].coverURL, "https://cdn.example.com/cover.jpg")

        let detailHTML = """
        <div class="hl-dc-pic"><span class="hl-item-thumb" data-original="https://cdn.example.com/detail.jpg"></span></div>
        <h2 class="hl-dc-title">我自风雨来</h2>
        <ul>
          <li class="hl-col-xs-12"><em class="hl-text-muted">状态：</em><span class="hl-text-conch">完结</span></li>
          <li class="hl-col-xs-12"><em class="hl-text-muted">导演：</em><a href="/d/1">张导</a></li>
          <li class="hl-col-xs-12 hl-col-sm-4"><em class="hl-text-muted">年份：</em>2026</li>
          <li class="hl-col-xs-12 hl-col-sm-4"><em class="hl-text-muted">类型：</em><a href="/t/1">古装</a><i>/</i><a href="/t/2">权谋</a></li>
        </ul>
        <span class="hl-content-text"><em>主角逆袭爽剧简介。</em></span>
        <ul class="hl-plays-list">
          <li><a href="/vodplay/62404-1-1.html">第1集</a></li>
          <li><a href="/vodplay/62404-1-2.html">第2集</a></li>
        </ul>
        """

        let infoRule = try XCTUnwrap(source.ruleBookInfo)
        let detailEngine = LegadoRuleEngine(config: LegadoJSContextConfig(source: source, baseUrl: "https://www.hongguostudio.com/voddetail/62404.html"))
        let author = try await detailEngine.evaluateStringAsync(rule: infoRule.author, in: detailHTML)
        let intro = try await detailEngine.evaluateStringAsync(rule: infoRule.intro, in: detailHTML)
        XCTAssertEqual(author, "张导")
        XCTAssertTrue(BookDetailUseWebIntroHelper.isUseWeb(intro))
        XCTAssertTrue(intro.contains("2026"), "Expected :contains('年份') template to resolve, got: \(intro)")
        XCTAssertTrue(intro.contains("古装、权谋"), "Expected .replace(/\\n+/g,'、') to resolve, got: \(intro)")
        XCTAssertTrue(intro.contains("完结"))
        XCTAssertTrue(intro.contains("主角逆袭爽剧简介。"))

        let plainIntro = BookDetailUseWebIntroHelper.plainText(from: intro)
        XCTAssertFalse(plainIntro.contains("<style"))
        XCTAssertFalse(plainIntro.contains("<useweb"))
        XCTAssertTrue(plainIntro.contains("2026"))
        XCTAssertTrue(plainIntro.contains("主角逆袭爽剧简介。"))

        let tocRule = try XCTUnwrap(source.ruleToc)
        let chapters = try await detailEngine.extractChapterMetasAsync(
            listRule: tocRule.chapterList,
            nameRule: tocRule.chapterName,
            urlRule: tocRule.chapterUrl,
            isVolumeRule: tocRule.isVolume,
            in: detailHTML,
            fallbackURL: "https://www.hongguostudio.com/voddetail/62404.html"
        )
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].title, "第1集")
        XCTAssertEqual(chapters[0].url, "https://www.hongguostudio.com/vodplay/62404-1-1.html")
        XCTAssertEqual(chapters[1].title, "第2集")
        XCTAssertEqual(chapters[1].url, "https://www.hongguostudio.com/vodplay/62404-1-2.html")
    }

    func testVideoContentRuleResolvesM3U8AndDoesNotPaginateNextEpisode() async throws {
        let source = try decodeSource()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShortDramaMockURLProtocol.self]
        let session = URLSession(configuration: config)

        let play1URL = "https://www.hongguostudio.com/vodplay/62404-1-1.html"
        let play2URL = "https://www.hongguostudio.com/vodplay/62404-1-2.html"
        ShortDramaMockURLProtocol.reset(responses: [
            play1URL: """
            <html><script>var player_aaaa={"link":"\\/vodplay\\/62404-1-1.html","link_next":"\\/vodplay\\/62404-1-2.html","url":"https:\\/\\/cdn.example.com\\/ep1\\/index.m3u8"}</script></html>
            """,
            play2URL: """
            <html><script>var player_aaaa={"link":"\\/vodplay\\/62404-1-2.html","link_next":"","url":"https:\\/\\/cdn.example.com\\/ep2\\/index.m3u8"}</script></html>
            """
        ])
        defer { ShortDramaMockURLProtocol.reset(responses: [:]) }

        let provider = LegadoProvider(source: source, session: session)
        let book = BookDescriptor(
            id: UUID(),
            title: "我自风雨来",
            sourceType: .legadoVideo,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: "https://www.hongguostudio.com/voddetail/62404.html",
            tocURL: "https://www.hongguostudio.com/voddetail/62404.html"
        )
        let ep1 = ChapterMeta(index: 0, title: "第1集", url: play1URL)

        let stream = try await provider.fetchVideoStream(for: book, chapter: ep1)
        XCTAssertEqual(stream.url.absoluteString, "https://cdn.example.com/ep1/index.m3u8")
        XCTAssertEqual(ShortDramaMockURLProtocol.requestedURLs, [play1URL])

        // Even if fetchRawChapterContent is invoked (e.g. debugger/fallback), it must NOT follow link_next into ep2.
        ShortDramaMockURLProtocol.clearRequests()
        let (raw, _, _) = try await provider.fetchRawChapterContent(for: book, chapter: ep1)
        XCTAssertEqual(raw, "https://cdn.example.com/ep1/index.m3u8")
        XCTAssertEqual(ShortDramaMockURLProtocol.requestedURLs, [play1URL])
    }

    func testDramaSeriesSeasonMatcherParsesAndOrdersMultiSeasonDramas() {
        let p1 = DramaSeriesSeasonMatcher.parse("临夏的陆凛第一季AI短剧")
        XCTAssertEqual(p1.baseTitle, "临夏的陆凛")
        XCTAssertEqual(p1.seasonNumber, 1)

        let p2 = DramaSeriesSeasonMatcher.parse("蛮荒假千金:执掌部落(第二季)")
        XCTAssertEqual(p2.baseTitle, "蛮荒假千金:执掌部落")
        XCTAssertEqual(p2.seasonNumber, 2)

        let p3 = DramaSeriesSeasonMatcher.parse("列车求生,我有无数彩色符文科技 第三季")
        XCTAssertEqual(p3.baseTitle, "列车求生,我有无数彩色符文科技")
        XCTAssertEqual(p3.seasonNumber, 3)

        let p4 = DramaSeriesSeasonMatcher.parse("深情诱引2")
        XCTAssertEqual(p4.baseTitle, "深情诱引")
        XCTAssertEqual(p4.seasonNumber, 2)

        XCTAssertTrue(LegadoProvider.isVideoBookURL("https://www.hongguostudio.com/voddetail/62404.html"))
        XCTAssertTrue(LegadoProvider.isVideoBookURL("https://www.hongguostudio.com/vodplay/62404-1-1.html"))

        let s1 = SearchBookResult(
            id: "s1", title: "国师定大明第一季", author: "未知", intro: "", coverURL: nil,
            bookURL: "https://www.hongguostudio.com/voddetail/101.html",
            tocURL: "https://www.hongguostudio.com/voddetail/101.html",
            latestChapter: "全集", sourceName: "红果短剧",
            sourceIdentifier: "https://www.hongguostudio.com", sourceType: .legadoVideo
        )
        let s3 = SearchBookResult(
            id: "s3", title: "国师定大明第三季", author: "未知", intro: "", coverURL: nil,
            bookURL: "https://www.hongguostudio.com/voddetail/103.html",
            tocURL: "https://www.hongguostudio.com/voddetail/103.html",
            latestChapter: "全集", sourceName: "红果短剧",
            sourceIdentifier: "https://www.hongguostudio.com", sourceType: .legadoVideo
        )
        let s2 = SearchBookResult(
            id: "s2", title: "国师定大明(第二季)", author: "未知", intro: "", coverURL: nil,
            bookURL: "https://www.hongguostudio.com/voddetail/102.html",
            tocURL: "https://www.hongguostudio.com/voddetail/102.html",
            latestChapter: "全集", sourceName: "红果短剧",
            sourceIdentifier: "https://www.hongguostudio.com", sourceType: .legadoVideo
        )
        let unrelated = SearchBookResult(
            id: "u1", title: "大明风华第一季", author: "未知", intro: "", coverURL: nil,
            bookURL: "https://www.hongguostudio.com/voddetail/999.html",
            tocURL: "https://www.hongguostudio.com/voddetail/999.html",
            latestChapter: "全集", sourceName: "红果短剧",
            sourceIdentifier: "https://www.hongguostudio.com", sourceType: .legadoVideo
        )

        let seasons = DramaSeriesSeasonMatcher.extractRelatedSeasons(for: s1, from: [s3, unrelated, s2, s1])
        XCTAssertEqual(seasons.map(\.displayLabel), ["第1季", "第2季", "第3季"])
        XCTAssertEqual(seasons.map(\.isCurrent), [true, false, false])
        XCTAssertEqual(seasons.map(\.result.bookURL), [s1.bookURL, s2.bookURL, s3.bookURL])
    }
}

private final class ShortDramaMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var responses: [String: String] = [:]
    private nonisolated(unsafe) static var requests: [String] = []

    static var requestedURLs: [String] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    static func reset(responses map: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        responses = map
        requests = []
    }

    static func clearRequests() {
        lock.lock(); defer { lock.unlock() }
        requests = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let urlStr = request.url?.absoluteString ?? ""
        Self.lock.lock()
        Self.requests.append(urlStr)
        let body = Self.responses[urlStr]
        Self.lock.unlock()

        let status = body != nil ? 200 : 404
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
