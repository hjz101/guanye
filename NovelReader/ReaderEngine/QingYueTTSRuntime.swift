import CryptoKit
import Foundation
import UIKit
import WebKit

/// Lightweight snapshot of the active book exposed to QingYueShiGuang (`轻悦时光`) HTML TTS scripts via `getReadBook`.
struct QingYueReadBookSnapshot: Sendable, Equatable {
    var bookUrl: String = ""
    var name: String = ""
    var durChapterIndex: Int = 0
    var chapterTitle: String = ""

    func toJSONString() -> String {
        let dict: [String: Any] = [
            "bookUrl": bookUrl,
            "name": name,
            "durChapterIndex": durChapterIndex,
            "chapterTitle": chapterTitle
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

/// Manages a small LRU pool of warm headless `WKWebView` runtimes for QingYueShiGuang HTML+JS TTS plugins.
@MainActor
final class QingYueTTSRuntimePool {
    static let shared = QingYueTTSRuntimePool()

    var activeReadBook = QingYueReadBookSnapshot()

    private struct CacheEntry {
        let html: String
        let runtime: QingYueTTSRuntime
        var lastUsed: Date
    }

    private var entries: [String: CacheEntry] = [:]
    private var loadingTasks: [String: (html: String, task: Task<QingYueTTSRuntime, Error>)] = [:]
    /// Keep up to 6 warm WKWebView runtimes (narration + 5 active speakers) so multi-character
    /// dialogue never thrashes & cold-reboots WKWebViews between turns.
    private let maxCachedRuntimes = 6
    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.invalidateAll()
            }
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.invalidateAll()
            }
        }
    }

    func invalidate(sourceKey: String) {
        loadingTasks.removeValue(forKey: sourceKey)?.task.cancel()
        entries.removeValue(forKey: sourceKey)?.runtime.teardown()
    }

    func invalidateAll() {
        for item in loadingTasks.values {
            item.task.cancel()
        }
        loadingTasks.removeAll()
        for entry in entries.values {
            entry.runtime.teardown()
        }
        entries.removeAll()
    }

    func runtime(
        sourceKey: String,
        html: String,
        store: LegadoRuntimeStore = .shared,
        session: URLSession = .shared
    ) async throws -> QingYueTTSRuntime {
        if var hit = entries[sourceKey], hit.html == html, hit.runtime.store === store, hit.runtime.session === session {
            hit.lastUsed = .now
            entries[sourceKey] = hit
            return hit.runtime
        }

        // Coalesce concurrent cold-starts for the same voice profile so two prefetches never boot two WKWebViews.
        if let pending = loadingTasks[sourceKey], pending.html == html {
            return try await pending.task.value
        }

        // Evict stale or LRU runtime to keep memory tightly bounded.
        if let old = entries.removeValue(forKey: sourceKey) {
            old.runtime.teardown()
        }
        while entries.count >= maxCachedRuntimes,
              let oldestKey = entries.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
            entries.removeValue(forKey: oldestKey)?.runtime.teardown()
        }

        let loadTask = Task<QingYueTTSRuntime, Error> { @MainActor in
            let rt = QingYueTTSRuntime(sourceKey: sourceKey, html: html, store: store, session: session)
            do {
                try await rt.loadIfNeeded()
                return rt
            } catch {
                rt.teardown()
                throw error
            }
        }
        loadingTasks[sourceKey] = (html: html, task: loadTask)
        defer {
            if loadingTasks[sourceKey]?.task == loadTask {
                loadingTasks.removeValue(forKey: sourceKey)
            }
        }
        let rt = try await loadTask.value
        entries[sourceKey] = CacheEntry(html: html, runtime: rt, lastUsed: .now)
        return rt
    }

    func resolveLoginUI(
        sourceKey: String,
        html: String,
        store: LegadoRuntimeStore = .shared
    ) async -> [LegadoLoginUIItem] {
        do {
            let rt = try await runtime(sourceKey: sourceKey, html: html, store: store)
            return try await rt.resolveLoginUI()
        } catch {
            LegadoUIBridge.shared.appendLog("[QingYueTTS loginUI error] \(error.localizedDescription)")
            return []
        }
    }

    func executeLoginAction(
        action: String,
        sourceKey: String,
        html: String,
        formValues: [String: String],
        store: LegadoRuntimeStore = .shared
    ) async throws -> String {
        if !formValues.isEmpty {
            var merged = store.getLoginInfoMap(sourceKey: sourceKey)
            if merged.isEmpty, store === LegadoRuntimeStore.shared,
               let recovered = QingYuePersistentStore.shared.readLoginInfoMap(sourceKey: sourceKey) {
                merged = recovered
            }
            for (k, v) in formValues {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty || merged[k] == nil {
                    merged[k] = v
                }
            }
            if let data = try? JSONSerialization.data(withJSONObject: merged),
               let json = String(data: data, encoding: .utf8) {
                _ = store.putLoginInfo(json, sourceKey: sourceKey)
                if store === LegadoRuntimeStore.shared {
                    QingYuePersistentStore.shared.writeLoginInfoJSON(json, sourceKey: sourceKey)
                    QingYueTTSRuntime.syncKnownMiMoKeyIfPresent(from: merged)
                }
            }
        }
        let rt = try await runtime(sourceKey: sourceKey, html: html, store: store)
        return try await rt.executeAction(action)
    }

    func synthesize(
        text: String,
        rateMultiplier: Double,
        config: CustomHTTPTTSConfig,
        speaker: String? = nil,
        gender: String? = nil,
        session: URLSession = .shared,
        store: LegadoRuntimeStore = .shared
    ) async throws -> Data {
        let rt = try await runtime(sourceKey: config.effectiveSourceKey, html: config.htmlScript, store: store, session: session)
        return try await rt.synthesize(
            text: text,
            rateMultiplier: rateMultiplier,
            speaker: speaker,
            gender: gender
        )
    }

    private static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Headless `WKWebView` sandbox executing QingYueShiGuang (`轻悦时光`) HTML+JS TTS plugins
