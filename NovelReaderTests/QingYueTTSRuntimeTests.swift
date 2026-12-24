import Foundation
import XCTest
@testable import NovelReader

final class QingYueTTSRuntimeTests: XCTestCase {
    func testParseQingYueHTMLTTSSingleArrayAndConcatenatedArrays() throws {
        let htmlA = "<!DOCTYPE html><html><script>async function getttsurl(){return '{}';}</script></html>"
        let htmlB = "<!DOCTYPE html><html><script>async function getttsurl(){return '{}';}</script></html>"
        let payloadA = try String(data: JSONSerialization.data(withJSONObject: [
            ["name": "小米_纳米（四音色旁白）", "html": htmlA, "login": true]
        ]), encoding: .utf8)!
        let payloadB = try String(data: JSONSerialization.data(withJSONObject: [
            ["name": "MiMo-清芸（女，18岁）", "html": htmlB, "login": true]
        ]), encoding: .utf8)!

        // 1. Standard JSON array + AppFileImport sniffer
        let parsedA = CustomHTTPTTSConfig.parseLegadoHttpTTSList(payloadA)
        XCTAssertEqual(parsedA.count, 1)
        XCTAssertTrue(parsedA[0].isQingYueHTMLScript)
        XCTAssertTrue(parsedA[0].hasLoginConfig)
        XCTAssertEqual(parsedA[0].effectiveSourceKey, "qysgTTS:小米_纳米（四音色旁白）")
        XCTAssertNotNil(parsedA[0].asLegadoBookSource().qingyueHTMLScript)

        let rawJSONObj = try JSONSerialization.jsonObject(with: Data(payloadA.utf8))
        XCTAssertTrue(AppFileImport.looksLikeLegadoHttpTTSJSON(rawJSONObj))

        // 2. Concatenated arrays `[...][...]`
        let concatenated = CustomHTTPTTSConfig.parseLegadoHttpTTSList(payloadA + payloadB)
        XCTAssertEqual(concatenated.count, 2)
        XCTAssertEqual(concatenated.map(\.name), ["小米_纳米（四音色旁白）", "MiMo-清芸（女，18岁）"])

        // 3. Codable roundtrip preserves htmlScript
        let encoded = try JSONEncoder().encode(parsedA[0])
        let decoded = try JSONDecoder().decode(CustomHTTPTTSConfig.self, from: encoded)
        XCTAssertEqual(decoded.htmlScript, htmlA)
        XCTAssertTrue(decoded.isQingYueHTMLScript)
    }

    @MainActor
    func testQingYueWebViewBridgeSharedKeyLoginGetReadBookAndMiMoSynthesis() async throws {
        let suite = "QingYueBridge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            QingYueTTSRuntimePool.shared.invalidateAll()
            QingYueMockURLProtocol.reset()
        }
        let store = LegadoRuntimeStore(defaults: defaults)

        let fakeWAV = Data(repeating: 0x41, count: 128)
        QingYueMockURLProtocol.responseWAV = fakeWAV

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [QingYueMockURLProtocol.self]
        let session = URLSession(configuration: sessionConfig)

        let script1HTML = """
        <!DOCTYPE html><html lang="zh-CN"><body></body><script>
        var KEY_FIELD = "小米 MiMo API Key";
        async function getloginurl() {
          var shared = await window.flutter_inappwebview.callHandler('cache.allget', 'mimo_shared_api_key') || '';
          return JSON.stringify([
            { name: 'MiMo · 清芸（女，18岁，纯净知性）', type: 'text' },
            { name: '人物角色：一位纯净而美好的艺术系少女。', type: 'text' },
            { name: '────────────────────', type: 'text' },
            { name: shared ? '✅ 已设置共享密钥' : '⚠️ 首次使用请填写', type: 'text' },
            { name: KEY_FIELD, type: 'password' }
          ]);
        }
        async function login() {
          var raw = await window.flutter_inappwebview.callHandler('cache.get', 'LoginInfo');
          var info = JSON.parse(raw || '{}');
          if (info[KEY_FIELD]) {
            await window.flutter_inappwebview.callHandler('cache.allset', 'mimo_shared_api_key', info[KEY_FIELD]);
          }
          return 'saved';
        }
        async function getttsurl(speakText, speechRate, juese, gender) {
          var key = await window.flutter_inappwebview.callHandler('cache.allget', 'mimo_shared_api_key');
          var bookRaw = await window.flutter_inappwebview.callHandler('getReadBook');
          var resp = await window.flutter_inappwebview.callHandler(
            'http', 'post', 'https://api.xiaomimimo.com/v1/chat/completions',
            JSON.stringify({ text: speakText, rate: speechRate, book: JSON.parse(bookRaw || '{}') }),
            JSON.stringify({ 'Content-Type': 'application/json', 'api-key': key }),
            true, 'application/json'
          );
          var payload = JSON.parse(resp.data);
          return JSON.stringify({ method: 'data', url: '', headers: {}, body: payload.choices[0].message.audio.data });
        }
        </script></html>
        """

