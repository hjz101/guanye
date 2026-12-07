import CommonCrypto
import CryptoKit
import Foundation
import JavaScriptCore

/// Thread-safe ephemeral variable bag shared across a single rule stage (e.g. `ruleToc.chapterList` -> `chapterUrl`).
final class LegadoVarBag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String]

    init(initial: [String: String] = [:]) {
        self.storage = initial
    }

    func get(_ key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return storage[key] ?? ""
    }

    func put(_ key: String, _ value: String) {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = value
    }
}

struct LegadoJSBookSnapshot: Sendable {
    let id: String
    let name: String
    let author: String
    let intro: String
    let bookUrl: String
    let tocUrl: String
    let durChapterIndex: Int
    let durChapterTitle: String
    let type: Int

    init(
        id: String = "",
        name: String = "",
        author: String = "",
        intro: String = "",
        bookUrl: String = "",
        tocUrl: String = "",
        durChapterIndex: Int = 0,
        durChapterTitle: String = "",
        type: Int = 8
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.intro = intro
        self.bookUrl = bookUrl
        self.tocUrl = tocUrl
        self.durChapterIndex = durChapterIndex
        self.durChapterTitle = durChapterTitle
        self.type = type
    }
}

struct LegadoJSContextConfig: Sendable {
    let source: LegadoBookSource?
    let baseUrl: String
    let keyword: String
    let page: Int
    let book: LegadoJSBookSnapshot?
    let chapterIndex: Int
    let speakText: String
    let speakSpeed: Int
    let resolvedHeaderJSON: String?
    let varBag: LegadoVarBag
    let store: LegadoRuntimeStore
    let session: URLSession
    let executionTimeout: TimeInterval

    init(
        source: LegadoBookSource? = nil,
        baseUrl: String,
        keyword: String = "",
        page: Int = 1,
        book: LegadoJSBookSnapshot? = nil,
        chapterIndex: Int = 0,
        speakText: String = "",
        speakSpeed: Int = 10,
        resolvedHeaderJSON: String? = nil,
        varBag: LegadoVarBag = LegadoVarBag(),
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session,
        executionTimeout: TimeInterval = 30
    ) {
        self.source = source
        self.baseUrl = baseUrl
        self.keyword = keyword
        self.page = page
        self.book = book
        self.chapterIndex = chapterIndex
        self.speakText = speakText
        self.speakSpeed = speakSpeed
        self.resolvedHeaderJSON = resolvedHeaderJSON
        self.varBag = varBag
        self.store = store
        self.session = session
        self.executionTimeout = executionTimeout
    }
}

/// Full Legado 3.0 sandboxed JavaScriptCore runtime supporting:
/// - Automatic `jsLib` injection
/// - `java.*` (`ajax`, `connect`, `hexDecodeToString`, `base64Encode/Decode`, `md5Encode`, `timeFormat`, `toast`, `log`, `deviceID`, `androidId`, `getWebViewUA`, `createSymmetricCrypto` AES, `startBrowser`/`startBrowserAwait`)
/// - `source.*` (`getVariable`, `setVariable`, `getLoginInfo`, `getLoginInfoMap`, `putLoginInfo`, `getKey`)
/// - `cookie.*` (`getCookie`, `setCookie`, `removeCookie`, `getKey`)
/// - `cache.*` (`put`, `get`, `putMemory`, `getFromMemory`, `delete`, `deleteMemory`)
/// - `book.*` & `chapter.*` snapshots
/// - Rhino/Android `Packages.*` compatibility shims (`Base64`, `Thread.sleep`, `java.lang.String`, `java.net.URL`, `TimeoutCancellationException`)
enum LegadoJSSandbox {
    static func runAsync<T: Sendable>(timeout: TimeInterval = 30, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await LegadoExecutor.run(timeout: timeout, body)
    }

    static func evaluateAsync(
        script: String,
        result: String,
        config: LegadoJSContextConfig,
        parseResultAsJSON: Bool = false,
        extraPrelude: String? = nil
    ) async throws -> String {
        try await runAsync(timeout: config.executionTimeout) {
            try evaluateSync(script: script, result: result, config: config,
                             parseResultAsJSON: parseResultAsJSON, extraPrelude: extraPrelude)
        }
    }

    static func evaluate(
        script: String,
        result: String,
        baseUrl: String,
        keyword: String = "",
        variables: [String: String] = [:]
    ) throws -> String {
        let config = LegadoJSContextConfig(
            baseUrl: baseUrl,
            keyword: keyword,
            varBag: LegadoVarBag(initial: variables)
        )
        return try evaluateSync(script: script, result: result, config: config)
    }

    static func evaluateSync(
        script: String,
        result: String,
        config: LegadoJSContextConfig,
        parseResultAsJSON: Bool = false,
        extraPrelude: String? = nil
    ) throws -> String {
        let session = try LegadoJSSession(config: config, extraPrelude: extraPrelude)
        return try session.evaluate(script: script, result: result, parseResultAsJSON: parseResultAsJSON)
    }

    /// Creates a reusable `JSContext` with `jsLib` & bridges compiled ONCE so multi-item rules
    /// (e.g. 50 books in `ruleExplore.bookUrl` / `ruleSearch.bookUrl`) run 20-50x faster.
    final class LegadoJSSession {
        private let worker: Int
        private let execution: LegadoExecution
        private let runtime: Runtime

        init(config: LegadoJSContextConfig, extraPrelude: String? = nil) throws {
            let worker = LegadoExecutor.worker()
            let execution = LegadoExecutor.current ?? LegadoExecution(timeout: config.executionTimeout)
            self.worker = worker
            self.execution = execution
            self.runtime = try LegadoExecutor.sync(worker: worker, execution: execution) {
                try Runtime(config: config, extraPrelude: extraPrelude)
            }
        }

