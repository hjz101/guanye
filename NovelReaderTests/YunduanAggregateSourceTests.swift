import CommonCrypto
import CryptoKit
import Foundation
import XCTest
@testable import NovelReader

final class YunduanAggregateSourceTests: XCTestCase {
    private final class MockURLProtocol: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStore() throws -> (LegadoRuntimeStore, String) {
        let suite = "YunduanTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (LegadoRuntimeStore(defaults: defaults), suite)
    }

    private static func encryptAESGCMEnvelope(_ plaintext: String, keyString: String = "aB3#dE7$gH1!jK5mNp9@rS2%tU6&vW0x") throws -> String {
        let key = SymmetricKey(data: Data(keyString.utf8))
        let nonce = try AES.GCM.Nonce(data: Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]))
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key, nonce: nonce)
        let envelope: [String: String] = [
            "alg": "aes-256-gcm",
            "iv": Data(nonce).base64EncodedString(),
            "tag": sealed.tag.base64EncodedString(),
            "data": sealed.ciphertext.base64EncodedString()
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    func testBookSourceRoundTripsYunduanAdvancedFields() throws {
        let json = """
        [{
          "bookSourceName": "☁️云端聚合",
          "bookSourceUrl": "云端聚合",
          "bookSourceType": 0,
          "customButton": true,
          "eventListener": true,
          "enabled": true,
          "enabledCookieJar": false,
          "ruleToc": {
            "chapterList": "$.data",
            "chapterName": "$.title",
            "chapterUrl": "$.url",
            "isVolume": "$.is_volume",
            "isVip": "$.is_vip",
            "isPay": "$.is_pay"
          },
          "ruleContent": {
            "content": "@js:result",
            "callBackJs": "event == 'clickCustomButton'",
            "payAction": "result = true;",
            "subContent": "@js:result"
          }
        }]
        """
        let decoded = try LegadoBookSource.decodeSources(from: Data(json.utf8))
        let src = try XCTUnwrap(decoded.first)
        XCTAssertEqual(src.customButton, true)
        XCTAssertEqual(src.eventListener, true)
        XCTAssertEqual(src.ruleToc?.isVolume, "$.is_volume")
        XCTAssertEqual(src.ruleToc?.isVip, "$.is_vip")
        XCTAssertEqual(src.ruleToc?.isPay, "$.is_pay")
        XCTAssertEqual(src.ruleContent?.callBackJs, "event == 'clickCustomButton'")
        XCTAssertEqual(src.ruleContent?.payAction, "result = true;")
        XCTAssertEqual(src.ruleContent?.subContent, "@js:result")

        let reEncoded = try JSONEncoder().encode(src)
        let roundTripped = try JSONDecoder().decode(LegadoBookSource.self, from: reEncoded)
        XCTAssertEqual(roundTripped, src)
    }

    func testSingleDESAndAESByteArraySymmetricCrypto() async throws {
        let (store, suite) = try makeIsolatedStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        // 1. Verify single DES/CBC/PKCS5Padding uses 8-byte DES block (5-byte input -> 8-byte cipher, vs 16-byte AES)
        let plain = "hello"
        let jsDES = try await LegadoJSSandbox.evaluateAsync(
            script: """
            let c = java.createSymmetricCrypto("DES/CBC/PKCS5Padding", "KW8Dvm2N", "1ae2c94b");
            let enc = c.encryptBase64(result);
            let dec = c.decryptStr(enc);
            enc + "|" + dec;
            """,
            result: plain,
            config: LegadoJSContextConfig(baseUrl: "云端聚合", store: store)
        )
        let parts = jsDES.split(separator: "|", maxSplits: 1).map(String.init)
        XCTAssertEqual(parts.count, 2)
        let cipherData = try XCTUnwrap(Data(base64Encoded: parts[0]))
        XCTAssertEqual(cipherData.count, kCCBlockSizeDES)
        XCTAssertEqual(parts[1], plain)

        // 2. Verify AES/CBC/PKCS5Padding decryptStr accepts `java.base64DecodeToByteArray(data)`
        let aesCipherB64 = LegadoJSSandbox.symmetricCryptBase64(
            input: "云端聚合测试明文",
            key: "F#kL9$mQpR2&sVzX",
            iv: "7HnT3!cW8@xM0yBv",
            transformation: "AES/CBC/PKCS5Padding",
            decrypt: false
        )
        let jsAES = try await LegadoJSSandbox.evaluateAsync(
            script: """
            var encryptedBytes = java.base64DecodeToByteArray(result);
            var crypto = java.createSymmetricCrypto("AES/CBC/PKCS5Padding", "F#kL9$mQpR2&sVzX", "7HnT3!cW8@xM0yBv");
            crypto.decryptStr(encryptedBytes);
            """,
            result: aesCipherB64,
            config: LegadoJSContextConfig(baseUrl: "云端聚合", store: store)
        )
        XCTAssertEqual(jsAES, "云端聚合测试明文")
    }

    func testPostAndGetExposeSetCookieHeadersToArray() async throws {
        let (store, suite) = try makeIsolatedStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let session = makeMockSession()
        defer { MockURLProtocol.handler = nil }

        MockURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let resp = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: [
                    "Content-Type": "text/plain; charset=utf-8",
                    "Set-Cookie": "PHPSESSID=abc123; Path=/, stv_uid=9988; Expires=Wed, 21 Oct 2030 07:28:00 GMT; Path=/"
                ]
            ))
            return (resp, Data("success".utf8))
        }

        let output = try await LegadoJSSandbox.evaluateAsync(
            script: """
            let res = java.post("https://sangtacviet.com/index.php?ajax=login", "username=u&psw=p", {"User-Agent": "UA"});
            let sets = res.headers("set-cookie").toArray();
            res.body() + "|" + sets.join("; ");
            """,
            result: "",
            config: LegadoJSContextConfig(baseUrl: "云端聚合", store: store, session: session)
        )
        XCTAssertTrue(output.hasPrefix("success|"))
        XCTAssertTrue(output.contains("PHPSESSID=abc123"))
        XCTAssertTrue(output.contains("stv_uid=9988"))
    }

    func testArraySourceVariableMediaModeDetectionAndCloudShowCmt() throws {
        let (store, suite) = try makeIsolatedStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        store.setSourceVariable(#"[{"discover_mode":"audio","host":"https://s2.aiyunsy.com","fanqie_sessionid":"sess_42"}]"#, sourceKey: "云端聚合")
        XCTAssertTrue(LegadoProvider.isSourceInAudioMode(sourceURL: "云端聚合", store: store))
        XCTAssertFalse(LegadoProvider.isSourceInMangaMode(sourceURL: "云端聚合", store: store))

        store.setSourceVariable(#"[{"discover_mode":"comic"}]"#, sourceKey: "云端聚合")
        XCTAssertTrue(LegadoProvider.isSourceInMangaMode(sourceURL: "云端聚合", store: store))
        XCTAssertFalse(LegadoProvider.isSourceInAudioMode(sourceURL: "云端聚合", store: store))

        store.setSourceVariable(#"[{"discover_mode":"video"}]"#, sourceKey: "云端聚合")
        XCTAssertTrue(LegadoProvider.isSourceInVideoMode(sourceURL: "云端聚合", store: store))

        // Verify cloud showCmt SVG paragraph bubble synthesizes comment URL
        let svgB64 = Data("<svg><text>18</text></svg>".utf8).base64EncodedString()
        let html = """
        <p>这是第一段正文。<img src="data:image/svg+xml;base64,\(svgB64),{"js":"showCmt('712345','987654','1','2026','番茄小说')","style":"TEXT"}"></p>
        """
        let parsed = ChapterCommentParser.parse(html, sourceBaseURL: "https://s2.aiyunsy.com", sessionToken: "sess_42")
        XCTAssertEqual(parsed.plainText, "这是第一段正文。")
        let anchor = try XCTUnwrap(parsed.comments.anchors.first)
        XCTAssertEqual(anchor.kind, .paragraph)
        XCTAssertEqual(anchor.count, 18)
        XCTAssertEqual(
            anchor.remoteURL,
            "https://s2.aiyunsy.com/comment?tab=paras&book_id=712345&item_id=987654&para=1&source=%E7%95%AA%E8%8C%84%E5%B0%8F%E8%AF%B4&session=sess_42"
        )
    }

    func testExploreKindsHandlesTextInputActionButtonsAndUnicodeDividers() {
        let raw = """
        [
          {"title":"☃关键词💭：书名/作者","type":"text"},
          {"title":"🔍搜索","type":"button","action":"java.searchBook(infoMap['☃关键词💭：书名/作者'] || '')"},
          {"title":"🔘书源设置","type":"button","action":"paraSettings.call(this)"},
          {"title":"模式","type":"select","chars":["📖小说","🎧听书","🌈漫画","▶️短剧"],"default":"📖小说","action":"setConfig({discover_mode:'audio'})"},
          {"title":"────────","url":""},
          {"title":"热门榜单","url":"https://s1.aiyunsy.com/api/discover/books,{\\"method\\":\\"POST\\",\\"body\\":\\"{}\\"}"}
        ]
        """
        let kinds = LegadoProvider.parseExploreKinds(from: raw)
        XCTAssertEqual(kinds.count, 5, "Unicode divider should be filtered out")
        XCTAssertTrue(kinds[0].isTextInput)
        XCTAssertFalse(kinds[0].isHeader)
        XCTAssertTrue(kinds[1].isActionButton)
        XCTAssertTrue(kinds[2].isActionButton)
        XCTAssertTrue(kinds[3].isSelectFilter)
        XCTAssertEqual(kinds[4].title, "热门榜单")
        XCTAssertFalse(kinds[4].isHeader)
    }

    func testRealYunduanSourceEndToEndPipelineWhenFilePresent() async throws {
        let sourcePath = "/Users/a138/Library/Containers/com.tencent.qq/Data/Downloads/☁️云端聚合V6.20261201.2(1)(1).json"
        guard FileManager.default.fileExists(atPath: sourcePath) else {
            return
        }
        let rawData = try Data(contentsOf: URL(fileURLWithPath: sourcePath))
        let sources = try LegadoBookSource.decodeSources(from: rawData)
        let source = try XCTUnwrap(sources.first)
        XCTAssertEqual(source.bookSourceName, "☁️云端聚合")
        XCTAssertEqual(source.customButton, true)
        XCTAssertEqual(source.eventListener, true)
        XCTAssertNotNil(source.ruleContent?.callBackJs)
        XCTAssertNotNil(source.ruleContent?.payAction)
        XCTAssertNotNil(source.ruleContent?.subContent)

        let (store, suite) = try makeIsolatedStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let session = makeMockSession()
        defer { MockURLProtocol.handler = nil }

        let tokenB64 = Data("plain_secret_token_123".utf8).base64EncodedString()
        var capturedSignHeaders: [String: String] = [:]

        MockURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let path = url.path
            let resp = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json; charset=utf-8"]
            ))

            if path == "/api/login" {
                let payload = """
                {"code":0,"data":{"token":"\(tokenB64)","user":{"nickname":"测试用户","email":"u@test.com"}}}
                """
                return (resp, Data(payload.utf8))
            }
            if path == "/api/source" {
                let payload = """
                [{"name":"番茄小说","tab":"novel","enabled":true,"sort":1},{"name":"番茄听书","tab":"audio","enabled":true,"sort":2}]
                """
                return (resp, Data(payload.utf8))
            }
            if path == "/api/discover" {
                let payload = """
                {"code":0,"data":[{"title":"玄幻热榜","sing":"s_xh"}]}
                """
                return (resp, Data(payload.utf8))
            }
            if path == "/api/search" {
                capturedSignHeaders = req.allHTTPHeaderFields ?? [:]
                let plain = """
                {"code":0,"data":{"list":[{"title":"十日终焉","author":"杀虫队队员","cover":"https://img.test/1.jpg","desc":"悬疑无限流","tags":"悬疑","latest_chapter_title":"第100章","word_count":"100万字","source":"番茄小说","sing":"sig1","tab":"novel","book_id":"b_1001"}]}}
                """
                let enc = try Self.encryptAESGCMEnvelope(plain)
                return (resp, Data(enc.utf8))
            }
            if path == "/api/detail" {
                let plain = """
                {"code":0,"data":{"title":"十日终焉","author":"杀虫队队员","cover":"https://img.test/1.jpg","desc":"完整简介内容","tags":"悬疑,无限流","latest_chapter_title":"第100章","word_count":"100万字","source":"番茄小说","sing":"sig1","tab":"novel","book_id":"b_1001"}}
                """
                let enc = try Self.encryptAESGCMEnvelope(plain)
                return (resp, Data(enc.utf8))
            }
            if path == "/api/catalog" {
                let plain = """
                {"code":0,"data":[{"title":"第一卷","is_volume":true},{"title":"第一章 终焉之地","is_volume":false,"sing":"csig1","book_id":"b_1001","item_id":"c_1","content_md5":"m1","chapter_index":1,"source":"番茄小说"}]}
                """
                let enc = try Self.encryptAESGCMEnvelope(plain)
                return (resp, Data(enc.utf8))
            }
            if path == "/api/content" {
                let svgB64 = Data("<svg><text>9</text></svg>".utf8).base64EncodedString()
                let htmlContent = """
                <p>终焉之地开启了第一场游戏。<img src="data:image/svg+xml;base64,\(svgB64),{"js":"showCmt('b_1001','c_1','0','2026','番茄小说')","style":"TEXT"}"></p>
                """
                let obj: [String: Any] = [
                    "code": 0,
                    "data": [
                        "content": htmlContent,
                        "tab": "novel"
                    ]
                ]
                let plainData = try JSONSerialization.data(withJSONObject: obj)
                let plain = String(data: plainData, encoding: .utf8) ?? "{}"
                let enc = try Self.encryptAESGCMEnvelope(plain)
                return (resp, Data(enc.utf8))
            }
            return (resp, Data("{}".utf8))
        }

        let provider = LegadoProvider(source: source, store: store, session: session)

        // 1. Login via `login(true)` saves token into `source.putLoginHeader` without leaking input form JSON
        let loginOut = try await provider.executeLoginAction(
            action: "login(true)",
            formValues: ["邮箱": "u@test.com", "密码": "secret"]
        )
        XCTAssertFalse(loginOut.contains("secret"))
        XCTAssertEqual(store.getLoginHeader(sourceKey: source.bookSourceUrl), tokenB64)

        // 2. Search with AES-256-GCM encrypted response & signed dynamic headers
        let books = try await provider.search(keyword: "十日终焉")
        XCTAssertEqual(books.count, 1)
        let firstBook = try XCTUnwrap(books.first)
        XCTAssertEqual(firstBook.title, "十日终焉")
        XCTAssertTrue(firstBook.bookURL.hasPrefix("data:detailsUrl;base64,"))
        XCTAssertEqual(capturedSignHeaders["x-novel-token"], tokenB64)
        XCTAssertEqual(capturedSignHeaders["x-novel-version"], "10")
        XCTAssertFalse((capturedSignHeaders["x-novel-public"] ?? "").isEmpty)

        // 3. Book info + TOC via `data:detailsUrl` -> `data:catalogUrl`
        let descriptor = BookDescriptor(
            id: UUID(),
            title: firstBook.title,
            sourceType: source.preferredBookSourceType,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: firstBook.bookURL,
            tocURL: firstBook.tocURL
        )
        let (chapters, bookInfo) = try await provider.fetchChaptersAndBookInfo(for: descriptor, extractBookInfo: true)
        XCTAssertEqual(bookInfo?.author, "杀虫队队员")
        XCTAssertTrue((bookInfo?.intro ?? "").contains("完整简介内容"))
        let readableChapter = try XCTUnwrap(chapters.first(where: { !$0.url.isEmpty }))
        XCTAssertEqual(readableChapter.title, "第一章 终焉之地")
        XCTAssertTrue(readableChapter.url.hasPrefix("data:contentUrl;base64,"))

        // 4. Structured content + AES-256-GCM decryption + showCmt comment URL synthesis
        let structured = try await provider.fetchStructuredContent(for: descriptor, chapter: readableChapter)
        XCTAssertEqual(structured.plainText, "终焉之地开启了第一场游戏。")
        let cmtAnchor = try XCTUnwrap(structured.comments.anchors.first)
        XCTAssertEqual(cmtAnchor.count, 9)
        XCTAssertTrue((cmtAnchor.remoteURL ?? "").contains("https://s1.aiyunsy.com/comment?tab=paras&book_id=b_1001&item_id=c_1&para=0"))

        // 5. Explore kinds + mode filter switch persists `[config]` array and updates media mode
        let exploreKinds = try await provider.fetchExploreKinds()
        let modeFilter = try XCTUnwrap(exploreKinds.first(where: { $0.isSelectFilter && $0.title == "模式" }))
        XCTAssertTrue(exploreKinds.contains(where: { $0.title == "玄幻热榜" && !$0.url.isEmpty }))
        _ = try await provider.executeExploreFilterAction(
            kind: modeFilter,
            selectedOption: "🎧听书",
            allFilters: exploreKinds.filter(\.isSelectFilter)
        )
        XCTAssertTrue(LegadoProvider.isSourceInAudioMode(sourceURL: source.bookSourceUrl, store: store))
    }

    func testLRCSubtitleParsingAndOrdering() {
        let lrc = """
        [ti:第一章]
        [ar:主播]
        [00:12.50]第二句台词
        [00:01.20][00:25.00]重复句
        [00:05.00]第一句台词
        """
        let lines = LegadoProvider.parseLRCSubtitles(lrc)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0].text, "重复句")
        XCTAssertEqual(lines[0].time, 1.20, accuracy: 0.01)
        XCTAssertEqual(lines[1].text, "第一句台词")
        XCTAssertEqual(lines[1].time, 5.0, accuracy: 0.01)
        XCTAssertEqual(lines[2].text, "第二句台词")
        XCTAssertEqual(lines[2].time, 12.5, accuracy: 0.01)
        XCTAssertEqual(lines[3].text, "重复句")
        XCTAssertEqual(lines[3].time, 25.0, accuracy: 0.01)

        let plain = LegadoProvider.parseLRCSubtitles("无时间戳第一段\n\n无时间戳第二段")
        XCTAssertEqual(plain.map(\.text), ["无时间戳第一段", "无时间戳第二段"])
        XCTAssertEqual(plain.map(\.time), [-1, -1])
    }

    func testRealYunduanCallbacksPayActionAndSubContent() async throws {
        let sourcePath = "/Users/a138/Library/Containers/com.tencent.qq/Data/Downloads/☁️云端聚合V6.20261201.2(1)(1).json"
        guard FileManager.default.fileExists(atPath: sourcePath) else { return }
        let rawData = try Data(contentsOf: URL(fileURLWithPath: sourcePath))
        let source = try XCTUnwrap(try LegadoBookSource.decodeSources(from: rawData).first)

        let (store, suite) = try makeIsolatedStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let session = makeMockSession()
        defer { MockURLProtocol.handler = nil }

        store.setSourceVariable(
            #"[{"shelf_sync":"on","fanqie_sessionid":"fq_sess_1","jj_token":"12345_token"}]"#,
            sourceKey: source.bookSourceUrl
        )

        var shelfSyncActions: [String] = []
        var buyRequestHit = false
        var lrcRequestHit = false

        func readBodyString(_ req: URLRequest) -> String {
            if let data = req.httpBody {
                return String(data: data, encoding: .utf8) ?? ""
            }
            guard let stream = req.httpBodyStream else { return "" }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                data.append(buf, count: n)
            }
            return String(data: data, encoding: .utf8) ?? ""
        }

        MockURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let path = url.path
            let resp = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json; charset=utf-8"]
            ))
            if path == "/api/bookshelf/sync" {
                let bodyStr = readBodyString(req)
                if bodyStr.contains("\"action\":\"add\"") { shelfSyncActions.append("add") }
                if bodyStr.contains("\"action\":\"del\"") { shelfSyncActions.append("del") }
                return (resp, Data(#"{"code":0,"message":"ok"}"#.utf8))
            }
            if path == "/androidapi/buy" {
                let bodyStr = readBodyString(req)
                if bodyStr.contains("novelId=888") && bodyStr.contains("chapters=999") && bodyStr.contains("sign=") {
                    buyRequestHit = true
                }
                return (resp, Data(#"{"message":"购买成功"}"#.utf8))
            }
            if path == "/api/lrc" {
                lrcRequestHit = true
                let plain = #"{"code":0,"data":{"lrc":"[00:00.50]欢迎收听\n[00:04.00]精彩继续"}}"#
                let enc = try Self.encryptAESGCMEnvelope(plain)
                return (resp, Data(enc.utf8))
            }
            return (resp, Data("{}".utf8))
        }

        let provider = LegadoProvider(source: source, store: store, session: session)
        XCTAssertTrue(provider.supportsCustomButtonAction)
        XCTAssertTrue(provider.supportsEventListener)
        XCTAssertTrue(provider.supportsAuthorCallback)
        XCTAssertTrue(provider.supportsPayAction)
        XCTAssertTrue(provider.supportsSubContent)

        let tocPayload = Data(#"{"source":"番茄小说","book_id":"b_99"}"#.utf8).base64EncodedString()
        let tocURL = #"data:catalogUrl;base64,\#(tocPayload),{"type":"qingci"}"#
        let book = BookDescriptor(
            id: UUID(),
            title: "测试书",
            sourceType: .legadoSource,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: tocURL,
            tocURL: tocURL
        )

        let added = try await provider.runContentCallback(event: "addBookShelf", book: book)
        let deleted = try await provider.runContentCallback(event: "delBookShelf", book: book)
        XCTAssertTrue(added)
        XCTAssertTrue(deleted)
        XCTAssertEqual(shelfSyncActions, ["add", "del"])

        let jjChapterPayload = Data(#"{"source":"晋江","book_id":"888","item_id":"999"}"#.utf8).base64EncodedString()
        let jjChapter = ChapterMeta(index: 0, title: "VIP章", url: #"data:contentUrl;base64,\#(jjChapterPayload),{"type":"qingci"}"#)
        let unlocked = try await provider.runPayAction(book: book, chapter: jjChapter)
        XCTAssertTrue(unlocked)
        XCTAssertTrue(buyRequestHit)

        let audioChapterPayload = Data(#"{"source":"番茄听书","book_id":"a_1","item_id":"ep_1"}"#.utf8).base64EncodedString()
        let audioChapter = ChapterMeta(index: 0, title: "第1集", url: #"data:contentUrl;base64,\#(audioChapterPayload),{"type":"qingci"}"#)
        let rawLRC = try await provider.fetchSubContent(for: book, chapter: audioChapter)
        XCTAssertTrue(lrcRequestHit)
        let parsedLRC = LegadoProvider.parseLRCSubtitles(rawLRC)
        XCTAssertEqual(parsedLRC.map(\.text), ["欢迎收听", "精彩继续"])
        XCTAssertEqual(parsedLRC.map(\.time), [0.5, 4.0])
    }
}