        let script2HTML = """
        <!DOCTYPE html><html lang="zh-CN"><body></body><script>
        async function getttsurl(speakText, speechRate) {
          return JSON.stringify({ method: 'mimo', url: '旁白自然朗读', headers: {}, body: '白桦' });
        }
        </script></html>
        """

        let config1 = CustomHTTPTTSConfig(
            name: "MiMo-清芸",
            urlTemplate: "qysg://MiMo-清芸",
            sourceKey: "qysgTTS:test-qingyun-\(UUID().uuidString)",
            htmlScript: script1HTML
        )
        let config2 = CustomHTTPTTSConfig(
            name: "MiMo-旁白",
            urlTemplate: "qysg://MiMo-旁白",
            sourceKey: "qysgTTS:test-narrator-\(UUID().uuidString)",
            htmlScript: script2HTML
        )

        // 1. Resolve login UI & verify read-only info line filtering
        let items = await QingYueTTSRuntimePool.shared.resolveLoginUI(
            sourceKey: config1.effectiveSourceKey,
            html: script1HTML,
            store: store
        )
        XCTAssertEqual(items.count, 5)
        let editable = items.filter { !BookSourceLoginView.isQingYueReadOnlyInfoItem($0) }
        XCTAssertEqual(editable.map(\.name), ["小米 MiMo API Key"])

        // 2. Run login() -> persists shared API key via cache.allset
        let loginOut = try await QingYueTTSRuntimePool.shared.executeLoginAction(
            action: "login()",
            sourceKey: config1.effectiveSourceKey,
            html: script1HTML,
            formValues: ["小米 MiMo API Key": "sk-mimo-shared-test-key"],
            store: store
        )
        XCTAssertEqual(loginOut, "saved")

        // 3. Synthesize via bridged `http` + `getReadBook` -> decodes Base64 WAV
        QingYueTTSRuntimePool.shared.activeReadBook = QingYueReadBookSnapshot(
            bookUrl: "book://test-1",
            name: "绍宋",
            durChapterIndex: 77,
            chapterTitle: "第七十七章 奉礼"
        )
        let audio1 = try await TTSRemoteSynthesizer.synthesizeCustomHTTP(
            text: "天下大势分久必合。",
            rateMultiplier: 1.25,
            config: config1,
            session: session,
            store: store
        )
        XCTAssertEqual(audio1, fakeWAV)
        XCTAssertEqual(QingYueMockURLProtocol.lastAPIKey, "sk-mimo-shared-test-key")
        XCTAssertTrue(QingYueMockURLProtocol.lastBodyText.contains("绍宋"))