        func evaluate(script: String, result: String, parseResultAsJSON: Bool = false) throws -> String {
            try LegadoExecutor.sync(worker: worker, execution: execution) {
                try runtime.evaluate(script: script, result: result, parseResultAsJSON: parseResultAsJSON)
            }
        }

        func evaluate(script: String, jsonObject: Any) throws -> String {
            try LegadoExecutor.sync(worker: worker, execution: execution) {
                try runtime.evaluate(script: script, jsonObject: jsonObject)
            }
        }
    }

    private final class Runtime {
        private let context: JSContext
        private var jsExceptionMessage: String?

        init(config: LegadoJSContextConfig, extraPrelude: String? = nil) throws {
            guard let context = JSContext() else {
                throw BookProviderError.parseError("无法创建 JavaScriptCore 执行环境")
            }
            self.context = context

            context.exceptionHandler = { [weak self] _, exception in
                self?.jsExceptionMessage = exception?.toString() ?? "JS 执行异常"
            }

            let sourceKey = config.source?.bookSourceUrl ?? config.baseUrl
            let sourceHeader: String? = {
                if let preResolved = config.resolvedHeaderJSON {
                    return preResolved.isEmpty ? nil : preResolved
                }
                return LegadoJSSandbox.resolveSourceHeaderJSONSync(source: config.source, store: config.store, session: config.session)
            }()
            let bookKey = config.book?.bookUrl.isEmpty == false ? config.book!.bookUrl : "\(sourceKey)::\(config.book?.name ?? "")"

            // 1. Bind primitive globals (including `speakText` & numeric `speakSpeed` for Legado httpTTS)
            context.setObject(config.baseUrl, forKeyedSubscript: "baseUrl" as NSString)
            context.setObject(config.keyword, forKeyedSubscript: "key" as NSString)
            context.setObject(config.page, forKeyedSubscript: "page" as NSString)
            context.setObject(config.speakText, forKeyedSubscript: "speakText" as NSString)
            context.setObject(config.speakSpeed, forKeyedSubscript: "speakSpeed" as NSString)

            // 2. Bind `java` bridge
            let ajaxFn: @convention(block) (String) -> String = { urlSpec in
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: urlSpec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false
                    )
                    return resp.body
                } catch {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[ajax error] \(error.localizedDescription)") }
                    return ""
                }
            }