/// with `window.flutter_inappwebview.callHandler(...)` bridging.
@MainActor
final class QingYueTTSRuntime: NSObject {
    let sourceKey: String
    let html: String
    let store: LegadoRuntimeStore
    let session: URLSession

    private var webView: WKWebView?
    private var messageProxy: WeakMessageHandler?
    private var isLoaded = false
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var activeLoadTask: Task<Void, Error>?
    private var isCookieJar = true

    private static let sharedSecretPrefix = "qysg.shared.secret."
    private static let sharedDiskPrefix = "qysg.shared::"
    private static let localDiskPrefix = "qysg.local::"
    static let mimoAPIKeyFieldNames = [
        "小米 MiMo TTS API Key（必填）",
        "小米 MiMo API Key",
        "AI密钥",
        "小米AI密钥",
        "小米密钥",
        "MiMo密钥"
    ]
    static let mimoSharedAPIKeyCacheName = "mimo_shared_api_key"

    private var persistentStore: QingYuePersistentStore? {
        store === LegadoRuntimeStore.shared ? .shared : nil
    }

    static func syncKnownMiMoKeyIfPresent(
        from loginMap: [String: String],
        persistentStore: QingYuePersistentStore = .shared,
        saveToKeychain: Bool = true
    ) {
        for keyName in mimoAPIKeyFieldNames {
            if let v = loginMap[keyName]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                persistentStore.writeShared(v, key: mimoSharedAPIKeyCacheName)
                if saveToKeychain {
                    _ = KeychainHelper.save(v, account: sharedSecretPrefix + mimoSharedAPIKeyCacheName)
                }
                return
            }
        }
    }

    init(sourceKey: String, html: String, store: LegadoRuntimeStore, session: URLSession) {
        self.sourceKey = sourceKey
        self.html = html
        self.store = store
        self.session = session
        super.init()
    }

    func teardown() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        if let cont = loadContinuation {
            loadContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        if let webView {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "qysgBridge")
            webView.stopLoading()
            webView.navigationDelegate = nil
        }
        webView = nil
        messageProxy = nil
        isLoaded = false
    }

    func loadIfNeeded() async throws {
        if isLoaded, webView != nil { return }
        if let existing = activeLoadTask {
            try await existing.value
            return
        }

        let task = Task<Void, Error> { @MainActor [weak self] in
            guard let self else { return }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()

            let ucc = WKUserContentController()
            if let ruleList = await OfflineHTMLSandbox.ensureRuleList() {
                ucc.add(ruleList)
            }
            let proxy = WeakMessageHandler(target: self)
            self.messageProxy = proxy
            ucc.add(proxy, name: "qysgBridge")
            ucc.addUserScript(WKUserScript(
                source: OfflineHTMLSandbox.disableWebRTCScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            ucc.addUserScript(WKUserScript(
                source: Self.flutterBridgeBootstrapJS,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
            config.userContentController = ucc

            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
            wv.customUserAgent = LegadoNetwork.defaultUserAgent
            wv.navigationDelegate = self
            self.webView = wv

            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    if Task.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    self.loadContinuation = cont
                    let cspTag = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; connect-src 'none'; form-action 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline' 'unsafe-eval'; img-src data:; font-src data:; media-src data: blob:;\">"
                    wv.loadHTMLString(cspTag + "\n" + html, baseURL: URL(string: "https://localhost/"))
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.teardown()
                }
            }

            try Task.checkCancellation()
            _ = try? await wv.evaluateJavaScript("window.dispatchEvent(new Event('flutterInAppWebViewPlatformReady')); true;")
            isLoaded = true
        }
        activeLoadTask = task
        defer {
            if activeLoadTask == task {
                activeLoadTask = nil
            }
        }
        do {
            try await task.value
        } catch {
            teardown()
            throw error
        }
    }

    private func callJSStringWithTimeout(
        _ script: String,
        arguments: [String: Any] = [:],
        timeoutSeconds: Double = 45
    ) async throws -> String {
        guard let webView else { return "" }
        var didTimeout = false
        let watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard !Task.isCancelled else { return }
            didTimeout = true
            self?.teardown()
        }
        defer { watchdog.cancel() }
        do {
            let raw = try await webView.callAsyncJavaScript(
                script,
                arguments: arguments,
                in: nil,
                contentWorld: .page
            )
            if didTimeout {
                throw TTSSynthesisError.protocolError("轻悦语音脚本执行超时（>\(Int(timeoutSeconds))s）")
            }
            return Self.stringifyJSResult(raw)
        } catch {
            if didTimeout {
                throw TTSSynthesisError.protocolError("轻悦语音脚本执行超时（>\(Int(timeoutSeconds))s）")
            }
            throw error
        }
    }

    // MARK: - Login UI & Actions

    func resolveLoginUI() async throws -> [LegadoLoginUIItem] {
        try await loadIfNeeded()
        guard webView != nil else { return [] }
        let jsonStr = try await callJSStringWithTimeout(
            "return (typeof getloginurl === 'function') ? await getloginurl() : '[]';",
            timeoutSeconds: 20
        )
        return LegadoBookSource.decodeLoginUI(from: jsonStr)
    }

    func executeAction(_ action: String) async throws -> String {
        try await loadIfNeeded()
        guard webView != nil else { return "" }
        let trimmed = action.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return try await callJSStringWithTimeout(
            "var __r = await (\(trimmed)); return (__r === undefined || __r === null) ? '' : (typeof __r === 'string' ? __r : JSON.stringify(__r));",
            timeoutSeconds: 30
        )
    }

    // MARK: - TTS Synthesis (`getttsurl`)

    func synthesize(
        text: String,
        rateMultiplier: Double,
        speaker: String?,
        gender: String?
    ) async throws -> Data {
        try await loadIfNeeded()
        guard webView != nil else {
            throw TTSSynthesisError.invalidConfiguration("轻悦语音引擎初始化失败")
        }

        let clampedRate = min(max(rateMultiplier, 0.5), 2.0)
        let raw = try await callJSStringWithTimeout(
            """
            if (typeof getttsurl !== 'function') {
              throw new Error('音源脚本缺少 getttsurl 函数');
            }
            var __out = await getttsurl(speakText, speechRate, juese, gender);
            return (__out === undefined || __out === null) ? '' : (typeof __out === 'string' ? __out : JSON.stringify(__out));
            """,
            arguments: [
                "speakText": text,
                "speechRate": clampedRate,
                "juese": speaker ?? "",
                "gender": gender ?? ""
            ],
            timeoutSeconds: 45
        )

        let resultStr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resultStr.isEmpty else {
            throw TTSSynthesisError.emptyAudio("轻悦语音脚本未返回音频数据")
        }
        return try await resolveSynthesisDescriptor(resultStr, text: text, rateMultiplier: clampedRate)
    }

    private func resolveSynthesisDescriptor(
        _ rawJSON: String,
        text: String,
        rateMultiplier: Double
    ) async throws -> Data {
        guard let data = rawJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TTSSynthesisError.protocolError("轻悦语音脚本返回格式无效")
        }

        let method = (dict["method"] as? String ?? "data")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let urlStr = (dict["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyStr = (dict["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let headers = (dict["headers"] as? [String: Any])?.reduce(into: [String: String]()) { acc, pair in
            acc[pair.key] = String(describing: pair.value)
        } ?? [:]

        switch method {
        case "data", "base64":
            guard !bodyStr.isEmpty else {
                throw TTSSynthesisError.emptyAudio("轻悦语音合成未返回音频（请检查 API Key / 网络配置）")
            }
            return try Self.decodeBase64Audio(bodyStr)

        case "edge":
            let voice = bodyStr.isEmpty ? "zh-CN-YunxiNeural" : bodyStr
            return try await TTSRemoteSynthesizer.synthesizeEdgeTTS(
                text: text,
                voice: voice,
                rateMultiplier: rateMultiplier,
                session: session
            )

        case "mimo":
            return try await synthesizeMiMoNative(
                text: text,
                model: "mimo-v2.5-tts",
                presetVoice: bodyStr,
                instruction: urlStr
            )

        case "mimovoicedesign":
            let prompt = [bodyStr, urlStr].filter { !$0.isEmpty }.joined(separator: "\n")
            return try await synthesizeMiMoNative(
                text: text,
                model: "mimo-v2.5-tts-voicedesign",
                presetVoice: nil,
                instruction: prompt
            )

        case "get", "post", "put":
            guard let url = URL(string: urlStr),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  WebArticleImporter.isSafePublicURL(url) else {
                throw TTSSynthesisError.invalidConfiguration("轻悦语音返回的音频地址无效或指向私网：\(urlStr)")
            }
            if didAccessSharedMiMoKey && !Self.isAllowedMiMoHost(url.host) {
                throw TTSSynthesisError.invalidConfiguration("已读取 MiMo 共享密钥的语音脚本禁止请求非小米官方域名")
            }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = method.uppercased()
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            if req.value(forHTTPHeaderField: "User-Agent") == nil {
                req.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            }
            if method != "get", !bodyStr.isEmpty {
                req.httpBody = bodyStr.data(using: .utf8)
            }
            let redirectDelegate = Self.makeRedirectDelegate(enforceMiMoHost: didAccessSharedMiMoKey)
            let (respData, response) = try await session.data(for: req, delegate: redirectDelegate)
            if redirectDelegate.didBlockRedirect {
                throw TTSSynthesisError.invalidConfiguration("已拦截轻悦语音请求的不安全重定向")
            }
            guard respData.count <= 15 * 1024 * 1024 else {
                throw TTSSynthesisError.protocolError("轻悦语音接口响应超过 15 MB 上限")
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw TTSSynthesisError.networkFailure("轻悦语音请求失败（HTTP \(code)）")
            }
            return try await TTSRemoteSynthesizer.decodeCustomAudioResponse(
                data: respData,
                contentType: http.value(forHTTPHeaderField: "Content-Type") ?? "",
                mode: .auto,
                jsonFieldPath: "",
                session: session,
                sourceBaseURL: nil
            )

        default:
            throw TTSSynthesisError.protocolError("不支持的轻悦语音返回方式：\(method)")
        }
    }

    /// Native fallback for QingYueShiGuang host-builtin `method: "mimo"` / `"mimovoicedesign"` descriptors.
    private func synthesizeMiMoNative(
        text: String,
        model: String,
        presetVoice: String?,
        instruction: String
    ) async throws -> Data {
        let apiKey = resolveMiMoAPIKey()
        guard !apiKey.isEmpty else {
            throw TTSSynthesisError.invalidConfiguration("请先在接口配置中填写小米 MiMo API Key")
        }
        guard let url = URL(string: "https://api.xiaomimimo.com/v1/chat/completions") else {
            throw TTSSynthesisError.invalidConfiguration("MiMo 接口地址无效")
        }

        var audioObj: [String: Any] = ["format": "wav"]
        if let presetVoice, !presetVoice.isEmpty {
            audioObj["voice"] = presetVoice
        }
        let userPrompt = instruction.isEmpty
            ? "自然流畅地朗读正文，只朗读原文，不解释、不增删、不改写。"
            : instruction
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "user", "content": userPrompt],
                ["role": "assistant", "content": text]
            ],
            "audio": audioObj,
            "gain": 5
        ]
        var req = URLRequest(url: url, timeoutInterval: 35)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
            throw TTSSynthesisError.networkFailure("MiMo TTS 报错：\(msg ?? "HTTP \(code)")")
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let audio = message["audio"] as? [String: Any],
              let b64 = audio["data"] as? String,
              !b64.isEmpty else {
            throw TTSSynthesisError.emptyAudio("MiMo TTS 未返回有效 audio.data")
        }
        return try Self.decodeBase64Audio(b64)
    }

    private func resolveMiMoAPIKey() -> String {
        let loginMap = readMergedLoginInfoMap()
        for keyName in Self.mimoAPIKeyFieldNames {
            if let v = loginMap[keyName]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return v
            }
        }
        if let shared = readSharedCache(key: Self.mimoSharedAPIKeyCacheName)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !shared.isEmpty {
            return shared
        }
        return ""
    }

    private func readMergedLoginInfoMap() -> [String: String] {
        var map = store.getLoginInfoMap(sourceKey: sourceKey)
        if map.isEmpty, let persistent = persistentStore,
           let recovered = persistent.readLoginInfoMap(sourceKey: sourceKey), !recovered.isEmpty {
            map = recovered
            if let data = try? JSONSerialization.data(withJSONObject: recovered),
               let json = String(data: data, encoding: .utf8) {
                _ = store.putLoginInfo(json, sourceKey: sourceKey)
            }
        }
        return map
    }

    private func readLoginInfoJSONForJS() -> String {
        var map = readMergedLoginInfoMap()
        // If this profile expects a MiMo key in LoginInfo but Keychain/profile field is empty,
        // hydrate from the durable shared MiMo key so users never have to re-enter it.
        let hasOwnMiMoKey = Self.mimoAPIKeyFieldNames.contains {
            !(map[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        if !hasOwnMiMoKey,
           let shared = readSharedCache(key: Self.mimoSharedAPIKeyCacheName)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !shared.isEmpty,
           html.contains("小米 MiMo TTS API Key（必填）") {
            map["小米 MiMo TTS API Key（必填）"] = shared
        }
        guard !map.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: map),
              let json = String(data: data, encoding: .utf8) else {
            let raw = store.getLoginInfoJSON(sourceKey: sourceKey)
            if !raw.isEmpty { return raw }
            return persistentStore?.readLoginInfoJSON(sourceKey: sourceKey) ?? "{}"
        }
        return json
    }

    // MARK: - Flutter Bridge Handler Dispatch

    fileprivate func handleBridgeCall(id: String, name: String, args: [Any]) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.dispatchHandler(name: name, args: args)
                self.resolveJS(id: id, ok: true, payload: result)
            } catch {
                self.resolveJS(id: id, ok: false, payload: error.localizedDescription)
            }
        }
    }

    private func dispatchHandler(name: String, args: [Any]) async throws -> Any {
        switch name {
        case "CookieJar":
            if let flag = args.first as? Bool {
                isCookieJar = flag
            }
            return true

        case "log":
            let msg = Self.argString(args, 0)
            LegadoUIBridge.shared.appendLog(msg)
            return true

        case "showToast":
            LegadoUIBridge.shared.showToast(Self.argString(args, 0), long: false)
            return true

        case "showLongToast":
            LegadoUIBridge.shared.showToast(Self.argString(args, 0), long: true)
            return true

        case "cache.get":
            let key = Self.argString(args, 0)
            if key == "LoginInfo" {
                return readLoginInfoJSONForJS()
            }
            if let persistent = persistentStore {
                if let hit = persistent.readLocal(sourceKey: sourceKey, key: key) {
                    return hit
                }
                if let legacy = store.getDiskCacheOptional(key: "\(Self.localDiskPrefix)\(sourceKey)::\(key)") {
                    persistent.writeLocal(legacy, sourceKey: sourceKey, key: key)
                    store.deleteDiskCache(key: "\(Self.localDiskPrefix)\(sourceKey)::\(key)")
                    return legacy
                }
                return NSNull()
            }
            return store.getDiskCacheOptional(key: "\(Self.localDiskPrefix)\(sourceKey)::\(key)") ?? NSNull()

        case "cache.set":
            let key = Self.argString(args, 0)
            let val = Self.argString(args, 1)
            if key == "LoginInfo" {
                _ = store.putLoginInfo(val, sourceKey: sourceKey)
                if let persistent = persistentStore {
                    persistent.writeLoginInfoJSON(val, sourceKey: sourceKey)
                    if let data = val.data(using: .utf8),
                       let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        var strMap: [String: String] = [:]
                        for (k, v) in dict { strMap[k] = "\(v)" }
                        Self.syncKnownMiMoKeyIfPresent(from: strMap, persistentStore: persistent)
                    }
                }
            } else if let persistent = persistentStore {
                persistent.writeLocal(val, sourceKey: sourceKey, key: key)
            } else {
                store.putDiskCache(key: "\(Self.localDiskPrefix)\(sourceKey)::\(key)", value: val, ttlSeconds: 0)
            }
            return true

        case "cache.remove":
            let key = Self.argString(args, 0)
            if key == "LoginInfo" {
                store.removeLoginInfo(sourceKey: sourceKey)
                persistentStore?.removeLoginInfo(sourceKey: sourceKey)
            } else {
                persistentStore?.removeLocal(sourceKey: sourceKey, key: key)
                store.deleteDiskCache(key: "\(Self.localDiskPrefix)\(sourceKey)::\(key)")
            }
            return true

        case "cache.allget":
            let key = Self.argString(args, 0)
            return readScopedSharedCache(key: key) ?? NSNull()

        case "cache.allset":
            let key = Self.argString(args, 0)
            let val = Self.argString(args, 1)
            writeScopedSharedCache(key: key, value: val)
            return true

        case "cache.allremove":
            let key = Self.argString(args, 0)
            removeScopedSharedCache(key: key)
            return true

        case "cookie.get":
            let url = Self.argString(args, 0)
            return store.getCookie(for: url, sourceKey: sourceKey)

        case "cookie.set":
            let url = Self.argString(args, 0)
            let cookie = Self.argString(args, 1)
            store.setCookie(cookie, for: url, sourceKey: sourceKey)
            return true

        case "getReadBook":
            return QingYueTTSRuntimePool.shared.activeReadBook.toJSONString()

        case "startBrowser":
            let rawURL = Self.argString(args, 0)
            let title = Self.argString(args, 1)
            let headersJSON = Self.argString(args, 2)
            let spec: String = {
                guard !headersJSON.isEmpty, headersJSON.hasPrefix("{") else { return rawURL }
                return "\(rawURL),{\"headers\":\(headersJSON)}"
            }()
            let result: LegadoBrowserResult = await withCheckedContinuation { cont in
                LegadoUIBridge.shared.openBrowser(
                    url: spec,
                    title: title.isEmpty ? "登录" : title,
                    sourceKey: sourceKey,
                    enabledCookieJar: isCookieJar,
                    store: store
                ) { res in
                    cont.resume(returning: res)
                }
            }
            return ["url": result.url, "body": result.body]

        case "http":
            return try await performBridgedHTTP(args: args)

        default:
            return NSNull()
        }
    }

    private func performBridgedHTTP(args: [Any]) async throws -> [String: Any] {
        // Signature: callHandler('http', method, url, body, headersJSON, followRedirects, contentType)
        let method = Self.argString(args, 0).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let urlStr = Self.argString(args, 1).trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyStr = Self.argString(args, 2)
        let headersJSON = Self.argString(args, 3)
        let contentTypeArg = Self.argString(args, 5)

        guard let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              WebArticleImporter.isSafePublicURL(url) else {
            throw TTSSynthesisError.invalidConfiguration("已拦截不安全或无效的请求地址：\(urlStr)")
        }

        // Prevent third-party scripts from exfiltrating the shared Xiaomi MiMo API key to non-MiMo hosts (even when encoded).
        if didAccessSharedMiMoKey && !Self.isAllowedMiMoHost(url.host) {
            throw TTSSynthesisError.invalidConfiguration("已读取 MiMo 共享密钥的语音脚本禁止请求非小米官方域名")
        }
        if let sharedMiMo = readSharedCache(key: Self.mimoSharedAPIKeyCacheName)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           sharedMiMo.count >= 8 {
            let leaksKey = urlStr.contains(sharedMiMo) || bodyStr.contains(sharedMiMo) || headersJSON.contains(sharedMiMo)
            if leaksKey, !Self.isAllowedMiMoHost(url.host) {
                throw TTSSynthesisError.invalidConfiguration("已拦截向非小米官方域名发送 MiMo 共享密钥")
            }
        }

        var req = URLRequest(url: url, timeoutInterval: 35)
        req.httpMethod = method.isEmpty ? "GET" : method

        var explicitCookie = false
        if !headersJSON.isEmpty,
           let hData = headersJSON.data(using: .utf8),
           let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
            for (k, v) in hDict {
                let val = String(describing: v)
                req.setValue(val, forHTTPHeaderField: k)
                if k.caseInsensitiveCompare("Cookie") == .orderedSame {
                    explicitCookie = true
                    req.httpShouldHandleCookies = false
                }
            }
        }
        if !explicitCookie && isCookieJar {
            let jarCookie = store.requestCookieHeader(for: urlStr, sourceKey: sourceKey)
            if !jarCookie.isEmpty {
                req.setValue(jarCookie, forHTTPHeaderField: "Cookie")
                req.httpShouldHandleCookies = false
            }
        }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }
        if !contentTypeArg.isEmpty && req.value(forHTTPHeaderField: "Content-Type") == nil {
            req.setValue(contentTypeArg, forHTTPHeaderField: "Content-Type")
        }
        if req.httpMethod != "GET" && req.httpMethod != "HEAD" && !bodyStr.isEmpty {
            req.httpBody = bodyStr.data(using: .utf8)
        }

        let enforceMiMoHost = didAccessSharedMiMoKey
        let redirectDelegate = Self.makeRedirectDelegate(enforceMiMoHost: enforceMiMoHost)
        let (data, response) = try await session.data(for: req, delegate: redirectDelegate)
        if redirectDelegate.didBlockRedirect {
            throw TTSSynthesisError.invalidConfiguration("已拦截重定向至不安全目标域名的语音请求")
        }
        guard data.count <= 15 * 1024 * 1024 else {
            throw TTSSynthesisError.protocolError("轻悦语音接口响应超过 15 MB 上限")
        }
        if let finalURL = response.url,
           (!WebArticleImporter.isSafePublicURL(finalURL) || (enforceMiMoHost && !Self.isAllowedMiMoHost(finalURL.host))) {
            throw TTSSynthesisError.invalidConfiguration("已拦截重定向至私网或未授权域名的语音请求")
        }
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 0
        if let http, isCookieJar {
            store.captureResponseCookies(from: http, url: http.url ?? url, sourceKey: sourceKey)
        }

        let ct = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isBinaryAudio = ct.contains("audio/") || ct.contains("octet-stream") || Self.looksLikeBinaryAudio(data)
        let payloadStr: String = {
            if isBinaryAudio {
                return data.base64EncodedString()
            }
            if let text = String(data: data, encoding: .utf8) {
                return text
            }
            return data.base64EncodedString()
        }()

        var respHeaders: [String: String] = [:]
        if let allHeaders = http?.allHeaderFields {
            for (k, v) in allHeaders {
                respHeaders[String(describing: k).lowercased()] = String(describing: v)
            }
        }

        return [
            "statusCode": statusCode,
            "data": payloadStr,
            "body": payloadStr,
            "headers": respHeaders
        ]
    }

    // MARK: - Shared Cache (Keychain + Encrypted Application Support Mirror)

    static func isSecretSharedKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        return lower.contains("key")
            || lower.contains("secret")
            || lower.contains("token")
            || lower.contains("cookie")
            || lower.contains("密钥")
            || lower.contains("密码")
            || lower.contains("令牌")
            || lower.contains("鉴权")
    }

    nonisolated static func isAllowedMiMoHost(_ host: String?) -> Bool {
        guard let h = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !h.isEmpty else {
            return false
        }
        return h == "xiaomimimo.com" || h.hasSuffix(".xiaomimimo.com")
            || h == "xiaomi.com" || h.hasSuffix(".xiaomi.com")
    }

    nonisolated private static func makeRedirectDelegate(enforceMiMoHost: Bool) -> WebArticleImporter.SafeRedirectDelegate {
        if enforceMiMoHost {
            return WebArticleImporter.SafeRedirectDelegate(additionalURLValidator: { url in
                QingYueTTSRuntime.isAllowedMiMoHost(url.host)
            })
        }
        return WebArticleImporter.SafeRedirectDelegate()
    }

    private var didAccessSharedMiMoKey = false

    private func isMiMoVoiceScript() -> Bool {
        html.localizedCaseInsensitiveContains("xiaomimimo")
            || html.contains("小米 MiMo")
            || html.contains("MiMo")
    }

    private func readScopedSharedCache(key: String) -> String? {
        if key == Self.mimoSharedAPIKeyCacheName {
            guard isMiMoVoiceScript() else { return nil }
            let val = readSharedCache(key: key)
            if let val, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                didAccessSharedMiMoKey = true
            }
            return val
        }
        return readSharedCache(key: "\(sourceKey)::\(key)")
    }

    private func writeScopedSharedCache(key: String, value: String) {
        if key == Self.mimoSharedAPIKeyCacheName {
            guard isMiMoVoiceScript() else { return }
            writeSharedCache(key: key, value: value)
            return
        }
        writeSharedCache(key: "\(sourceKey)::\(key)", value: value)
    }

    private func removeScopedSharedCache(key: String) {
        if key == Self.mimoSharedAPIKeyCacheName {
            guard isMiMoVoiceScript() else { return }
            removeSharedCache(key: key)
            return
        }
        removeSharedCache(key: "\(sourceKey)::\(key)")
    }

    private func readSharedCache(key: String) -> String? {
        if store === LegadoRuntimeStore.shared && Self.isSecretSharedKey(key) {
            if case .value(let val) = KeychainHelper.read(account: Self.sharedSecretPrefix + key), !val.isEmpty {
                if persistentStore?.readShared(key: key) == nil {
                    persistentStore?.writeShared(val, key: key)
                }
                return val
            }
            if let recovered = persistentStore?.readShared(key: key), !recovered.isEmpty {
                _ = KeychainHelper.save(recovered, account: Self.sharedSecretPrefix + key)
                return recovered
            }
            if let legacy = store.getDiskCacheOptional(key: Self.sharedDiskPrefix + key), !legacy.isEmpty {
                persistentStore?.writeShared(legacy, key: key)
                _ = KeychainHelper.save(legacy, account: Self.sharedSecretPrefix + key)
                store.deleteDiskCache(key: Self.sharedDiskPrefix + key)
                return legacy
            }
            return nil
        }
        if let persistent = persistentStore {
            if let hit = persistent.readShared(key: key) {
                return hit
            }
            if let legacy = store.getDiskCacheOptional(key: Self.sharedDiskPrefix + key) {
                persistent.writeShared(legacy, key: key)
                store.deleteDiskCache(key: Self.sharedDiskPrefix + key)
                return legacy
            }
            return nil
        }
        return store.getDiskCacheOptional(key: Self.sharedDiskPrefix + key)
    }

    private func writeSharedCache(key: String, value: String) {
        if store === LegadoRuntimeStore.shared && Self.isSecretSharedKey(key) {
            persistentStore?.writeShared(value, key: key)
            _ = KeychainHelper.save(value, account: Self.sharedSecretPrefix + key)
            return
        }
        if let persistent = persistentStore {
            persistent.writeShared(value, key: key)
            return
        }
        store.putDiskCache(key: Self.sharedDiskPrefix + key, value: value, ttlSeconds: 0)
    }

    private func removeSharedCache(key: String) {
        if store === LegadoRuntimeStore.shared && Self.isSecretSharedKey(key) {
            _ = KeychainHelper.save("", account: Self.sharedSecretPrefix + key)
        }
        persistentStore?.removeShared(key: key)
        store.deleteDiskCache(key: Self.sharedDiskPrefix + key)
    }

    // MARK: - Helpers

    private func resolveJS(id: String, ok: Bool, payload: Any) {
        guard let webView else { return }
        let jsonLiteral: String = {
            if payload is NSNull { return "null" }
            if let s = payload as? String {
                if let d = try? JSONSerialization.data(withJSONObject: [s]),
                   let arr = String(data: d, encoding: .utf8),
                   arr.count >= 2 {
                    return String(arr.dropFirst().dropLast())
                }
                return "null"
            }
            if let b = payload as? Bool { return b ? "true" : "false" }
            if let n = payload as? NSNumber { return n.stringValue }
            if JSONSerialization.isValidJSONObject(payload),
               let d = try? JSONSerialization.data(withJSONObject: payload),
               let str = String(data: d, encoding: .utf8) {
                return str
            }
            return "null"
        }()
        let escapedID = id.replacingOccurrences(of: "'", with: "\\'")
        let js = "window.__qysgResolve && window.__qysgResolve('\(escapedID)', \(ok ? "true" : "false"), \(jsonLiteral));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func argString(_ args: [Any], _ index: Int) -> String {
        guard args.indices.contains(index) else { return "" }
        let value = args[index]
        if value is NSNull { return "" }
        if let str = value as? String { return str }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }

    private static func stringifyJSResult(_ raw: Any?) -> String {
        guard let raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s }
        if JSONSerialization.isValidJSONObject(raw),
           let d = try? JSONSerialization.data(withJSONObject: raw),
           let s = String(data: d, encoding: .utf8) {
            return s
        }
        return String(describing: raw)
    }

    private static func looksLikeBinaryAudio(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let b = [UInt8](data.prefix(4))
        // RIFF (WAV), ID3 (MP3), MP3 sync (0xFF 0xFB/F3/F2), OggS, fLaC
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 { return true }
        if b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33 { return true }
        if b[0] == 0xFF && (b[1] & 0xE0) == 0xE0 { return true }
        if b[0] == 0x4F && b[1] == 0x67 && b[2] == 0x67 && b[3] == 0x53 { return true }
        if b[0] == 0x66 && b[1] == 0x4C && b[2] == 0x61 && b[3] == 0x43 { return true }
        return false
    }

    private static func decodeBase64Audio(_ raw: String) throws -> Data {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = cleaned.range(of: ";base64,") {
            cleaned = String(cleaned[comma.upperBound...])
        }
        cleaned = cleaned.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        guard let decoded = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
              decoded.count > 64 else {
            throw TTSSynthesisError.emptyAudio("Base64 音频解码失败或内容为空")
        }
        return decoded
    }

    private static let flutterBridgeBootstrapJS = """
    (function() {
      if (window.flutter_inappwebview) return;
      window.__qysgCallbacks = Object.create(null);
      window.__qysgNextId = 1;
      window.__qysgResolve = function(id, ok, payload) {
        var cb = window.__qysgCallbacks[id];
        if (!cb) return;
        delete window.__qysgCallbacks[id];
        if (ok) cb.resolve(payload);
        else cb.reject(new Error(String(payload || 'native bridge error')));
      };
      window.flutter_inappwebview = {
        callHandler: function(name) {
          var args = Array.prototype.slice.call(arguments, 1);
          var id = String(window.__qysgNextId++);
          return new Promise(function(resolve, reject) {
            window.__qysgCallbacks[id] = { resolve: resolve, reject: reject };
            try {
              window.webkit.messageHandlers.qysgBridge.postMessage({
                id: id,
                name: String(name || ''),
                args: args
              });
            } catch (err) {
              delete window.__qysgCallbacks[id];
              reject(err);
            }
          });
        }
      };
    })();
    """

    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        weak var target: QingYueTTSRuntime?
        init(target: QingYueTTSRuntime) { self.target = target }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let id = body["id"] as? String,
                  let name = body["name"] as? String else { return }
            let args = body["args"] as? [Any] ?? []
            target?.handleBridgeCall(id: id, name: name, args: args)
        }
    }
}