        // 4. Second script returns host-builtin `{ method: 'mimo', body: '白桦' }` and reuses shared API key
        let audio2 = try await TTSRemoteSynthesizer.synthesizeCustomHTTP(
            text: "测试预置旁白。",
            rateMultiplier: 1.0,
            config: config2,
            session: session,
            store: store
        )
        XCTAssertEqual(audio2, fakeWAV)
        XCTAssertEqual(QingYueMockURLProtocol.lastAPIKey, "sk-mimo-shared-test-key")
        XCTAssertTrue(QingYueMockURLProtocol.lastBodyText.contains("白桦"))
    }

    @MainActor
    func testQingYuePersistentStoreEncryptsAtRestAndBlankPasswordPreservesSavedAPIKey() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QingYuePersistentTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let secret = "sk-mimo-very-secret-key-987654"
        let writer = QingYuePersistentStore(directoryURL: dir)
        writer.writeShared(secret, key: "mimo_shared_api_key")
        writer.writeLocal("cookie=abc123", sourceKey: "qysgTTS:demo", key: "qysg_nano_cookie_v1")
        writer.writeLoginInfoJSON(#"{"小米 MiMo TTS API Key（必填）":"sk-mimo-very-secret-key-987654"}"#, sourceKey: "qysgTTS:demo")

        // Verify disk files do not store plaintext API key.
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "qysg" }
        XCTAssertEqual(files.count, 3)
        for file in files {
            let raw = try Data(contentsOf: file)
            XCTAssertNil(String(data: raw, encoding: .utf8)?.range(of: secret))
        }

        // Fresh store instance recovers all entries cleanly (survives app relaunch / cache purge / cert re-sign).
        let reader = QingYuePersistentStore(directoryURL: dir)
        XCTAssertEqual(reader.readShared(key: "mimo_shared_api_key"), secret)
        XCTAssertEqual(reader.readLocal(sourceKey: "qysgTTS:demo", key: "qysg_nano_cookie_v1"), "cookie=abc123")
        XCTAssertEqual(reader.readLoginInfoMap(sourceKey: "qysgTTS:demo")?["小米 MiMo TTS API Key（必填）"], secret)

        // Blank password field must NOT clobber an existing saved API key when tapping buttons or saving.
        let uiItems = [
            LegadoLoginUIItem(name: "小米 MiMo API Key", type: "password", action: nil)
        ]
        let preserved = BookSourceLoginView.mergedLoginInfoForPersist(
            existing: ["小米 MiMo API Key": secret],
            formValues: ["小米 MiMo API Key": "   "],
            uiItems: uiItems
        )
        XCTAssertEqual(preserved["小米 MiMo API Key"], secret)

        let replaced = BookSourceLoginView.mergedLoginInfoForPersist(
            existing: ["小米 MiMo API Key": secret],
            formValues: ["小米 MiMo API Key": "sk-new-key"],
            uiItems: uiItems
        )
        XCTAssertEqual(replaced["小米 MiMo API Key"], "sk-new-key")

        // Chinese secret keys are also classified as secret.
        XCTAssertTrue(QingYueTTSRuntime.isSecretSharedKey("小米密钥"))
        XCTAssertTrue(QingYueTTSRuntime.isSecretSharedKey("mimo_shared_api_key"))

        // Known MiMo key in LoginInfo auto-syncs to shared MiMo cache.
        QingYueTTSRuntime.syncKnownMiMoKeyIfPresent(
            from: ["小米 MiMo TTS API Key（必填）": "sk-synced-key"],
            persistentStore: reader,
            saveToKeychain: false
        )
        XCTAssertEqual(reader.readShared(key: QingYueTTSRuntime.mimoSharedAPIKeyCacheName), "sk-synced-key")
    }
}

private final class QingYueMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _responseWAV = Data()
    private nonisolated(unsafe) static var _lastAPIKey = ""
    private nonisolated(unsafe) static var _lastBodyText = ""

    static var responseWAV: Data {
        get { lock.withLock { _responseWAV } }
        set { lock.withLock { _responseWAV = newValue } }
    }
    static var lastAPIKey: String { lock.withLock { _lastAPIKey } }
    static var lastBodyText: String { lock.withLock { _lastBodyText } }

    static func reset() {
        lock.withLock {
            _responseWAV = Data()
            _lastAPIKey = ""
            _lastBodyText = ""
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "api.xiaomimimo.com"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "api-key") ?? ""
        let bodyData: Data = {
            if let d = request.httpBody { return d }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var out = Data()
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buf.deallocate() }
            while stream.hasBytesAvailable {
                let n = stream.read(buf, maxLength: 4096)
                if n > 0 { out.append(buf, count: n) } else { break }
            }
            return out
        }()
        let bodyStr = String(data: bodyData, encoding: .utf8) ?? ""
        let wavB64 = Self.lock.withLock { () -> String in
            Self._lastAPIKey = key
            Self._lastBodyText = bodyStr
            return Self._responseWAV.base64EncodedString()
        }

        let json = #"{"choices":[{"message":{"audio":{"data":"\#(wavB64)"}}}]}"#
        let resp = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