            let connectFn: @convention(block) (String) -> [String: Any] = { urlSpec in
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: urlSpec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false
                    )
                    let bodyFn: @convention(block) () -> String = { resp.body }
                    let urlFn: @convention(block) () -> String = { resp.finalURL }
                    let codeFn: @convention(block) () -> Int = { resp.statusCode }
                    let headerFn: @convention(block) (String) -> String = { k in resp.headers[k.lowercased()] ?? "" }
                    return ["body": bodyFn, "url": urlFn, "code": codeFn, "header": headerFn]
                } catch {
                    let emptyFn: @convention(block) () -> String = { "" }
                    let zeroFn: @convention(block) () -> Int = { 0 }
                    let hFn: @convention(block) (String) -> String = { _ in "" }
                    return ["body": emptyFn, "url": emptyFn, "code": zeroFn, "header": hFn]
                }
            }

            let postFn: @convention(block) (String, JSValue?, JSValue?) -> [String: Any] = { url, bodyVal, headersVal in
                let bodyStr = LegadoJSSandbox.jsValueToString(bodyVal)
                var optDict: [String: Any] = ["method": "POST", "body": bodyStr]
                if let hObj = headersVal?.toObject() as? [String: Any], !hObj.isEmpty {
                    optDict["headers"] = hObj
                } else if let hStr = headersVal?.toString(),
                          hStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                          let hData = hStr.data(using: .utf8),
                          let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    optDict["headers"] = parsedH
                }
                let optJSON = (try? JSONSerialization.data(withJSONObject: optDict))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let spec = "\(url),\(optJSON)"
                do {
                    let resp = try LegadoNetwork.fetchSync(
                        urlSpec: spec,
                        baseUrl: config.baseUrl,
                        sourceHeaderJSON: sourceHeader,
                        keyword: config.keyword,
                        page: config.page,
                        store: config.store,
                        session: config.session,
                        sourceKey: sourceKey,
                        enabledCookieJar: config.source?.enabledCookieJar ?? false
                    )
                    let bodyFn: @convention(block) () -> String = { resp.body }
                    let urlFn: @convention(block) () -> String = { resp.finalURL }
                    let codeFn: @convention(block) () -> Int = { resp.statusCode }
                    let headerFn: @convention(block) (String) -> String = { k in resp.headers[k.lowercased()] ?? "" }
                    return ["body": bodyFn, "url": urlFn, "code": codeFn, "header": headerFn]
                } catch {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[post error] \(error.localizedDescription)") }
                    let emptyFn: @convention(block) () -> String = { "" }
                    let zeroFn: @convention(block) () -> Int = { 0 }
                    let hFn: @convention(block) (String) -> String = { _ in "" }
                    return ["body": emptyFn, "url": emptyFn, "code": zeroFn, "header": hFn]
                }
            }
            let base64DecodeToBytesFn: @convention(block) (String) -> [Int] = { b64 in
                let cleaned = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else { return [] }
                return data.map { Int($0) }
            }
            let s2tFn: @convention(block) (JSValue?) -> String = { val in
                LegadoJSSandbox.convertChineseScript(LegadoJSSandbox.jsValueToString(val), toTraditional: true)
            }
            let t2sFn: @convention(block) (JSValue?) -> String = { val in
                LegadoJSSandbox.convertChineseScript(LegadoJSSandbox.jsValueToString(val), toTraditional: false)
            }

            let putFn: @convention(block) (String, JSValue?) -> String = { k, v in
                let str = LegadoJSSandbox.jsValueToString(v)
                config.varBag.put(k, str)
                config.store.putSourceRuntimeVar(sourceKey: sourceKey, key: k, value: str)
                return str
            }
            let getFn: @convention(block) (String) -> String = { k in
                let local = config.varBag.get(k)
                if !local.isEmpty { return local }
                return config.store.getSourceRuntimeVar(sourceKey: sourceKey, key: k)
            }
            let logFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.appendLog(msg) }
            }
            let toastFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.showToast(msg, long: false) }
            }
            let longToastFn: @convention(block) (JSValue?) -> Void = { val in
                let msg = LegadoJSSandbox.jsValueToString(val)
                Task { @MainActor in LegadoUIBridge.shared.showToast(msg, long: true) }
            }
            let base64EncodeFn: @convention(block) (String) -> String = { text in
                Data(text.utf8).base64EncodedString()
            }
            let base64DecodeFn: @convention(block) (String) -> String = { b64 in
                let cleaned = b64.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                guard let data = Data(base64Encoded: cleaned) else { return "" }
                return String(data: data, encoding: .utf8) ?? ""
            }
            let hexDecodeFn: @convention(block) (String) -> String = { hex in
                LegadoJSSandbox.hexDecodeToString(hex)
            }
            let hexEncodeFn: @convention(block) (String) -> String = { text in
                Data(text.utf8).map { String(format: "%02x", $0) }.joined()
            }
            let md5Fn: @convention(block) (String) -> String = { text in
                let digest = Insecure.MD5.hash(data: Data(text.utf8))
                return digest.map { String(format: "%02x", $0) }.joined()
            }
            let md516Fn: @convention(block) (String) -> String = { text in
                let full = Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                let start = full.index(full.startIndex, offsetBy: 8)
                let end = full.index(start, offsetBy: 16)
                return String(full[start..<end])
            }
            let encodeURIFn: @convention(block) (String) -> String = { text in
                text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            }
            let timeFormatFn: @convention(block) (Double) -> String = { ts in
                guard ts.isFinite else { return "" }
                let seconds = ts > 10_000_000_000 ? ts / 1000.0 : ts
                // Clamp before the Double -> time_t conversion: out-of-range values trap in Swift.
                // Keeping the value within time_t's safe range preserves localtime_r formatting.
                let clamped = max(-8_640_000_000_000_000, min(8_640_000_000_000_000, seconds))
                var t = time_t(clamped)
                var tmVal = tm()
                localtime_r(&t, &tmVal)
                return String(
                    format: "%04d-%02d-%02d %02d:%02d:%02d",
                    Int(tmVal.tm_year) + 1900,
                    Int(tmVal.tm_mon) + 1,
                    Int(tmVal.tm_mday),
                    Int(tmVal.tm_hour),
                    Int(tmVal.tm_min),
                    Int(tmVal.tm_sec)
                )
            }
            let deviceIDFn: @convention(block) () -> String = {
                config.store.deviceID
            }
            let getWebViewUAFn: @convention(block) () -> String = {
                LegadoNetwork.defaultUserAgent
            }
            let javaGetCookieFn: @convention(block) (String, JSValue?) -> String = { url, keyVal in
                guard config.source?.enabledCookieJar == true else { return "" }
                let key = LegadoJSSandbox.jsValueToString(keyVal)
                if !key.isEmpty {
                    return config.store.getCookieValue(for: url, key: key, sourceKey: sourceKey)
                }
                return config.store.getCookie(for: url, sourceKey: sourceKey)
            }
            let symmetricCryptoFn: @convention(block) (String, String, JSValue?) -> [String: Any] = { transformation, keyStr, ivVal in
                let ivStr = LegadoJSSandbox.jsValueToString(ivVal)
                let encryptFn: @convention(block) (String) -> String = { plain in
                    LegadoJSSandbox.symmetricCryptBase64(input: plain, key: keyStr, iv: ivStr, transformation: transformation, decrypt: false)
                }
                let decryptFn: @convention(block) (String) -> String = { cipher in
                    LegadoJSSandbox.symmetricCryptBase64(input: cipher, key: keyStr, iv: ivStr, transformation: transformation, decrypt: true)
                }
                return [
                    "encrypt": encryptFn,
                    "encryptBase64": encryptFn,
                    "decrypt": decryptFn,
                    "decryptStr": decryptFn
                ]
            }
            let tripleDESEncodeFn: @convention(block) (String, String, JSValue?, JSValue?, JSValue?) -> String = { plain, keyStr, modeVal, paddingVal, ivVal in
                let mode = LegadoJSSandbox.jsValueToString(modeVal)
                let padding = LegadoJSSandbox.jsValueToString(paddingVal)
                let ivStr = LegadoJSSandbox.jsValueToString(ivVal)
                let m = mode.isEmpty ? "CBC" : mode
                let p = padding.isEmpty ? "PKCS5Padding" : padding
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: plain,
                    key: keyStr,
                    iv: ivStr,
                    transformation: "DESede/\(m)/\(p)",
                    decrypt: false
                )
            }
            let tripleDESDecodeFn: @convention(block) (String, String, JSValue?, JSValue?, JSValue?) -> String = { cipher, keyStr, modeVal, paddingVal, ivVal in
                let mode = LegadoJSSandbox.jsValueToString(modeVal)
                let padding = LegadoJSSandbox.jsValueToString(paddingVal)
                let ivStr = LegadoJSSandbox.jsValueToString(ivVal)
                let m = mode.isEmpty ? "CBC" : mode
                let p = padding.isEmpty ? "PKCS5Padding" : padding
                return LegadoJSSandbox.symmetricCryptBase64(
                    input: cipher,
                    key: keyStr,
                    iv: ivStr,
                    transformation: "DESede/\(m)/\(p)",
                    decrypt: true
                )
            }
            let getThemeModeFn: @convention(block) () -> String = { "6" }
            let startBrowserFn: @convention(block) (String, JSValue?) -> Void = { url, titleVal in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let title = LegadoJSSandbox.jsValueToString(titleVal)
                let resolvedTitle = title.isEmpty ? "内置浏览器" : title
                if let html = LegadoJSSandbox.decodeDataHTMLURL(url) {
                    Task { @MainActor in
                        guard (try? execution.check()) != nil else { return }
                        LegadoUIBridge.shared.openBrowser(url: config.baseUrl, title: resolvedTitle, htmlContent: html, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                } else {
                    Task { @MainActor in
                        guard (try? execution.check()) != nil else { return }
                        LegadoUIBridge.shared.openBrowser(url: url, title: resolvedTitle, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                }
            }
            let showBrowserFn: @convention(block) (String, JSValue?) -> Void = { urlOrHTML, titleVal in
                guard let execution = LegadoExecutor.current, (try? execution.check()) != nil else { return }
                let title = LegadoJSSandbox.jsValueToString(titleVal)
                let trimmed = urlOrHTML.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                let isURL = lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:")
                Task { @MainActor in
                    guard (try? execution.check()) != nil else { return }
                    if isURL {
                        LegadoUIBridge.shared.openBrowser(url: trimmed, title: title.isEmpty ? "内置浏览器" : title, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    } else {
                        LegadoUIBridge.shared.openBrowser(url: config.baseUrl, title: title.isEmpty ? "网页内容" : title, htmlContent: trimmed, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store)
                    }
                }
            }
            let startBrowserAwaitFn: @convention(block) (String, JSValue?) -> [String: Any] = { url, titleVal in
                let title = LegadoJSSandbox.jsValueToString(titleVal)
                if Thread.isMainThread {
                    let emptyFn: @convention(block) () -> String = { "" }
                    return ["body": emptyFn, "url": { url } as @convention(block) () -> String]
                }
                let box = LegadoBrowserWait(url: url)
                let execution = LegadoExecutor.current ?? LegadoExecution(timeout: 30)
                Task { @MainActor in
                    guard !box.isComplete, (try? execution.check()) != nil else { return }
                    LegadoUIBridge.shared.openBrowser(requestID: box.requestID, url: url, title: title.isEmpty ? "浏览器验证" : title, sourceKey: sourceKey, enabledCookieJar: config.source?.enabledCookieJar ?? false, store: config.store) { res in
                        box.complete(res)
                    }
                }
                do { try execution.wait(box.semaphore, maximum: 30) }
                catch {
                    box.complete(LegadoBrowserResult(url: url, body: ""))
                    Task { @MainActor in LegadoUIBridge.shared.cancelBrowserRequest(box.requestID) }
                }
                let result = box.value
                let bodyFn: @convention(block) () -> String = { result.body }
                let urlFn: @convention(block) () -> String = { result.url }
                return ["body": bodyFn, "url": urlFn]
            }
            let noopFn: @convention(block) () -> Void = {}

            let javaObj: [String: Any] = [
                "ajax": ajaxFn,
                "connect": connectFn,
                "post": postFn,
                "put": putFn,
                "get": getFn,
                "log": logFn,
                "toast": toastFn,
                "longToast": longToastFn,
                "base64Encode": base64EncodeFn,
                "base64Decode": base64DecodeFn,
                "base64DecodeToByteArray": base64DecodeToBytesFn,
                "hexDecodeToString": hexDecodeFn,
                "hexEncodeToString": hexEncodeFn,
                "md5Encode": md5Fn,
                "md5Encode16": md516Fn,
                "encodeURI": encodeURIFn,
                "timeFormat": timeFormatFn,
                "s2t": s2tFn,
                "t2s": t2sFn,
                "deviceID": deviceIDFn,
                "androidId": deviceIDFn,
                "getWebViewUA": getWebViewUAFn,
                "getCookie": javaGetCookieFn,
                "createSymmetricCrypto": symmetricCryptoFn,
                "tripleDESEncodeBase64Str": tripleDESEncodeFn,
                "tripleDESDecodeStr": tripleDESDecodeFn,
                "getThemeMode": getThemeModeFn,
                "startBrowser": startBrowserFn,
                "startBrowserDp": startBrowserFn,
                "showReadingBrowser": startBrowserFn,
                "showBrowser": showBrowserFn,
                "startBrowserAwait": startBrowserAwaitFn,
                "refreshExplore": noopFn,
                "refreshContent": noopFn,
                "searchBook": noopFn,
                "open": noopFn
            ]
            context.setObject(javaObj, forKeyedSubscript: "java" as NSString)

            // 3. Bind `source` bridge
            let getSourceVarFn: @convention(block) () -> String = {
                config.store.getSourceVariable(sourceKey: sourceKey)
            }
            let setSourceVarFn: @convention(block) (JSValue?) -> String = { val in
                let str = LegadoJSSandbox.jsValueToString(val)
                config.store.setSourceVariable(str, sourceKey: sourceKey)
                return str
            }
            let getLoginInfoFn: @convention(block) () -> String = { [weak context] in
                let info = config.store.getLoginInfoJSON(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return info.isEmpty ? "{}" : info
            }
            let getLoginInfoMapFn: @convention(block) () -> [String: String] = { [weak context] in
                let map = config.store.getLoginInfoMap(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return map
            }
            let putLoginInfoFn: @convention(block) (JSValue?) -> Bool = { val in
                let str = LegadoJSSandbox.jsValueToString(val)
                return config.store.putLoginInfo(str, sourceKey: sourceKey).isSuccess
            }
            let removeLoginInfoFn: @convention(block) () -> Void = {
                config.store.removeLoginInfo(sourceKey: sourceKey)
            }
            let getLoginHeaderFn: @convention(block) () -> String = { [weak context] in
                let header = config.store.getLoginHeader(sourceKey: sourceKey)
                if let error = config.store.credentialState(sourceKey: sourceKey).readFailure, let context {
                    context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
                }
                return header
            }
            let putLoginHeaderFn: @convention(block) (JSValue?) -> Void = { val in
                config.store.putLoginHeader(LegadoJSSandbox.jsValueToString(val), sourceKey: sourceKey)
            }
            let removeLoginHeaderFn: @convention(block) () -> Void = {
                config.store.removeLoginHeader(sourceKey: sourceKey)
            }
            let getSourceKeyFn: @convention(block) () -> String = { sourceKey }

            let savedLoginMap = config.store.getLoginInfoMap(sourceKey: sourceKey)
            if let error = config.store.credentialState(sourceKey: sourceKey).readFailure { throw error }
            let sourceObj: [String: Any] = [
                "getVariable": getSourceVarFn,
                "setVariable": setSourceVarFn,
                "getLoginInfo": getLoginInfoFn,
                "getLoginInfoMap": getLoginInfoMapFn,
                "loginInfoMap": savedLoginMap,
                "putLoginInfo": putLoginInfoFn,
                "removeLoginInfo": removeLoginInfoFn,
                "getLoginHeader": getLoginHeaderFn,
                "putLoginHeader": putLoginHeaderFn,
                "removeLoginHeader": removeLoginHeaderFn,
                "getKey": getSourceKeyFn,
                "loginUrl": config.source?.loginUrl ?? "",
                "bookSourceUrl": sourceKey,
                "bookSourceName": config.source?.bookSourceName ?? ""
            ]
            context.setObject(sourceObj, forKeyedSubscript: "source" as NSString)

            // 4. Bind `cookie` bridge
            let cookieGetFn: @convention(block) (String) -> String = { url in
                config.source?.enabledCookieJar == true ? config.store.getCookie(for: url, sourceKey: sourceKey) : ""
            }
            let cookieSetFn: @convention(block) (String, String) -> Void = { url, c in
                if config.source?.enabledCookieJar == true { config.store.setCookie(c, for: url, sourceKey: sourceKey) }
            }
            let cookieReplaceFn: @convention(block) (String, String) -> Void = { url, c in
                if config.source?.enabledCookieJar == true { config.store.replaceCookie(c, for: url, sourceKey: sourceKey) }
            }
            let cookieRemoveFn: @convention(block) (String) -> Void = { url in
                if config.source?.enabledCookieJar == true { config.store.removeCookie(for: url, sourceKey: sourceKey) }
            }
            let cookieGetKeyFn: @convention(block) (String, String) -> String = { url, key in
                config.source?.enabledCookieJar == true ? config.store.getCookieValue(for: url, key: key, sourceKey: sourceKey) : ""
            }
            let cookieObj: [String: Any] = [
                "getCookie": cookieGetFn,
                "setCookie": cookieSetFn,
                "replaceCookie": cookieReplaceFn,
                "removeCookie": cookieRemoveFn,
                "getKey": cookieGetKeyFn
            ]
            context.setObject(cookieObj, forKeyedSubscript: "cookie" as NSString)

            // 5. Bind `cache` bridge
            let cachePutMemFn: @convention(block) (String, JSValue?) -> Void = { k, v in
                config.store.putMemory(key: k, value: LegadoJSSandbox.jsValueToString(v))
            }
            let cacheGetMemFn: @convention(block) (String) -> String = { k in
                config.store.getFromMemory(key: k)
            }
            let cacheDelMemFn: @convention(block) (String) -> Void = { k in
                config.store.deleteMemory(key: k)
            }
            let cachePutFn: @convention(block) (String, JSValue?, JSValue?) -> Void = { k, v, _ in
                config.store.putDiskCache(key: k, value: LegadoJSSandbox.jsValueToString(v))
            }
            let cacheGetFn: @convention(block) (String) -> String = { k in
                config.store.getDiskCache(key: k)
            }
            let cacheDelFn: @convention(block) (String) -> Void = { k in
                config.store.deleteDiskCache(key: k)
            }
            let cacheObj: [String: Any] = [
                "putMemory": cachePutMemFn,
                "getFromMemory": cacheGetMemFn,
                "deleteMemory": cacheDelMemFn,
                "put": cachePutFn,
                "get": cacheGetFn,
                "delete": cacheDelFn
            ]
            context.setObject(cacheObj, forKeyedSubscript: "cache" as NSString)

            // 6. Bind `book` & `chapter`
            let getBookVarFn: @convention(block) (JSValue?) -> String = { keyVal in
                let k = LegadoJSSandbox.jsValueToString(keyVal)
                return config.store.getBookVariable(bookKey: bookKey, key: k.isEmpty ? nil : k)
            }
            let putBookVarFn: @convention(block) (String, JSValue?) -> String = { k, v in
                let str = LegadoJSSandbox.jsValueToString(v)
                config.store.setBookVariable(str, bookKey: bookKey, key: k)
                return str
            }
            let setUseReplaceFn: @convention(block) (Bool) -> Void = { _ in }
            let bookSnapshot = config.book ?? LegadoJSBookSnapshot()
            let bookObj: [String: Any] = [
                "name": bookSnapshot.name,
                "author": bookSnapshot.author,
                "intro": bookSnapshot.intro,
                "bookUrl": bookSnapshot.bookUrl,
                "tocUrl": bookSnapshot.tocUrl,
                "type": bookSnapshot.type,
                "durChapterIndex": bookSnapshot.durChapterIndex,
                "durChapterTitle": bookSnapshot.durChapterTitle,
                "order": 0,
                "imageStyle": "TEXT",
                "variable": config.store.getBookVariable(bookKey: bookKey),
                "getVariable": getBookVarFn,
                "putVariable": putBookVarFn,
                "setUseReplaceRule": setUseReplaceFn,
                "readConfig": ["useReplaceRule": true]
            ]
            context.setObject(bookObj, forKeyedSubscript: "book" as NSString)
            context.setObject(["index": config.chapterIndex], forKeyedSubscript: "chapter" as NSString)

            // 7. Inject Rhino / Android `Packages` compatibility shim (including native AES-GCM & UTF-8 bytes)
            let sleepFn: @convention(block) (Double) -> Void = { ms in
                guard ms.isFinite else { return }
                let bounded = min(max(0, ms), 5000) / 1000.0
                if let execution = LegadoExecutor.current {
                    let end = ProcessInfo.processInfo.systemUptime + bounded
                    while ProcessInfo.processInfo.systemUptime < end {
                        guard (try? execution.check()) != nil else { return }
                        Thread.sleep(forTimeInterval: min(0.025, max(0, end - ProcessInfo.processInfo.systemUptime)))
                    }
                } else {
                    Thread.sleep(forTimeInterval: bounded)
                }
            }
            let strToUtf8BytesFn: @convention(block) (String) -> [Int] = { s in
                Data(s.utf8).map { Int($0) }
            }
            let utf8BytesToStrFn: @convention(block) ([NSNumber]) -> String = { arr in
                let bytes = arr.map { UInt8(truncatingIfNeeded: $0.intValue) }
                return String(data: Data(bytes), encoding: .utf8) ?? ""
            }
            let aesGcmOpenFn: @convention(block) ([NSNumber], [NSNumber], [NSNumber], Int) -> [Int] = { keyNums, ivNums, combinedNums, tagBits in
                let keyData = Data(keyNums.map { UInt8(truncatingIfNeeded: $0.intValue) })
                let ivData = Data(ivNums.map { UInt8(truncatingIfNeeded: $0.intValue) })
                let combinedData = Data(combinedNums.map { UInt8(truncatingIfNeeded: $0.intValue) })
                let decrypted = LegadoJSSandbox.aesGcmDecryptBytes(key: keyData, iv: ivData, combinedCipherAndTag: combinedData, tagBitLength: tagBits)
                return decrypted.map { Int($0) }
            }
            context.setObject(sleepFn, forKeyedSubscript: "__legadoSleep" as NSString)
            context.setObject(strToUtf8BytesFn, forKeyedSubscript: "__legadoStrToUtf8" as NSString)
            context.setObject(utf8BytesToStrFn, forKeyedSubscript: "__legadoUtf8ToStr" as NSString)
            context.setObject(aesGcmOpenFn, forKeyedSubscript: "__legadoAesGcmOpen" as NSString)
            context.evaluateScript(LegadoJSSandbox.rhinoCompatibilityShim)

            // 8. Inject `jsLib` ONCE
            if let jsLib = config.source?.jsLib, !jsLib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                jsExceptionMessage = nil
                context.evaluateScript(jsLib)
                if let libErr = jsExceptionMessage {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[jsLib warning] \(libErr)") }
                    jsExceptionMessage = nil
                }
            }

            // 9. Inject optional prelude (e.g. `loginUrl` functions) ONCE
            if let extraPrelude, !extraPrelude.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                jsExceptionMessage = nil
                context.evaluateScript(extraPrelude)
                if let preludeErr = jsExceptionMessage {
                    Task { @MainActor in LegadoUIBridge.shared.appendLog("[loginUrl warning] \(preludeErr)") }
                    jsExceptionMessage = nil
                }
            }
        }

        func evaluate(script: String, result: String, parseResultAsJSON: Bool = false) throws -> String {
            context.setObject(result, forKeyedSubscript: "src" as NSString)
            if parseResultAsJSON,
               let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines) as String?,
               (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
               let jsonData = trimmed.data(using: .utf8),
               let jsonObject = try? JSONSerialization.jsonObject(with: jsonData) {
                context.setObject(jsonObject, forKeyedSubscript: "result" as NSString)
                context.evaluateScript("__legadoAttachMapGet(result);")
            } else {
                context.setObject(result, forKeyedSubscript: "result" as NSString)
            }
            return try runScriptBody(script)
        }

        func evaluate(script: String, jsonObject: Any) throws -> String {
            context.setObject(jsonObject, forKeyedSubscript: "result" as NSString)
            context.setObject(jsonObject, forKeyedSubscript: "src" as NSString)
            context.evaluateScript("__legadoAttachMapGet(result);")
            return try runScriptBody(script)
        }

        private func runScriptBody(_ script: String) throws -> String {
            let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }

            jsExceptionMessage = nil
            // Wrap in an ES block `{ ... }` so `let`/`const` stay block-scoped across repeated
            // evaluations in a reused `JSContext` while preserving the exact completion value
            // and executing the script strictly ONCE (never double-executing side-effecting scripts!).
            let wrapped = "{\n\(trimmed)\n}"
            var value = context.evaluateScript(wrapped)

            // Parse-time SyntaxError for top-level `return ...` (0 statements executed) -> wrap in IIFE
            if let err = jsExceptionMessage,
               err.lowercased().contains("syntaxerror") && err.lowercased().contains("return") {
                jsExceptionMessage = nil
                value = context.evaluateScript("(function(){\n\(trimmed)\n})()")
            }

            if let err = jsExceptionMessage {
                throw BookProviderError.parseError("JS 规则错误：\(err)")
            }

            return LegadoJSSandbox.jsValueToString(value)
        }
    }

    /// Evaluates dynamic `<js>...</js>` or `@js:` `source.header` definitions (e.g. injecting `Authorization: Bearer <Token>`).
    static func resolveSourceHeaderJSONSync(
        source: LegadoBookSource?,
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session
    ) -> String? {
        guard let rawHeader = source?.header?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHeader.isEmpty else {
            return nil
        }

        let script: String
        if let start = rawHeader.range(of: "<js>"),
           let end = rawHeader.range(of: "</js>", range: start.upperBound..<rawHeader.endIndex) {
            script = String(rawHeader[start.upperBound..<end.lowerBound])
        } else if rawHeader.hasPrefix("@js:") {
            script = String(rawHeader.dropFirst(4))
        } else {
            return rawHeader
        }

        let headerConfig = LegadoJSContextConfig(
            source: source,
            baseUrl: source?.bookSourceUrl ?? "",
            resolvedHeaderJSON: "",
            store: store,
            session: session
        )
        let evaluated = (try? evaluateSync(script: script, result: "", config: headerConfig)) ?? ""
        let trimmed = evaluated.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func resolveSourceHeaderJSONAsync(
        source: LegadoBookSource?,
        store: LegadoRuntimeStore = .shared,
        session: URLSession = LegadoNetwork.session
    ) async throws -> String? {
        try Task.checkCancellation()
        guard let rawHeader = source?.header?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHeader.isEmpty else {
            return nil
        }
        guard rawHeader.contains("<js>") || rawHeader.hasPrefix("@js:") else {
            return rawHeader
        }
        return try await runAsync {
            resolveSourceHeaderJSONSync(source: source, store: store, session: session)
        }
    }

    // MARK: - Rhino Compatibility Shim

    private static let rhinoCompatibilityShim = """
    function __legadoAttachMapGet(obj) {
      if (obj && typeof obj === 'object' && !Array.isArray(obj) && typeof obj.get !== 'function') {
        try {
          Object.defineProperty(obj, 'get', {
            enumerable: false,
            configurable: true,
            value: function(k) { return Object.prototype.hasOwnProperty.call(obj, k) ? obj[k] : null; }
          });
          Object.defineProperty(obj, 'containsKey', {
            enumerable: false,
            configurable: true,
            value: function(k) { return Object.prototype.hasOwnProperty.call(obj, k); }
          });
        } catch (e) {}
      }
      return obj;
    }
    (function() {
      if (typeof source !== 'undefined' && typeof source.getLoginInfoMap === 'function') {
        var __origGetLoginInfoMap = source.getLoginInfoMap;
        source.getLoginInfoMap = function() {
          return __legadoAttachMapGet(__origGetLoginInfoMap() || {});
        };
      }
    })();
    var Packages = {
      android: {
        util: {
          Base64: {
            encodeToString: function(input, flags) {
              if (typeof input === 'string') return input;
              return String(input || '');
            }
          }
        }
      },
      java: {
        lang: {
          Thread: {
            sleep: function(ms) { __legadoSleep(Number(ms) || 0); }
          },
          System: {
            arraycopy: function(src, srcPos, dest, destPos, length) {
              for (var i = 0; i < length; i++) {
                dest[destPos + i] = src[srcPos + i];
              }
            }
          },
          String: function(v, charset) {
            var str = Array.isArray(v) ? __legadoUtf8ToStr(v) : String(v == null ? '' : v);
            if (!(this instanceof Packages.java.lang.String)) return str;
            this._str = str;
            this.getBytes = function(cs) { return __legadoStrToUtf8(this._str); };
            this.toString = function() { return this._str; };
            this.valueOf = function() { return this._str; };
          }
        },
        util: {
          Arrays: {
            copyOf: function(arr, newLen) {
              var out = new Array(newLen);
              for (var i = 0; i < newLen; i++) {
                out[i] = (i < arr.length) ? arr[i] : 0;
              }
              return out;
            }
          }
        },
        net: {
          URL: function(u) {
            var s = String(u || '');
            var m = s.match(/^(https?:)\\/\\/([^\\/?#]+)([^?#]*)/i);
            this._raw = s;
            this._protocol = m ? m[1].replace(':', '') : 'https';
            this._host = m ? m[2] : '';
            this._path = m ? (m[3] || '/') : '/';
            this.getHost = function() { return this._host.split(':')[0]; };
            this.getProtocol = function() { return this._protocol; };
            this.getPath = function() { return this._path; };
            this.toString = function() { return this._raw; };
          }
        }
      },
      javax: {
        crypto: {
          spec: {
            SecretKeySpec: function(keyBytes, algo) {
              this.keyBytes = keyBytes;
              this.algo = algo;
            },
            GCMParameterSpec: function(tLen, ivBytes) {
              this.tLen = tLen;
              this.ivBytes = ivBytes;
            }
          },
          Cipher: {
            ENCRYPT_MODE: 1,
            DECRYPT_MODE: 2,
            getInstance: function(transformation) {
              return {
                _transformation: String(transformation || ''),
                _mode: 2,
                _keySpec: null,
                _paramSpec: null,
                init: function(mode, keySpec, paramSpec) {
                  this._mode = mode;
                  this._keySpec = keySpec;
                  this._paramSpec = paramSpec;
                },
                doFinal: function(inputBytes) {
                  if (this._transformation.toUpperCase().indexOf('GCM') >= 0 && this._mode === 2) {
                    var res = __legadoAesGcmOpen(
                      this._keySpec.keyBytes,
                      this._paramSpec.ivBytes,
                      inputBytes,
                      this._paramSpec.tLen || 128
                    );
                    if (!res || res.length === 0) throw new Error('AES-GCM decrypt failed');
                    return res;
                  }
                  throw new Error('Unsupported Cipher: ' + this._transformation);
                }
              };
            }
          }
        }
      }
    };
    var javaImporter = function() { return {}; };
    var JavaImporter = javaImporter;
    """

    // MARK: - Binary / Crypto Helpers

    static func convertChineseScript(_ text: String, toTraditional: Bool) -> String {
        guard !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        let transform = (toTraditional ? "Hans-Hant" : "Hant-Hans") as CFString
        CFStringTransform(mutable, nil, transform, false)
        return mutable as String
    }

    static func aesGcmDecryptBytes(key: Data, iv: Data, combinedCipherAndTag: Data, tagBitLength: Int = 128) -> Data {
        let tagLen = max(12, tagBitLength / 8)
        guard combinedCipherAndTag.count >= tagLen else { return Data() }
        let cipherCount = combinedCipherAndTag.count - tagLen
        let ciphertext = combinedCipherAndTag.prefix(cipherCount)
        let tag = combinedCipherAndTag.suffix(tagLen)
        do {
            let symKey = SymmetricKey(data: key)
            let nonce = try AES.GCM.Nonce(data: iv)
            let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(sealedBox, using: symKey)
        } catch {
            return Data()
        }
    }

    static func hexDecodeToString(_ hex: String) -> String {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2, clean.count % 2 == 0 else { return "" }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return "" }
            bytes.append(byte)
            idx = next
        }
        return String(data: Data(bytes), encoding: .utf8) ?? ""
    }

    static func decodeDataHTMLURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("data:text/html"),
              let commaIdx = trimmed.firstIndex(of: ",") else {
            return nil
        }
        let meta = trimmed[..<commaIdx].lowercased()
        let payload = String(trimmed[trimmed.index(after: commaIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if meta.contains(";base64") {
            let cleaned = payload
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard let data = Data(base64Encoded: cleaned),
                  let html = String(data: data, encoding: .utf8) else {
                return nil
            }
            return html
        }
        return payload.removingPercentEncoding ?? payload
    }

    static func aesCryptBase64(input: String, key: String, iv: String, transformation: String, decrypt: Bool) -> String {
        symmetricCryptBase64(input: input, key: key, iv: iv, transformation: transformation, decrypt: decrypt)
    }

    /// Supports both AES and 3DES/DESede (`DESede/CBC/PKCS5Padding`, `AES/CBC/PKCS7Padding`, `ECB`, `NoPadding`).
    static func symmetricCryptBase64(input: String, key: String, iv: String, transformation: String, decrypt: Bool) -> String {
        let upper = transformation.uppercased()
        let is3DES = upper.contains("DESEDE") || upper.contains("3DES") || upper.contains("TRIPLEDES")

        let algorithm: CCAlgorithm
        let keySize: Int
        let blockSize: Int

        let rawKey = Data(key.utf8)
        var paddedKey = rawKey

        if is3DES {
            algorithm = CCAlgorithm(kCCAlgorithm3DES)
            keySize = kCCKeySize3DES
            blockSize = kCCBlockSize3DES
            if paddedKey.count < keySize {
                paddedKey.append(Data(repeating: 0, count: keySize - paddedKey.count))
            } else if paddedKey.count > keySize {
                paddedKey = paddedKey.prefix(keySize)
            }
        } else {
            algorithm = CCAlgorithm(kCCAlgorithmAES)
            blockSize = kCCBlockSizeAES128
            if rawKey.count <= kCCKeySizeAES128 {
                keySize = kCCKeySizeAES128
            } else if rawKey.count <= kCCKeySizeAES192 {
                keySize = kCCKeySizeAES192
            } else {
                keySize = kCCKeySizeAES256
            }
            if paddedKey.count < keySize {
                paddedKey.append(Data(repeating: 0, count: keySize - paddedKey.count))
            } else if paddedKey.count > keySize {
                paddedKey = paddedKey.prefix(keySize)
            }
        }

        let inputData: Data
        if decrypt {
            guard let decoded = Data(base64Encoded: input) else { return "" }
            inputData = decoded
        } else {
            inputData = Data(input.utf8)
        }

        let isECB = upper.contains("ECB")
        let isCBC = upper.contains("CBC") || (!isECB && !iv.isEmpty)
        let noPadding = upper.contains("NOPADDING")
        var options: CCOptions = noPadding ? 0 : CCOptions(kCCOptionPKCS7Padding)
        if !isCBC {
            options |= CCOptions(kCCOptionECBMode)
        }

        var ivData = Data(iv.utf8)
        if isCBC {
            if ivData.count < blockSize {
                ivData.append(Data(repeating: 0, count: blockSize - ivData.count))
            } else if ivData.count > blockSize {
                ivData = ivData.prefix(blockSize)
            }
        }

        let outCapacity = inputData.count + blockSize
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status = paddedKey.withUnsafeBytes { keyPtr in
            inputData.withUnsafeBytes { dataPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(decrypt ? kCCDecrypt : kCCEncrypt),
                        algorithm,
                        options,
                        keyPtr.baseAddress,
                        keySize,
                        isCBC ? ivPtr.baseAddress : nil,
                        dataPtr.baseAddress,
                        inputData.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else { return "" }
        let outData = Data(bytes: outBytes, count: outLength)
        if decrypt {
            return String(data: outData, encoding: .utf8) ?? ""
        } else {
            return outData.base64EncodedString()
        }
    }

    private static func jsValueToString(_ value: JSValue?) -> String {
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        if value.isString { return value.toString() ?? "" }
        if value.isObject,
           let obj = value.toObject(),
           JSONSerialization.isValidJSONObject(obj),
           let data = try? JSONSerialization.data(withJSONObject: obj),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return value.toString() ?? ""
    }
}