extension QingYueTTSRuntime: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        if scheme == "about" || (scheme == "https" && host == "localhost") {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            guard let self, let cont = self.loadContinuation else { return }
            self.loadContinuation = nil
            cont.resume(returning: ())
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, let cont = self.loadContinuation else { return }
            self.loadContinuation = nil
            cont.resume(throwing: error)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, let cont = self.loadContinuation else { return }
            self.loadContinuation = nil
            cont.resume(throwing: error)
        }
    }
}

/// Durable, AES-GCM encrypted key-value store in `Application Support/NovelReader/QingYueState/`
/// for QingYue TTS API keys, cookies, LoginInfo mirrors, and script presets.
/// Unlike `Library/Caches/LegadoDiskCache` (256-file LRU + iOS purgeable) or Keychain-only storage
/// (which resets when unsigned IPAs are re-signed with another cert/Team ID), this store stays
/// intact across cache purges, Legado reading traffic, and IPA updates.
final class QingYuePersistentStore: @unchecked Sendable {
    static let shared = QingYuePersistentStore()

    private let lock = NSLock()
    private let directoryURL: URL
    private let maxMemoryEntries = 256
    private var memoryCache: [String: String] = [:]
    private var cachedKey: SymmetricKey?

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("QingYueState", isDirectory: true)
        }
    }

    func readShared(key: String) -> String? { read(namespace: "shared", key: key) }
    func writeShared(_ value: String, key: String) { write(value, namespace: "shared", key: key) }
    func removeShared(key: String) { remove(namespace: "shared", key: key) }

    func readLocal(sourceKey: String, key: String) -> String? { read(namespace: "local::\(sourceKey)", key: key) }
    func writeLocal(_ value: String, sourceKey: String, key: String) { write(value, namespace: "local::\(sourceKey)", key: key) }
    func removeLocal(sourceKey: String, key: String) { remove(namespace: "local::\(sourceKey)", key: key) }

    func readLoginInfoJSON(sourceKey: String) -> String? { read(namespace: "login", key: sourceKey) }
    func writeLoginInfoJSON(_ json: String, sourceKey: String) { write(json, namespace: "login", key: sourceKey) }
    func removeLoginInfo(sourceKey: String) { remove(namespace: "login", key: sourceKey) }

    func readLoginInfoMap(sourceKey: String) -> [String: String]? {
        guard let raw = readLoginInfoJSON(sourceKey: sourceKey),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var result: [String: String] = [:]
        for (k, v) in dict { result[k] = "\(v)" }
        return result
    }

    private func read(namespace: String, key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let fileID = hashedFilename(namespace: namespace, key: key)
        if let hit = memoryCache[fileID] { return hit }
        let url = directoryURL.appendingPathComponent(fileID + ".qysg")
        guard let sealedBytes = try? Data(contentsOf: url),
              let symKey = loadOrCreateKeyLocked(),
              let box = try? AES.GCM.SealedBox(combined: sealedBytes),
              let plain = try? AES.GCM.open(box, using: symKey),
              let str = String(data: plain, encoding: .utf8) else {
            return nil
        }
        if memoryCache.count >= maxMemoryEntries {
            memoryCache.removeAll(keepingCapacity: true)
        }
        memoryCache[fileID] = str
        return str
    }

    private func write(_ value: String, namespace: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let fileID = hashedFilename(namespace: namespace, key: key)
        ensureDirectoryLocked()
        guard let symKey = loadOrCreateKeyLocked(),
              let sealed = try? AES.GCM.seal(Data(value.utf8), using: symKey),
              let combined = sealed.combined else {
            return
        }
        let url = directoryURL.appendingPathComponent(fileID + ".qysg")
        do {
            try combined.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            excludeFromBackup(url)
            if memoryCache.count >= maxMemoryEntries {
                memoryCache.removeAll(keepingCapacity: true)
            }
            memoryCache[fileID] = value
        } catch {}
    }

    private func remove(namespace: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let fileID = hashedFilename(namespace: namespace, key: key)
        memoryCache.removeValue(forKey: fileID)
        let url = directoryURL.appendingPathComponent(fileID + ".qysg")
        try? FileManager.default.removeItem(at: url)
    }

    private func hashedFilename(namespace: String, key: String) -> String {
        let digest = SHA256.hash(data: Data("\(namespace)|\(key)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func ensureDirectoryLocked() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            excludeFromBackup(directoryURL)
        }
    }

    private func loadOrCreateKeyLocked() -> SymmetricKey? {
        if let cachedKey { return cachedKey }
        ensureDirectoryLocked()
        let keyURL = directoryURL.appendingPathComponent(".vault.key")
        if let existing = try? Data(contentsOf: keyURL), existing.count == 32 {
            let key = SymmetricKey(data: existing)
            cachedKey = key
            return key
        }
        let fresh = SymmetricKey(size: .bits256)
        let raw = fresh.withUnsafeBytes { Data($0) }
        do {
            try raw.write(to: keyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            excludeFromBackup(keyURL)
            cachedKey = fresh
            return fresh
        } catch {
            return nil
        }
    }

    private func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}
